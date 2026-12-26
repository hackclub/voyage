import { Controller } from "@hotwired/stimulus"
import { press, chime } from "sound"

// The server pays passive income from its own clock, so the page only has to sync when it holds
// clicks; the leaderboard refreshes every sixth interval.
const SYNC_MS = 10000
// A new count every frame lays the page out every frame, which slows the map's water.
const PAINT_MS = 100
const BOARD_EVERY = 6
const BOARD_MIN_MS = 15000
const AWAY_MIN_SECONDS = 60
const SUFFIXES = ["million", "billion", "trillion", "quadrillion", "quintillion", "sextillion", "septillion",
  "octillion", "nonillion", "decillion", "undecillion", "duodecillion", "tredecillion"]

// Matches TbhHelper#tbh_number.
export function formatCount(value) {
  value = Math.floor(value)
  if (value < 1_000_000) return value.toLocaleString("en-US")
  const power = Math.min(Math.floor(Math.log10(value) / 3) - 2, SUFFIXES.length - 1)
  return `${(value / 1000 ** (power + 2)).toFixed(3)} ${SUFFIXES[power]}`
}

function formatRate(value) {
  return value < 10 ? value.toFixed(1) : formatCount(value)
}

function formatSpan(seconds) {
  if (seconds >= 7200) return `${Math.floor(seconds / 3600)} hours`
  if (seconds >= 3600) return "an hour"
  if (seconds >= 120) return `${Math.floor(seconds / 60)} minutes`
  return "a minute"
}

const UNITS = [["year", 31_536_000], ["day", 86_400], ["hour", 3600], ["minute", 60], ["second", 1]]

function formatPayback(seconds) {
  const [unit, size] = UNITS.find(([, size]) => seconds >= size) ?? UNITS.at(-1)
  const count = Math.max(seconds / size, 1)
  const text = count < 10 ? String(Number(count.toFixed(1))) : formatCount(count)
  return `${text} ${unit}${text === "1" ? "" : "s"}`
}

// The page keeps score between syncs: the server's last bank plus its rate for the seconds since,
// plus the clicks the server has not answered for yet. Every sync replaces that guess with the server's answer.
export default class extends Controller {
  static targets = ["bank", "rate", "creature", "bursts", "away", "producers", "upgrades", "noUpgrades",
    "prestige", "prestigeGain", "toNextPrestige", "bonus", "points", "lifetime", "board", "noBoard", "rank"]
  static values = { syncUrl: String, buyUrl: String, prestigeUrl: String, state: Object }

  connect() {
    this.pending = 0
    this.sending = 0
    this.amount = 1
    this.syncs = 0
    this.apply({ state: this.stateValue })
    const region = this.element.dataset.exploreRegion
    if (region) this.depth({ detail: { region } })
  }

  disconnect() {
    this.stop()
  }

  depth({ detail: { region } }) {
    const active = region === "tbh"
    if (active === this.active) return
    this.active = active
    active ? this.start() : this.stop()
  }

  start() {
    this.tick = this.tick.bind(this)
    this.frame = requestAnimationFrame(this.tick)
    this.timer = setInterval(() => this.sync(), SYNC_MS)
    this.onVisibility ??= () => this.visibility()
    document.addEventListener("visibilitychange", this.onVisibility)
    this.opened = true
    this.sync({ leaderboard: true })
  }

  stop() {
    cancelAnimationFrame(this.frame)
    clearInterval(this.timer)
    document.removeEventListener("visibilitychange", this.onVisibility)
    this.flush()
  }

  // A hidden tab stops sending heartbeats, so the server pays only TbhGame::AWAY_SHARE of the
  // time it was hidden. The count holds at its value when hidden until the server says what came in.
  visibility() {
    if (document.hidden) this.hiddenAt ??= performance.now()
    else this.sync({ force: true })
  }

  ignore(event) {
    event.preventDefault()
  }

  tick(now) {
    this.frame = requestAnimationFrame(this.tick)
    if (now - (this.painted ?? -Infinity) < PAINT_MS) return
    this.painted = now
    const shown = this.shown()
    const text = formatCount(shown)
    if (text !== this.bankTarget.textContent) this.bankTarget.textContent = text
    this.keys ??= [...this.element.querySelectorAll(".tbh-shop__buy")]
    if (this.amount === "max") this.renderCosts(shown)
    this.keys.forEach((key) => {
      const cost = key.dataset.producerCost ? this.price(key, shown).cost : Number(key.dataset.cost)
      const disabled = cost > shown
      if (key.disabled !== disabled) key.disabled = disabled
    })
  }

  shown() {
    const since = ((this.hiddenAt ?? performance.now()) - this.syncedAt) / 1000
    return this.state.bank + this.state.rate * since + (this.pending + this.sending) * this.state.click_power
  }

