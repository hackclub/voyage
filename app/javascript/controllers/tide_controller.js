import { Controller } from "@hotwired/stimulus"
import { THEME_CHANGED } from "settings"
import { HEIGHT, KINDS, LINE_Y, SHOOTER, SHOTS_PER_DROP, WIDTH, cellCenter, ceilingY, clampAngle, filled, replay, shoot, supply, trace } from "arcade/tide"

// Arcade::GAMES["tide"] refuses a run whose shots average under 400ms, so a shot and the finish wait this long.
const SHOT_MS = 450
const TRAVEL_PER_MS = 0.045
const POP_MS = 160
const FALL_MS = 320
const AIM_STEP = 10
const COLOURS = { ceiling: "wood-500", line: "red-500", aim: "ink-900", paper: "cream", ink: "shade",
                  kinds: ["green-500", "blue-500", "gold-500", "red-500", "grape-500"] }
const INK_GLYPH = 2

export default class extends Controller {
  connect() {
    this.element.innerHTML = `
      <div class="tide">
        <canvas class="tide__canvas" aria-hidden="true"></canvas>
        <p class="tide__result" role="status" hidden></p>
        <div class="tide__hud">
          <span class="tide__stat">Score <b class="tally" data-field="score">0</b></span>
          <span class="tide__stat">Drop <span class="meter meter--gold tide__meter" role="meter" aria-label="Shots since the ceiling dropped" aria-valuemin="0" aria-valuemax="${SHOTS_PER_DROP}" aria-valuenow="0" data-field="meter" style="--meter-step: ${100 / SHOTS_PER_DROP}%"><span class="meter__fill"></span></span></span>
          <span class="tide__stat">Next <span class="tide__bubble" role="img" data-field="next"><span class="sigil"></span></span></span>
        </div>
        <span class="tide__probe" hidden></span>
      </div>`
    this.root = this.element.querySelector(".tide")
    this.canvas = this.root.querySelector("canvas")
    this.pen = this.canvas.getContext("2d")
    this.aim = 900
    this.paused = true
    this.timers = new Set()
    this.glyphs = []

    this.element.addEventListener("keydown", this.keydown)
    this.canvas.addEventListener("pointerdown", this.pointerdown)
    this.canvas.addEventListener("pointermove", this.pointermove)
    this.canvas.addEventListener("pointerup", this.pointerup)
    this.canvas.addEventListener("pointercancel", this.pointercancel)
    window.addEventListener(THEME_CHANGED, this.recolour)
    this.themeObserver = new MutationObserver(this.recolour)
    this.themeObserver.observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme"] })
    this.resizeObserver = new ResizeObserver(this.resize)
    this.resizeObserver.observe(this.canvas)
    this.recolour()
    this.loadSigils()
  }

  disconnect() {
    this.element.removeEventListener("keydown", this.keydown)
    window.removeEventListener(THEME_CHANGED, this.recolour)
    this.themeObserver.disconnect()
    this.resizeObserver.disconnect()
    this.timers.forEach(clearTimeout)
    cancelAnimationFrame(this.frame)
    this.element.replaceChildren()
  }

  mount({ record, step, reducedMotion }) {
    this.timers.forEach(clearTimeout)
    this.timers.clear()
    cancelAnimationFrame(this.frame)
    this.animation = null
    this.reducedMotion = reducedMotion
    this.step = step
    this.run = Symbol("run")
    this.sending = false
    this.state = replay(record)
    this.aim = 900
    this.paused = false
    this.readyAt = performance.now() + SHOT_MS
    this.finishSent = false
    this.showResult()
    this.updateHud()
    this.updateAim()
    if (this.state.over) this.finish()
  }

  pause() {
    this.paused = true
  }

  resume() {
    this.paused = false
  }

  keydown = (event) => {
    if (event.altKey || event.ctrlKey || event.metaKey) return
    if (event.key === "ArrowLeft") this.setAim(this.aim + AIM_STEP)
    else if (event.key === "ArrowRight") this.setAim(this.aim - AIM_STEP)
    else if (event.key === " " || event.key === "Enter") { if (!event.repeat) this.fire() }
    else return
    event.preventDefault()
    event.stopPropagation()
  }

  pointerdown = (event) => {
    if (event.button !== 0 || !this.state) return
    event.preventDefault()
    event.stopPropagation()
    this.element.focus({ preventScroll: true })
    this.canvas.setPointerCapture(event.pointerId)
    this.dragging = event.pointerId
    this.aimAt(event)
  }

  pointermove = (event) => {
    if (event.pointerType === "mouse" || this.dragging === event.pointerId) this.aimAt(event)
  }

  pointerup = (event) => {
    if (this.dragging !== event.pointerId) return
    this.dragging = null
    this.aimAt(event)
    this.fire()
  }

  pointercancel = () => {
    this.dragging = null
  }

