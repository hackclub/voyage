import { Controller } from "@hotwired/stimulus"
import { createReel, stepReel, TRACK, BAR_HEIGHT, TICK } from "fishing_reel"

// Stardew Valley's FishingRod rules at fishing level 0; the reel-in runs at the game's 60 ticks a second.
const NIBBLE_MS = 800
const SHAKE_MS = 500
const PERFECT_MS = 1500
// stepReel counts the fish as in the bar from 16 units above its top, so the sprite is drawn that much lower.
const FISH_DRAW_OFFSET = 16

// Map units: the tip of the rod drawn in public/map3/fishing-islet.svg.
const ROD_TIP = [182.1, 996.5]
const CAST_DIRECTION = [-0.39, 0.92]
const TILE = 18
// Where the status and catch card rest between casts: open water just past the jetty tip.
const REST = [178, 1094]

export default class extends Controller {
  static targets = ["stage", "status", "power", "powerFill", "alert", "marker", "result", "resultFish", "resultSprite",
    "resultName", "resultWeight", "resultTags", "reel", "reelBody", "track", "bar", "fish", "progress", "handle", "perfect", "reelTip",
    "water", "line", "bobber", "caught", "zoneCaught", "total", "rod", "bait", "rodEffect", "baitEffect"]
  static values = { castUrl: String, reelUrl: String, gearUrl: String }

  connect() {
    const region = this.element.dataset.exploreRegion
    if (region) this.depth({ detail: { region } })
  }

  disconnect() {
    this.stop()
  }

  depth({ detail: { region } }) {
    const active = region === "fishing"
    if (active === this.active) return
    this.active = active
    this.holding = false
    this.idle()
  }

  ignore(event) {
    event.preventDefault()
  }

  keyPress(event) {
    if (!this.spaceKey(event)) return
    event.preventDefault()
    if (!event.repeat) this.press()
  }

  keyRelease(event) {
    if (!this.spaceKey(event)) return
    event.preventDefault()
    this.release()
  }

  spaceKey(event) {
    if (!this.active || event.key !== " ") return false
    return event.target === this.stageTarget || !event.target.closest?.("a, button, input, textarea, select, summary")
  }

  press(event) {
    if (event?.button > 0) return
    event?.preventDefault()
    if (event?.pointerId !== undefined) this.stageTarget.setPointerCapture?.(event.pointerId)
    this.holding = true

    switch (this.state) {
      case "idle":
      case "done":
        return this.charge()
      case "waiting":
        return this.idle("You pulled the line in too early. Nothing on the hook.")
      case "nibbling":
        return this.hook()
    }
  }

  release() {
    this.holding = false
    if (this.state === "charging") this.cast()
  }

  idle(message = "Hold to charge, let go to cast.") {
    this.stop()
    this.state = "idle"
    this.line = null
    this.placeMarker(...REST)
    this.say(message)
    this.powerTarget.hidden = true
    this.alertTarget.hidden = true
    this.reelTarget.hidden = true
    this.bobberTarget.toggleAttribute("hidden", true)
    this.lineTarget.setAttribute("d", "")
    this.resultTarget.hidden = true
  }

  // Power runs 0 → 1 → 0 at 1/1000 a millisecond while the button is held.
  charge() {
    this.stop()
    this.state = "charging"
    this.resultTarget.hidden = true
    this.bobberTarget.toggleAttribute("hidden", true)
    this.lineTarget.setAttribute("d", "")
    this.powerTarget.hidden = false
    this.say("Let go to cast.")
    const started = performance.now()
    const step = (now) => {
      if (this.state !== "charging") return
      const phase = ((now - started) / 1000) % 2
      this.power = phase < 1 ? phase : 2 - phase
      this.powerFillTarget.style.transform = `scaleY(${this.power})`
      this.frame = requestAnimationFrame(step)
    }
    this.frame = requestAnimationFrame(step)
  }