  key(event) {
    this.repeating = event.repeat
  }

  click(event) {
    if (event.button !== 0 && event.pointerType === "mouse") return
    // A pointer press is already counted on pointerdown; a click with detail 0 comes from Enter or Space.
    if (event.type === "click" && event.detail !== 0) return
    // A held Enter repeats the click; each press counts once.
    if (event.type === "click" && this.repeating) return
    this.pending += 1
    this.painted = null
    press()
    this.creatureTarget.classList.remove("is-pressed")
    void this.creatureTarget.offsetWidth
    this.creatureTarget.classList.add("is-pressed")
    this.burst(event)
  }

  burst(event) {
    const box = this.burstsTarget.getBoundingClientRect()
    const span = document.createElement("span")
    span.className = "tbh-burst"
    span.textContent = `+${formatCount(this.state.click_power)}`
    const creature = this.creatureTarget.getBoundingClientRect()
    const keyboard = event.type === "click"
    span.style.left = `${(keyboard ? creature.left + creature.width / 2 : event.clientX) - box.left}px`
    span.style.top = `${(keyboard ? creature.top + creature.height / 2 : event.clientY) - box.top}px`
    span.addEventListener("animationend", () => span.remove())
    this.burstsTarget.append(span)
  }

  quantity(event) {
    const amount = String(event.params.amount)
    this.amount = amount === "max" ? "max" : (amount === "10" ? 10 : 1)
    this.element.querySelectorAll(".tbh-panel__quantity-key").forEach((key) => {
      const active = key.dataset.tbhAmountParam === String(this.amount)
      key.classList.toggle("is-active", active)
      key.setAttribute("aria-pressed", String(active))
    })
    this.renderCosts()
  }

  async buy(event) {
    const { producer, upgrade } = event.params
    const body = producer ? { producer, amount: this.amount } : { upgrade }
    const result = await this.post(this.buyUrlValue, body)
    if (!result) return this.notice("That didn't go through. Try again in a bit.")
    if (result.ok) chime()
    else this.notice("You don't have enough tbhs for that yet.")
  }

  async prestige() {
    const gain = this.state.prestige_gain
    if (!gain) return
    const message = `Prestige now? You'll gain ${gain} prestige point${gain === 1 ? "" : "s"}. ` +
      "Your tbhs, producers and upgrades will reset. Your lifetime tbhs and your leaderboard rank won't."
    if (!window.confirm(message)) return
    const result = await this.post(this.prestigeUrlValue, {})
    if (result?.ok) chime(2)
  }

  // Opening the leaderboard tab refreshes it when the score changed since, else at most once per BOARD_MIN_MS.
  board() {
    if (!this.boardStale && performance.now() - (this.boardAt ?? -Infinity) < BOARD_MIN_MS) return
    this.sync({ leaderboard: true })
  }

  async sync({ leaderboard = false, force = false } = {}) {
    if (this.inflight || (document.hidden && !this.pending)) return
    this.syncs += 1
    const board = leaderboard || this.syncs % BOARD_EVERY === 0
    if (!this.pending && !board && !force) return
    await this.post(this.syncUrlValue, { leaderboard: board })
  }

  // Sends the clicks still in hand when the page is left; keepalive lets the request outlive the page.
  flush() {
    if (!this.pending) return
    const clicks = this.pending
    this.pending = 0
    fetch(this.syncUrlValue, { ...this.request({ clicks }), keepalive: true }).catch(() => {})
  }

  async post(url, body) {
    const clicks = this.pending
    this.pending = 0
    this.sending += clicks
    this.inflight = true
    let ok, payload
    try {
      const response = await fetch(url, this.request({ ...body, clicks }))
      if (response.status === 429 || response.status >= 500) throw new Error(response.statusText)
      payload = await response.json()
      ok = response.ok
    } catch {
      payload = null
    } finally {
      this.inflight = false
    }
    this.sending -= clicks
    if (!payload) {
      this.pending += clicks
      return null
    }
    this.apply(payload)
    return { ok }
  }