  aimAt(event) {
    if (!this.layout) return
    const box = this.canvas.getBoundingClientRect()
    const x = (event.clientX - box.left - this.layout.left) / this.layout.scale
    const y = (event.clientY - box.top - this.layout.top) / this.layout.scale
    const rise = Math.max(SHOOTER.y - y, 0.01)
    this.setAim((Math.atan2(rise, x - SHOOTER.x) * 180) / Math.PI * 10)
  }

  setAim(angle) {
    const aim = clampAngle(angle)
    if (aim === this.aim) return
    this.aim = aim
    this.updateAim()
  }

  updateAim() {
    if (!this.state || this.state.over) this.guide = null
    else this.guide = trace(this.state, this.aim).path
    this.draw()
  }

  // The shot waits for the server's reply, which carries the draws for the bubbles it deals.
  async fire() {
    if (this.paused || this.sending || !this.state || this.state.over || performance.now() < this.readyAt) return
    const run = this.run
    const angle = clampAngle(this.aim)
    this.sending = true
    const draws = await this.step([angle])
    if (run !== this.run) return
    this.sending = false
    if (!draws) return

    const now = performance.now()
    const before = this.state
    const shot = shoot(supply(before, draws), angle)
    this.state = shot.state
    this.guide = null

    const travel = this.reducedMotion ? 0 : pathLength(shot.path) / TRAVEL_PER_MS
    const settle = this.reducedMotion || !(shot.popped.length + shot.fallen.length) ? 0 : Math.max(POP_MS, FALL_MS)
    this.readyAt = now + Math.max(SHOT_MS, travel + settle)
    if (this.reducedMotion) {
      this.updateHud()
      this.draw()
    } else {
      this.animation = { started: now, travel, settle, before, shot }
      this.frame = requestAnimationFrame(this.tick)
    }
    this.later(() => {
      if (this.state.over) this.finish()
      else this.updateAim()
    }, this.readyAt - now)
  }

  tick = (now) => {
    const animation = this.animation
    if (!animation) return
    const elapsed = now - animation.started
    if (elapsed >= animation.travel && !animation.landed) {
      animation.landed = true
      this.updateHud()
    }
    this.draw(elapsed)
    if (elapsed < animation.travel + animation.settle) this.frame = requestAnimationFrame(this.tick)
    else {
      this.animation = null
      this.draw()
    }
  }

  finish() {
    this.guide = null
    this.draw()
    this.showResult()
    if (this.finishSent) return
    this.finishSent = true
    const { moves, score, over } = this.state
    this.dispatch("finished", { prefix: "arcade", detail: { moves, score, won: over === "won" } })
  }

  showResult() {
    const result = this.root.querySelector(".tide__result")
    const over = this.state?.over
    result.hidden = !over
    result.textContent = over === "won" ? `Popped ${this.state.removed.toLocaleString("en-US")} bubbles.` : over ? "The tide came in." : ""
  }

  updateHud() {
    const { score, shots, next } = this.state
    this.root.querySelector("[data-field=score]").textContent = score.toLocaleString("en-US")
    const meter = this.root.querySelector("[data-field=meter]")
    const filledNotches = shots % SHOTS_PER_DROP
    meter.style.setProperty("--meter-fill", filledNotches / SHOTS_PER_DROP)
    meter.setAttribute("aria-valuenow", filledNotches)
    const bubble = this.root.querySelector("[data-field=next]")
    bubble.closest(".tide__stat").hidden = next === null
    bubble.dataset.kind = next ?? ""
    bubble.setAttribute("aria-label", next === null ? "" : KINDS[next].replaceAll("-", " "))
  }

  later(callback, delay) {
    const timer = setTimeout(() => {
      this.timers.delete(timer)
      callback()
    }, delay)
    this.timers.add(timer)
  }

  recolour = () => {
    // The probe stays hidden: "Reduced animation" puts a transition on every rendered element, and a
    // transitioning colour reads back as the previous one.
    const probe = this.root.querySelector(".tide__probe")
    const read = (token) => {
      probe.style.color = `var(--color-${token})`
      return getComputedStyle(probe).color
    }
    this.colours = {
      ceiling: read(COLOURS.ceiling), line: read(COLOURS.line), aim: read(COLOURS.aim),
      paper: read(COLOURS.paper), ink: read(COLOURS.ink), kinds: COLOURS.kinds.map(read)
    }
    this.tintGlyphs()
    this.draw()
  }

  loadSigils() {
    const style = getComputedStyle(this.element)
    this.sigils = KINDS.map((_, kind) => {
      const url = style.getPropertyValue(`--tide-sigil-${kind}`).match(/url\(["']?([^"')]+)["']?\)/)?.[1]
      const image = new Image()
      image.addEventListener("load", () => { this.tintGlyphs(); this.draw() }, { once: true })
      if (url) image.src = url
      return image
    })
  }

