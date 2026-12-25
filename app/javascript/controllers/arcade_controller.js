import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { reducedMotion } from "settings"

// The Fairgrounds panel and the shell every game runs in.
//
// A game is a Stimulus controller in controllers/<game>_controller.js. Its identifier is the board's
// data-game-controller, and the board is the [data-game] element in home/_arcade. A tile opens the
// game's introduction; Play adds that identifier to the board's data-controller and starts a run.
// Going back removes it, so disconnect() must stop every timer and listener. The shell calls:
//   mount({ record, variant, step, reducedMotion })
//       start a run from the server's record (ArcadePlay#record); called again on the same instance
//       for each new run, and when the board has to be rebuilt from the server
//   pause() / resume()
//       while the tab is hidden or the shell asks whether to end the run
// step(moves, tick) sends moves to the server and resolves to the draws it made for them, or to null
// when it failed. Games whose moves need new draws send every move this way (Arcade::GAMES steps).
// The game dispatches, from its element, with the "arcade" prefix:
//   arcade:change                              after each move, by games that don't send steps
//   arcade:finished  { moves, score, won }     once per run, matching POST /arcade/finish
// A run isn't kept when the player leaves it, so leaving one with moves asks first.
// Game keys only apply while the board has focus. Escape belongs to the shell.
const MOUNT_TIMEOUT_MS = 10000
const FOCUS_TIMEOUT_MS = 3000
const STACKED = window.matchMedia("(width < 64rem)")
const UNPAID = "Daily limit for this game reached, no shells"

export default class extends Controller {
  static targets = ["panel", "list", "tile", "game", "intro", "start", "restart", "stage", "board", "confirm", "toast",
                    "earned"]
  static values = { startUrl: String, runUrl: String, stepUrl: String, finishUrl: String }

  connect() {
    this.view = "list"
    document.addEventListener("visibilitychange", this.visibility)
    document.addEventListener("turbo:before-visit", this.visit)
    window.addEventListener("beforeunload", this.unload)
    this.element.addEventListener("click", this.leave, true)
  }

  disconnect() {
    this.element.removeEventListener("click", this.leave, true)
    document.removeEventListener("visibilitychange", this.visibility)
    document.removeEventListener("turbo:before-visit", this.visit)
    window.removeEventListener("beforeunload", this.unload)
    this.close()
  }

  depth({ detail: { region } }) {
    if (region !== "arcade") this.close()
  }

  open({ params: { game } }) {
    if (this.view !== "list") return
    this.opening = Symbol(game)
    this.show(game)
    this.focusWhenShown(this.within(this.startTargets, game), this.opening)
  }

  async start() {
    const game = this.view
    if (game === "list" || !this.stageTarget.hidden) return
    const board = this.boardFor(game)
    const opening = (this.opening = Symbol(game))
    this.setPlaying(game, true)
    this.focusWhenShown(board, opening)
    const [controller, run] = await Promise.all([this.attach(board), this.begin(game, board.dataset.variant)])
    if (opening !== this.opening) return
    this.game = controller
    if (run) return this.launch(run)
    this.setPlaying(game, false)
    this.within(this.startTargets, game).focus({ preventScroll: true })
  }

  async fetchRecord(run) {
    const response = await this.get(`${this.runUrlValue}?run_id=${encodeURIComponent(run.id)}`)
    if (!response?.ok) return null
    const record = await response.json()
    return { ...run, record, step: record.step ?? 0 }
  }

  back(event) {
    event?.preventDefault()
    this.confirmEnd(() => this.close({ focus: true }))
  }

  escape(event) {
    if (this.view === "list" || this.element.dataset.exploreRegion !== "arcade") return
    if (event.target.closest?.("input, textarea, select, [contenteditable]") || document.querySelector("dialog[open]")) return
    event.stopPropagation()
    // The same key press would otherwise close the dialog it opens.
    event.preventDefault()
    this.confirmEnd(() => this.close({ focus: true }))
  }

  resize({ params: { variant } }) {
    const game = this.view
    if (game === "list") return
    this.boardFor(game).dataset.variant = variant
    this.sectionFor(game).querySelectorAll(".arcade__sizes .tab").forEach((size) => {
      const current = size.dataset.variant === variant
      size.setAttribute("aria-pressed", String(current))
      size.classList.toggle("is-current", current)
    })
  }

  restart() {
    this.confirmEnd(() => this.again())
  }

  async again() {
    const game = this.view
    if (game === "list") return
    const board = this.boardFor(game)
    const opening = (this.opening = Symbol(game))
    this.game?.pause()
    this.run = null
    board.focus({ preventScroll: true })
    const run = await this.begin(game, board.dataset.variant)
    if (run && opening === this.opening) this.launch(run)
  }