  request(body) {
    return {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Accept: "application/json",
        "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content
      },
      body: JSON.stringify(body)
    }
  }

  apply({ state, away, leaderboard }) {
    this.state = state
    this.syncedAt = performance.now()
    this.painted = null
    this.hiddenAt = document.hidden ? this.syncedAt : null
    this.rateTarget.textContent = formatRate(state.rate)
    Object.entries(state.producers).forEach(([key, producer]) => {
      const row = this.producersTarget.querySelector(`[data-producer="${key}"]`)
      row.hidden = !producer.shown
      row.querySelector("[data-field=owned]").textContent = producer.owned
      row.querySelector("[data-field=gain]").textContent =
        `+${formatRate(producer.gain)}/s each · pays off in ${formatPayback(producer.cost / producer.gain)}`
      const buy = row.querySelector(".tbh-shop__buy")
      buy.dataset.producerCost = producer.cost
      buy.dataset.producerCost10 = producer.cost_10
      buy.dataset.producerOwned = producer.owned
    })
    this.renderCosts()
    let open = 0
    Object.entries(state.upgrades).forEach(([key, status]) => {
      const row = this.upgradesTarget.querySelector(`[data-upgrade="${key}"]`)
      row.hidden = status !== "available"
      if (status === "available") open += 1
    })
    this.noUpgradesTarget.hidden = open > 0
    this.noUpgradesTarget.textContent = state.upgrade_hint
    this.lifetimeTarget.textContent = formatCount(state.lifetime)
    this.pointsTarget.textContent = state.prestige
    this.prestigeGainTarget.textContent = state.prestige_gain
    this.toNextPrestigeTarget.textContent = formatCount(state.to_next_prestige)
    this.prestigeTarget.disabled = state.prestige_gain === 0
    this.bonusTarget.hidden = state.prestige === 0
    this.bonusTarget.querySelector("[data-field=bonus]").textContent = state.bonus
    if (leaderboard) this.renderBoard(leaderboard)
    else if (state.lifetime !== this.boardLifetime) this.boardStale = true
    if (away) this.welcome(away)
  }

  price(key, bank) {
    if (this.amount === 10) return { count: 10, cost: Number(key.dataset.producerCost10) }
    const one = { count: 1, cost: Number(key.dataset.producerCost) }
    if (this.amount !== "max" || bank < one.cost) return one

    const growth = this.state.cost_growth
    const base = Number(key.dataset.producerBase)
    const owned = Number(key.dataset.producerOwned)
    const step = (i) => Math.ceil(base * growth ** (owned + i))
    let count = Math.floor(Math.log(bank * (growth - 1) / (base * growth ** owned) + 1) / Math.log(growth))
    let cost = 0
    for (let i = 0; i < count; i++) cost += step(i)
    while (count > 1 && cost > bank) cost -= step(--count)
    return count > 0 ? { count, cost } : one
  }

  renderCosts(bank = this.shown()) {
    this.producersTarget.querySelectorAll(".tbh-shop__buy").forEach((key) => {
      const { count, cost } = this.price(key, bank)
      const countField = key.querySelector("[data-field=count]")
      const costField = key.querySelector("[data-field=cost]")
      const label = `×${count} `
      countField.hidden = this.amount !== "max"
      if (countField.textContent !== label) countField.textContent = label
      const text = formatCount(cost)
      if (costField.textContent !== text) costField.textContent = text
    })
  }

  renderBoard({ rows, rank, hidden }) {
    this.boardAt = performance.now()
    this.boardLifetime = this.state.lifetime
    this.boardStale = false
    this.boardTarget.querySelectorAll(".tbh-board__row").forEach((row) => row.remove())
    rows.forEach((row) => {
      const li = document.createElement("li")
      li.className = `tbh-board__row${row.me ? " is-me" : ""}`
      const position = document.createElement("span")
      position.className = "tbh-board__rank"
      position.textContent = row.rank
      const portrait = document.createElement("img")
      portrait.className = "avatar tbh-board__portrait"
      portrait.src = row.portrait
      portrait.alt = ""
      const name = document.createElement("a")
      name.className = "tbh-board__name"
      name.href = row.url
      name.textContent = row.name
      const score = document.createElement("span")
      score.className = "tbh-board__score"
      score.textContent = formatCount(row.lifetime)
      if (row.prestige > 0) {
        const prestige = document.createElement("span")
        prestige.className = "tbh-board__prestige"
        prestige.textContent = `P${row.prestige}`
        score.append(" ", prestige)
      }
      li.append(position, portrait, name, score)
      this.noBoardTarget.before(li)
    })
    this.noBoardTarget.hidden = rows.length > 0
    this.rankTarget.hidden = rank == null
    if (rank != null) this.rankTarget.querySelector("[data-field=rank]").textContent = rank
    this.rankTarget.querySelector("[data-field=hidden]").hidden = !hidden
  }

  // Shown once per visit to the islet, for the first sync after it opens.
  welcome({ seconds, passive }) {
    if (!this.opened) return
    this.opened = false
    if (seconds < AWAY_MIN_SECONDS || passive < 1) return
    this.notice(`While you were away, your tbhs made ${formatCount(passive)} in ${formatSpan(seconds)}.`, 8000)
  }

  notice(text, ms = 4000) {
    this.awayTarget.textContent = text
    this.awayTarget.hidden = false
    clearTimeout(this.awayTimer)
    this.awayTimer = setTimeout(() => { this.awayTarget.hidden = true }, ms)
  }
}
