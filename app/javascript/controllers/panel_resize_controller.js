import { Controller } from "@hotwired/stimulus"

const YEAR = 60 * 60 * 24 * 365
const STEP = 16

// Sets the width of the column to the right of the handle. The cookie lets the server render that width on the next page.
export default class extends Controller {
  static targets = ["handle"]
  static values = { min: Number }

  connect() {
    this.observer = new ResizeObserver(() => this.describe())
    this.observer.observe(this.element)
  }

  disconnect() {
    this.observer.disconnect()
  }

  start(event) {
    if (event.button !== 0) return
    this.drag = { x: event.clientX, width: this.width }
    this.handleTarget.setPointerCapture(event.pointerId)
  }

  move(event) {
    if (this.drag && event.clientX !== this.drag.x) this.resize(this.drag.width + this.drag.x - event.clientX)
  }

  stop() {
    if (this.drag && this.width !== this.drag.width) this.save()
    this.drag = null
  }

  step(event) {
    const width = {
      ArrowLeft: this.width + STEP,
      ArrowRight: this.width - STEP,
      Home: this.minValue,
      End: this.max
    }[event.key]
    if (width === undefined) return

    event.preventDefault()
    this.resize(width)
    this.save()
  }

  reset() {
    this.element.style.removeProperty("--review-panel-width")
    document.cookie = "review_panel_width=; path=/; max-age=0; samesite=lax"
    this.describe()
  }

  resize(width) {
    const clamped = Math.round(Math.max(this.minValue, Math.min(width, this.max)))
    this.element.style.setProperty("--review-panel-width", `${clamped}px`)
    this.describe()
  }

  save() {
    document.cookie = `review_panel_width=${this.width}; path=/; max-age=${YEAR}; samesite=lax`
  }

  describe() {
    this.handleTarget.setAttribute("aria-valuenow", this.width)
    this.handleTarget.setAttribute("aria-valuemax", this.max)
  }

  get width() {
    return Math.round(this.element.getBoundingClientRect().right - this.handleTarget.getBoundingClientRect().right)
  }

  get max() {
    return Math.floor(this.element.clientWidth / 2)
  }
}