  confirmEnd(action) {
    if (!this.inProgress) return action()
    const asking = Boolean(this.pending)
    this.pending = action
    if (asking) return
    this.game?.pause()
    this.confirmTarget.showModal()
  }

  end() {
    const action = this.pending
    this.pending = null
    this.confirmTarget.close()
    action?.()
  }

  dismissed() {
    if (!this.pending) return
    this.pending = null
    this.game?.resume()
    this.boardFor(this.view)?.focus({ preventScroll: true })
  }

  get inProgress() {
    return Boolean(this.run?.moved && !this.run.result)
  }

  visit = (event) => {
    if (!this.inProgress) return
    event.preventDefault()
    const url = event.detail.url
    this.confirmEnd(() => {
      this.close()
      Turbo.visit(url)
    })
  }

  // The map's links to other regions stay clickable beside the panel, and explore#focus would close the game.
  leave = (event) => {
    if (!this.inProgress) return
    const link = event.target.closest?.("[data-explore-region-param]")
    if (!link || link.dataset.exploreRegionParam === "arcade") return
    event.preventDefault()
    event.stopPropagation()
    this.confirmEnd(() => {
      this.close()
      link.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }))
    })
  }

  unload = (event) => {
    if (this.inProgress) event.preventDefault()
  }

  change() {
    if (this.run) this.run.moved = true
  }

  // Each step waits for the one before, so the server gets them in order.
  step = (moves, tick = null) => {
    const run = this.run
    if (run) run.moved = true
    const reply = this.steps.then(() => this.sendStep(run, moves, tick))
    this.steps = reply.catch(() => null)
    return reply
  }

  async sendStep(run, moves, tick) {
    if (!run || run !== this.run) return null
    const index = run.step + 1
    const body = JSON.stringify({ run_id: run.id, index, moves, tick })
    let response = await this.post(this.stepUrlValue, body)
    if (response === null || response.status >= 500) response = await this.post(this.stepUrlValue, body)
    if (run !== this.run) return null
    if (response?.status === 409) {
      this.resync(run)
      return null
    }
    if (!response?.ok) {
      this.toast("Not saved")
      return null
    }
    run.step = index
    return (await response.json()).draws
  }

  // The server has a different run than the board shows, so the board is rebuilt from the server's record.
  async resync(run) {
    const synced = await this.fetchRecord(run)
    if (run !== this.run || !synced) return
    this.run = synced
    this.game?.mount(this.mountOptions(synced))
  }

  async finished({ detail }) {
    const run = this.run
    if (!run || run.result) return
    run.result = { moves: detail.moves, score: detail.score, won: detail.won }
    await this.steps
    const body = JSON.stringify({ run_id: run.id, ...run.result })
    let response = await this.post(this.finishUrlValue, body)
    if (response === null || response.status >= 500) {
      response = await this.post(this.finishUrlValue, body)
      // A 409 here means the first attempt was saved and only its reply was lost.
      if (response?.status === 409) return this.dispatch("counted")
    }
    if (!response?.ok) return this.toast("Not saved")

    const { best, outcome, shells, shell_balance: balance, shells_earned_this_week: earned,
            shells_left_this_week: left, campaign_progress: counted } = await response.json()
    if (counted) this.dispatch("counted")
    if (best) this.showBest(run.game, run.variant, best.score)
    if (outcome) this.countOutcome(run.game, outcome)
    if (balance !== undefined) {
      // The top bar shows the balance too, outside this controller's element.
      document.querySelectorAll("[data-shell-balance]").forEach((count) => { count.textContent = balance.toLocaleString("en-US") })
      if (this.hasEarnedTarget) this.earnedTarget.textContent = earned
    }
    if (shells > 0) this.toast(`+${shells} silver ${shells === 1 ? "shell" : "shells"}`, "success")
    else if (left === 0) this.toast("Weekly shell limit reached", "info")
  }

  visibility = () => {
    if (this.view === "list" || this.pending) return
    document.hidden ? this.game?.pause() : this.game?.resume()
  }

  close({ focus = false } = {}) {
    const game = this.view
    if (!game || game === "list") return
    this.opening = null
    this.pending = null
    if (this.confirmTarget.open) this.confirmTarget.close()
    this.game?.pause()
    this.detach(this.boardFor(game))
    this.game = null
    this.run = null
    this.show("list")
    if (focus) this.tileFor(game)?.focus({ preventScroll: true })
  }

  show(view) {
    this.view = view
    this.listTarget.hidden = view !== "list"
    this.gameTargets.forEach((section) => { section.hidden = section.dataset.game !== view })
    this.panelTarget.classList.toggle("is-playing", view !== "list")
    this.boardTargets.forEach((board) => { board.hidden = true })
    this.stageTarget.hidden = true
    if (view !== "list") this.setPlaying(view, false)
  }

  setPlaying(game, playing) {
    this.within(this.introTargets, game).hidden = playing
    this.within(this.restartTargets, game).hidden = !playing
    this.boardFor(game).hidden = !playing
    this.stageTarget.hidden = !playing
  }

  // The panel can still be hidden while the map zooms, and a hidden element can't take focus.
  // Below 64rem the panel sits under the map, so the game's heading is scrolled into view.
  focusWhenShown(element, opening) {
    const deadline = performance.now() + FOCUS_TIMEOUT_MS
    const attempt = () => {
      if (opening !== this.opening || element.hidden) return
      if (element.checkVisibility()) {
        if (STACKED.matches) this.gameTargets.find((section) => !section.hidden)?.scrollIntoView({ block: "start" })
        return element.focus({ preventScroll: true })
      }
      if (performance.now() < deadline) requestAnimationFrame(attempt)
    }
    attempt()
  }

  launch(run) {
    this.run = run
    this.steps = Promise.resolve()
    this.game?.mount(this.mountOptions(run))
    if (run.paid === false) this.toast(UNPAID, "info")
  }

  mountOptions({ record, variant }) {
    return { record, variant: variant || null, reducedMotion: reducedMotion(), step: this.step }
  }

  async begin(game, variant) {
    const response = await this.post(this.startUrlValue, JSON.stringify(variant ? { game, variant } : { game }))
    if (!response?.ok) {
      this.toast("Not started")
      return null
    }
    const { run_id: id, paid, ...record } = await response.json()
    return { game, variant: variant || null, id, record, step: 0, paid }
  }

  // Controllers load when their identifier first appears in data-controller, so the instance is polled for.
  async attach(board) {
    const identifier = board.dataset.gameController
    const names = (board.dataset.controller || "").split(/\s+/).filter(Boolean)
    if (!names.includes(identifier)) board.dataset.controller = [...names, identifier].join(" ")
    const deadline = performance.now() + MOUNT_TIMEOUT_MS
    while (performance.now() < deadline && !board.hidden) {
      const controller = this.application.getControllerForElementAndIdentifier(board, identifier)
      if (controller) return controller
      await new Promise((resolve) => setTimeout(resolve, 50))
    }
    return null
  }

  detach(board) {
    const names = (board.dataset.controller || "").split(/\s+/).filter((name) => name && name !== board.dataset.gameController)
    names.length ? (board.dataset.controller = names.join(" ")) : board.removeAttribute("data-controller")
    board.hidden = true
  }

  showBest(game, variant, score) {
    const section = this.sectionFor(game)
    const unit = score === 1 ? section.dataset.unit : section.dataset.units
    const text = [score.toLocaleString("en-US"), unit].filter(Boolean).join(" ")
    const record = section.querySelector(`[data-variant="${variant || ""}"]`)
    if (record) {
      record.querySelector("[data-field=best]").textContent = text
      record.hidden = false
    }

    const tile = this.tileFor(game)
    if (!tile.dataset.variant || tile.dataset.variant === (variant || "")) {
      tile.dataset.variant = variant || ""
      tile.querySelector("[data-field=best]").textContent = `Best ${text}`
    }
  }

  countOutcome(game, outcome) {
    const tally = this.sectionFor(game).querySelector(`[data-outcome="${outcome}"]`)
    if (!tally) return
    tally.dataset.count = Number(tally.dataset.count) + 1
    tally.textContent = Number(tally.dataset.count).toLocaleString("en-US")
  }

  async get(url) {
    try {
      return await fetch(url, { headers: { Accept: "application/json" } })
    } catch {
      return null
    }
  }

  async post(url, body) {
    try {
      return await fetch(url, {
        method: "POST",
        headers: { "Content-Type": "application/json", Accept: "application/json",
                   "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content },
        body
      })
    } catch {
      return null
    }
  }

  toast(message, tone = "alert") {
    const template = this.toastTargets.find((target) => target.dataset.tone === tone)
    const toast = template.content.firstElementChild.cloneNode(true)
    toast.querySelector(".toast__text").textContent = message
    let stack = document.querySelector(".toast-stack")
    if (!stack) {
      stack = Object.assign(document.createElement("div"), { className: "toast-stack" })
      stack.setAttribute("role", "status")
      stack.setAttribute("aria-live", "polite")
      document.body.append(stack)
    }
    stack.append(toast)
  }

  within(targets, game) {
    const section = this.sectionFor(game)
    return targets.find((target) => section.contains(target))
  }

  boardFor(game) {
    return this.boardTargets.find((board) => board.dataset.game === game)
  }

  sectionFor(game) {
    return this.gameTargets.find((section) => section.dataset.game === game)
  }

  tileFor(game) {
    return this.tileTargets.find((tile) => tile.dataset.game === game)
  }
}