  // The bobber flies max(2, power × 4) tiles from the rod tip, as a level 0 cast does.
  cast() {
    this.stop()
    this.state = "casting"
    this.powerTarget.hidden = true
    this.say("Casting…")
    this.audio()

    const reach = Math.max(2, this.power * 4) * TILE
    const target = [ROD_TIP[0] + CAST_DIRECTION[0] * reach, ROD_TIP[1] + CAST_DIRECTION[1] * reach]
    this.bobberTarget.toggleAttribute("hidden", false)
    this.bobberTarget.classList.remove("is-bobbing", "is-nibbling")

    const request = this.request("POST", this.castUrlValue, { power: this.power })
    const started = performance.now()
    const flight = 450
    const step = (now) => {
      if (this.state !== "casting") return
      const t = Math.min(1, (now - started) / flight)
      const x = ROD_TIP[0] + (target[0] - ROD_TIP[0]) * t
      const y = ROD_TIP[1] + (target[1] - ROD_TIP[1]) * t - Math.sin(t * Math.PI) * 40
      this.placeBobber(x, y)
      if (t < 1) this.frame = requestAnimationFrame(step)
      else this.wait(request)
    }
    this.frame = requestAnimationFrame(step)
  }

  async wait(request) {
    this.state = "waiting"
    this.bobberTarget.classList.add("is-bobbing")
    this.say("Waiting for a bite…")
    const line = await request
    if (this.state !== "waiting") return
    if (!line) return this.idle("The line snagged. Try again.")
    this.line = line
    this.timer = setTimeout(() => this.nibble(), line.bite_ms)
  }

  nibble() {
    this.state = "nibbling"
    this.alertTarget.hidden = false
    this.bobberTarget.classList.add("is-nibbling")
    this.say("Something bit! Click now!")
    this.chime([988, 1319], 0.09)
    this.timer = setTimeout(() => this.idle("It got away before you hooked it."), NIBBLE_MS)
  }

  hook() {
    this.stop()
    this.alertTarget.hidden = true
    this.state = "hooking"
    this.say("Hooked!")
    this.bobberTarget.classList.remove("is-bobbing", "is-nibbling")

    const [fromX, fromY] = this.bobberAt
    const started = performance.now()
    const step = (now) => {
      if (this.state !== "hooking") return
      const t = Math.min(1, (now - started) / 300)
      this.placeBobber(fromX + (ROD_TIP[0] - fromX) * t, fromY + (ROD_TIP[1] - fromY) * t - Math.sin(t * Math.PI) * 24)
      if (t < 1) this.frame = requestAnimationFrame(step)
      else this.reelIn()
    }
    this.frame = requestAnimationFrame(step)
  }

  get caughtBefore() {
    return !this.hasTotalTarget || Number(this.totalTarget.dataset.count) > 0
  }

  reelIn() {
    this.state = "reeling"
    this.bobberTarget.toggleAttribute("hidden", true)
    this.lineTarget.setAttribute("d", "")
    this.say("Reel it in!")
    this.reelTipTarget.hidden = this.caughtBefore
    this.reelTarget.hidden = false
    this.perfectTarget.hidden = true
    this.reelTarget.style.setProperty("--fish-color", this.line.color)

    const { difficulty, motion, seed } = this.line
    this.game = {
      ...createReel({ difficulty, motion, seed }),
      holding: false, toggles: [], scale: 0, fading: "in", reelRotation: 0, shake: 0, ending: null
    }
    this.reelOpen = true
    this.dispatch("reel", { detail: { open: true } })
    this.run()
  }

  run() {
    let last = performance.now()
    let carry = 0
    const step = (now) => {
      if (this.state !== "reeling") return
      carry += Math.min(now - last, 250)
      last = now
      while (carry >= TICK && this.state === "reeling") {
        carry -= TICK
        this.tick()
      }
      if (this.state === "reeling") {
        this.render(now, carry / TICK)
        this.frame = requestAnimationFrame(step)
      }
    }
    this.render(last, 1)
    this.frame = requestAnimationFrame(step)
  }

  // The minigame pops in, plays, shakes on the result for half a second, then shrinks away.
  tick() {
    const g = this.game
    g.previous = { scale: g.scale, barPos: g.barPos, fishPos: g.fishPos, progress: g.progress, reelRotation: g.reelRotation }
    if (g.fading === "in") {
      g.scale = Math.min(1, g.scale + 0.05)
      if (g.scale === 1) g.fading = null
      return
    }
    if (g.ending) {
      if (g.shake > 0) {
        g.shake -= TICK
        return
      }
      g.scale = Math.max(0, g.scale - 0.05)
      if (g.scale === 0) g.ending === "caught" ? this.caught() : this.escape()
      return
    }
    this.play()
  }