  tintGlyphs() {
    if (!this.layout || !this.sigils || !this.colours) return
    const width = Math.max(1, Math.round(this.layout.scale * this.layout.ratio * 1.3))
    const height = Math.max(1, Math.round((width * 5) / 7))
    this.glyphs = this.sigils.map((image, kind) => {
      if (!image.complete || !image.naturalWidth) return null
      const glyph = document.createElement("canvas")
      glyph.width = width
      glyph.height = height
      const context = glyph.getContext("2d")
      const fit = Math.min(width / image.naturalWidth, height / image.naturalHeight)
      const w = image.naturalWidth * fit
      const h = image.naturalHeight * fit
      context.drawImage(image, (width - w) / 2, (height - h) / 2, w, h)
      context.globalCompositeOperation = "source-in"
      context.fillStyle = kind === INK_GLYPH ? this.colours.ink : this.colours.paper
      context.fillRect(0, 0, width, height)
      return glyph
    })
  }

  resize = () => {
    const box = this.canvas.getBoundingClientRect()
    const ratio = window.devicePixelRatio || 1
    this.canvas.width = Math.max(1, Math.round(box.width * ratio))
    this.canvas.height = Math.max(1, Math.round(box.height * ratio))
    const scale = Math.min(box.width / WIDTH, box.height / HEIGHT)
    this.layout = { scale, ratio, left: (box.width - WIDTH * scale) / 2, top: (box.height - HEIGHT * scale) / 2 }
    this.tintGlyphs()
    this.draw()
  }

  draw(elapsed = null) {
    const { pen: context, layout, colours } = this
    if (!layout || !colours || !this.state || (this.animation && elapsed === null)) return
    const { scale, ratio, left, top } = layout
    context.setTransform(1, 0, 0, 1, 0, 0)
    context.clearRect(0, 0, this.canvas.width, this.canvas.height)
    context.setTransform(scale * ratio, 0, 0, scale * ratio, left * ratio, top * ratio)

    const animation = elapsed === null ? null : this.animation
    const travelling = animation && elapsed < animation.travel
    const board = travelling ? animation.before : this.state

    context.fillStyle = colours.ceiling
    context.fillRect(0, 0, WIDTH, Math.max(ceilingY(board), 0.2))
    context.fillRect(0, 0, 0.12, HEIGHT)
    context.fillRect(WIDTH - 0.12, 0, 0.12, HEIGHT)

    context.strokeStyle = colours.line
    context.lineWidth = 0.15
    context.setLineDash([0.5, 0.4])
    context.beginPath()
    context.moveTo(0, LINE_Y)
    context.lineTo(WIDTH, LINE_Y)
    context.stroke()
    context.setLineDash([])

    for (const { row, column, kind } of filled(board)) this.bubble(cellCenter(board, row, column), kind)

    if (animation) {
      const { shot, travel, before } = animation
      if (travelling) {
        this.bubble(pointAlong(shot.path, elapsed * TRAVEL_PER_MS), before.current)
      } else {
        const t = Math.min(1, (elapsed - travel) / POP_MS)
        for (const cell of shot.popped) this.bubble(cellCenter(before, cell.row, cell.column), cell.kind, 1 - t)
        const f = Math.min(1, (elapsed - travel) / FALL_MS)
        for (const cell of shot.fallen) {
          const at = cellCenter(before, cell.row, cell.column)
          this.bubble({ x: at.x, y: at.y + f * f * 8 }, cell.kind, 1, 1 - f)
        }
      }
    }

    if (this.guide && !animation) {
      context.fillStyle = colours.aim
      context.globalAlpha = 0.75
      for (let distance = 1.5; distance < pathLength(this.guide); distance += 0.9) {
        const { x, y } = pointAlong(this.guide, distance)
        context.beginPath()
        context.arc(x, y, 0.12, 0, Math.PI * 2)
        context.fill()
      }
      context.globalAlpha = 1
    }

    const loaded = travelling || this.state.over ? null : this.state.current
    if (loaded !== null && loaded !== undefined) this.bubble(SHOOTER, loaded)
  }

  bubble({ x, y }, kind, size = 1, alpha = 1) {
    if (size <= 0 || alpha <= 0) return
    const { pen: context } = this
    context.globalAlpha = alpha
    context.fillStyle = this.colours.kinds[kind]
    context.beginPath()
    context.arc(x, y, 0.95 * size, 0, Math.PI * 2)
    context.fill()
    const glyph = this.glyphs[kind]
    if (glyph) {
      const w = 1.3 * size
      const h = (w * 5) / 7
      context.drawImage(glyph, x - w / 2, y - h / 2, w, h)
    }
    context.globalAlpha = 1
  }
}

function pathLength(path) {
  let total = 0
  for (let i = 1; i < path.length; i++) total += Math.hypot(path[i].x - path[i - 1].x, path[i].y - path[i - 1].y)
  return total
}

function pointAlong(path, distance) {
  let left = distance
  for (let i = 1; i < path.length; i++) {
    const a = path[i - 1]
    const b = path[i]
    const length = Math.hypot(b.x - a.x, b.y - a.y)
    if (left <= length) {
      const t = length ? left / length : 0
      return { x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t }
    }
    left -= length
  }
  return path[path.length - 1]
}
