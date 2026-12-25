import { Controller } from "@hotwired/stimulus"

const HERE = "map-trail__node--here"
const FRESH = "map-trail__node--fresh"

// The stops on a region's campaign trail. Clicking one asks the region panel to show that step.
export default class extends Controller {
  static targets = ["node", "path", "arrow", "tag"]
  static values = { enrollment: String, done: Array, here: String }

  connect() {
    this.home = this.nodeTargets.find((n) => n.classList.contains(HERE)) || null
    this.resizeObserver = new ResizeObserver(() => this.placeArrows())
    this.resizeObserver.observe(this.element)
    this.restore()
    this.compare()
    this.seen()
  }

  get storageKey() {
    return `trail-seen:${this.enrollmentValue}`
  }

  // Steps finished since this browser last showed the region pulse, and the island view walks the voyager
  // from where it stood then. Nothing is shown on the first visit, or when storage is unavailable.
  compare() {
    if (!this.enrollmentValue) return
    let last = null
    try { last = JSON.parse(localStorage.getItem(this.storageKey)) } catch {}
    if (!last || !Array.isArray(last.done)) return
    const fresh = this.doneValue.filter((id) => !last.done.includes(id))
    if (!fresh.length) return
    this.nodeTargets.forEach((n) => n.classList.toggle(FRESH, fresh.includes(n.dataset.trailIndex)))
    if (last.here && last.here !== this.hereValue) this.element.dataset.walkFrom = last.here
  }

  // Records the progress as seen once its region is open.
  seen() {
    if (!this.enrollmentValue) return
    const overview = this.element.closest("[data-explore-depth]")
    if (overview?.dataset.exploreDepth !== "region" || overview.dataset.exploreRegion !== this.region) return
    try { localStorage.setItem(this.storageKey, JSON.stringify({ done: this.doneValue, here: this.hereValue })) } catch {}
  }

  restore() {
    this.reposition()
  }

  disconnect() {
    this.resizeObserver.disconnect()
  }

  select(event) {
    const node = event.currentTarget
    this.nodeTargets.forEach((n) => n.setAttribute("aria-pressed", String(n === node)))
    this.dispatch("select", { detail: { region: this.region, index: node.dataset.trailIndex } })
  }

  showPath({ detail: { region, path } }) {
    if (region !== this.region) return
    const parts = [...this.nodeTargets, ...this.pathTargets, ...this.tagTargets]
    parts.forEach((part) => {
      if (part.dataset.pathId) part.toggleAttribute("hidden", part.dataset.pathId !== path)
    })
    this.placeArrows()
  }

  clear() {
    this.nodeTargets.forEach((n) => n.setAttribute("aria-pressed", "false"))
  }

  get region() {
    return this.element.closest("[data-region]")?.dataset.region
  }

  // map_zoom_controller keeps the trail over the box the server laid it out in, so the stops are
  // percentages of that box, not of the view box the map currently shows.
  reposition() {
    const viewBox = this.element.closest("[data-view-box]")?.dataset.viewBox.split(" ").map(Number)
    if (viewBox?.length !== 4 || viewBox.some(isNaN)) return
    const [vx, vy, vw, vh] = viewBox
    this.place((x, y) => [((x - vx) / vw) * 100, ((y - vy) / vh) * 100])
  }

  // The 3D island view sends a projection from map units to client pixels on every frame it draws,
  // and null when it closes.
  follow({ detail: { project, here } }) {
    if (!project) {
      this.markHere(this.home)
      return this.restore()
    }
    if (this.element.closest("[hidden]")) return
    const box = this.element.getBoundingClientRect()
    if (!box.width || !box.height) return
    this.place((x, y) => {
      const p = project(x, y)
      return [((p.x - box.left) / box.width) * 100, ((p.y - box.top) / box.height) * 100]
    }, box)
    if (here !== undefined) this.markHere(this.nodeTargets.find((n) => n.dataset.trailIndex === here) || null)
  }

  markHere(node) {
    this.nodeTargets.forEach((n) => n.classList.toggle(HERE, n === node))
  }

  place(percent, box) {
    const points = {}
    this.nodeTargets.forEach((node) => {
      const [x, y] = percent(Number(node.dataset.mapX), Number(node.dataset.mapY))
      node.style.left = `${x}%`
      node.style.top = `${y}%`
      points[node.dataset.trailIndex] = [x, y]
    })
    this.tagTargets.forEach((tag) => {
      const [x, y] = percent(Number(tag.dataset.mapX), Number(tag.dataset.mapY))
      tag.style.left = `${x}%`
      tag.style.top = `${y}%`
    })
    this.pathTargets.forEach((line) => {
      const from = points[line.dataset.from]
      const to = points[line.dataset.to]
      if (!from || !to) return
      line.setAttribute("x1", from[0])
      line.setAttribute("y1", from[1])
      line.setAttribute("x2", to[0])
      line.setAttribute("y2", to[1])
    })
    this.points = points
    this.placeArrows(box)
  }

  // Percent coordinates stretch with the trail box, so the arrow angle is worked out in pixels.
  placeArrows({ width: w, height: h } = { width: this.element.offsetWidth, height: this.element.offsetHeight }) {
    if (!this.points) return
    const shown = this.shownPath
    this.arrowTargets.forEach((arrow) => {
      const from = this.points[arrow.dataset.from]
      const to = this.points[arrow.dataset.to]
      if (!from || !to) return
      const dx = ((to[0] - from[0]) / 100) * w
      const dy = ((to[1] - from[1]) / 100) * h
      arrow.style.left = `${(from[0] + to[0]) / 2}%`
      arrow.style.top = `${(from[1] + to[1]) / 2}%`
      arrow.style.rotate = `${Math.atan2(dy, dx)}rad`
      const offPath = arrow.dataset.pathId && arrow.dataset.pathId !== shown
      arrow.hidden = offPath || Math.hypot(dx, dy) < 64
    })
  }

  get shownPath() {
    return this.nodeTargets.find((node) => node.dataset.pathId && !node.hidden)?.dataset.pathId
  }
}