  // The server replays the reel-in from the ticks where the button changed state.
  play() {
    const g = this.game
    if (this.holding !== g.holding) {
      g.holding = this.holding
      g.toggles.push(g.ticks)
    }
    const result = stepReel(g, g.holding)
    g.reelRotation += g.inBar
      ? Math.PI / 8
      : -Math.PI / Math.max(10, 200 - Math.abs(g.fishPos - (g.barPos + BAR_HEIGHT / 2)))
    if (result) this.end(result)
  }

  end(result) {
    const g = this.game
    g.ending = result
    g.shake = SHAKE_MS
    if (result === "caught") {
      this.chime([784, 988, 1175, 1568], 0.08)
      if (g.perfect) this.showPerfect()
    } else {
      this.chime([392, 294], 0.14)
    }
  }

  showPerfect() {
    this.perfectTarget.hidden = false
    setTimeout(() => { this.perfectTarget.hidden = true }, PERFECT_MS)
  }

  // Ticks run at 60 a second whatever the display rate, so each frame draws between the last two
  // ticks; `between` is how far the next tick is, from 0 to 1.
  render(now, between) {
    const g = this.game
    const from = g.previous || g
    const at = (key) => from[key] + (g[key] - from[key]) * between
    const scale = this.trackTarget.clientHeight / TRACK
    const shake = g.shake > 0 ? () => (Math.random() * 2 - 1) * 3 : () => 0
    const progress = at("progress")
    this.reelBodyTarget.style.transform = `translate(${shake()}px, ${shake()}px) scale(${at("scale")})`
    this.barTarget.style.height = `${BAR_HEIGHT * scale}px`
    this.barTarget.style.transform = `translateY(${at("barPos") * scale}px)`
    this.barTarget.style.opacity = g.inBar ? 1 : 0.25 + (Math.sin(now / 100) + 1) / 2 * 0.5
    const fishHeight = this.fishTarget.getBoundingClientRect().height / (scale * (g.scale || 1))
    const fishFloor = TRACK - fishHeight
    this.fishTarget.style.transform = `translateY(${Math.min(at("fishPos") + FISH_DRAW_OFFSET, fishFloor) * scale}px)`
    this.progressTarget.style.transform = `scaleY(${progress})`
    this.progressTarget.style.setProperty("--progress-hue", `${Math.round(progress * 120)}deg`)
    this.handleTarget.style.transform = `rotate(${at("reelRotation")}rad)`
  }

  escape() {
    this.stop()
    this.state = "done"
    this.reelTarget.hidden = true
    this.placeMarker(...REST)
    this.say("The fish escaped. Hold to cast again.")
  }

  async caught() {
    this.stop()
    this.state = "sending"
    this.reelTarget.hidden = true
    const catchData = await this.request("POST", this.reelUrlValue, { token: this.line.token, toggles: this.game.toggles })
    if (catchData) this.log(catchData)
    if (catchData?.campaign_progress) this.dispatch("counted")
    if (this.state !== "sending") return

    this.state = "done"
    this.placeMarker(...REST)
    if (!catchData) return this.say("The line tangled on the way in. Hold to cast again.")

    this.show(catchData)
    const { species, unlocked } = catchData
    const names = unlocked.map(({ name }) => name)
    this.say([`You caught ${/^[aeiou]/i.test(species) ? "an" : "a"} ${species}!`,
      names.length && `${names.join(" and ")} unlocked.`, "Hold to cast again."].filter(Boolean).join(" "))
  }

  show({ species, grams, color, sprite, perfect, record }) {
    this.resultTarget.style.setProperty("--fish-color", color)
    this.resultFishTarget.toggleAttribute("hidden", sprite !== null)
    this.resultSpriteTarget.hidden = sprite === null
    this.resultSpriteTarget.style.setProperty("--sprite", sprite)
    this.resultNameTarget.textContent = species
    this.resultWeightTarget.textContent = this.weight(grams)
    this.resultTagsTarget.textContent = [perfect && "Perfect", record && "New record"].filter(Boolean).join(" · ")
    this.resultTarget.hidden = false
  }

  log({ key, species, grams, zone, record, count, unlocked }) {
    const tile = this.element.querySelector(`#fish-tile-${key}`)
    const detail = this.element.querySelector(`#fish-${key}`)
    if (!tile || !detail) return

    const field = (name) => detail.querySelector(`[data-field=${name}]`)
    if (!tile.classList.contains("is-caught")) {
      tile.classList.add("is-caught")
      tile.setAttribute("aria-label", species)
      detail.classList.add("is-caught")
      field("name").textContent = species
      detail.querySelector(".fishing__stats").hidden = false
      this.bump(this.caughtTarget)
      this.bump(this.zoneCaughtTargets.find((target) => target.dataset.zone === zone))
    }
    if (record) field("best").textContent = this.weight(grams)
    field("count").textContent = count
    this.totalTarget.dataset.count = Number(this.totalTarget.dataset.count) + 1
    this.totalTarget.textContent = `${this.totalTarget.dataset.count} fish`

    unlocked.forEach(({ kind, key }) => {
      const option = this[`${kind}Target`].querySelector(`option[value="${key}"]`)
      option.disabled = false
      option.textContent = option.dataset.name
    })
  }

  bump(target) {
    if (target) target.textContent = Number(target.textContent) + 1
  }

  async equip({ currentTarget: select }) {
    const kind = select.name
    const saved = await this.request("PATCH", this.gearUrlValue, { [kind]: select.value })
    if (!saved) {
      select.value = select.dataset.equipped
      return this.say("Couldn't switch gear. Try again.")
    }
    select.dataset.equipped = saved[kind]
    this[`${kind}EffectTarget`].textContent = select.selectedOptions[0].dataset.effect
  }

  placeBobber(x, y) {
    this.bobberAt = [x, y]
    this.placeMarker(x, y)
    this.bobberTarget.setAttribute("transform", `translate(${x.toFixed(1)} ${y.toFixed(1)})`)
    const sag = [(ROD_TIP[0] + x) / 2 - 8, Math.max(ROD_TIP[1], y) + 6]
    this.lineTarget.setAttribute("d", `M${ROD_TIP.join(",")}Q${sag.map((n) => n.toFixed(1)).join(",")} ${x.toFixed(1)},${y.toFixed(1)}`)
  }

  // The alert and status follow the bobber: map units become percentages of the water's viewBox.
  placeMarker(x, y) {
    const { x: left, y: top, width, height } = this.waterTarget.viewBox.baseVal
    this.markerTarget.style.left = `${((x - left) / width * 100).toFixed(2)}%`
    this.markerTarget.style.top = `${((y - top) / height * 100).toFixed(2)}%`
  }

  weight(grams) {
    return grams < 1000 ? `${grams} g` : `${(grams / 1000).toFixed(2)} kg`
  }

  say(message) {
    this.statusTarget.textContent = message
  }

  stop() {
    cancelAnimationFrame(this.frame)
    clearTimeout(this.timer)
    if (!this.reelOpen) return
    this.reelOpen = false
    this.dispatch("reel", { detail: { open: false } })
  }

  // Stardew signals a bite with a chime; the audio context can only start inside a press.
  audio() {
    try {
      this.sound ||= new AudioContext()
      if (this.sound.state === "suspended") this.sound.resume()
    } catch {
      this.sound = null
    }
  }

  chime(notes, length) {
    const context = this.sound
    if (!context) return
    notes.forEach((frequency, i) => {
      const start = context.currentTime + i * length
      const tone = context.createOscillator()
      const gain = context.createGain()
      tone.type = "triangle"
      tone.frequency.value = frequency
      gain.gain.setValueAtTime(0.0001, start)
      gain.gain.exponentialRampToValueAtTime(0.18, start + 0.01)
      gain.gain.exponentialRampToValueAtTime(0.0001, start + length * 1.6)
      tone.connect(gain).connect(context.destination)
      tone.start(start)
      tone.stop(start + length * 1.7)
    })
  }

  async request(method, url, body) {
    try {
      const response = await fetch(url, {
        method,
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content
        },
        body: JSON.stringify(body)
      })
      return response.ok ? await response.json() : null
    } catch {
      return null
    }
  }
}
