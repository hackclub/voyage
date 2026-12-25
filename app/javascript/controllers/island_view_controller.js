import { Controller } from "@hotwired/stimulus"
import { reducedMotion } from "settings"

// Matches the width where the region panel stops sitting beside the map.
const NARROW = "(width < 64rem)"
const HINT_KEY = "island-view-hint-seen"
const NODE_REACH = 20

// The focused island as a walkable 3D scene over the map. The scene is built on the first focus
// and kept for the page; devices that can't run it, or run it slowly, keep the flat map and its walker.
// The camera follows the map's own zoom, so at rest the island sits exactly on the map art.
// The element is Turbo-permanent, so a form submit re-renders the page around a scene that keeps running.
export default class extends Controller {
  static targets = ["canvas", "marker", "hint"]
  static values = { spec: String, height: String, sprites: String, regions: Object }

  connect() {
    clearTimeout(this.teardown)
    this.teardown = null
    this.depth()
  }

  // Turbo moves a permanent element into the new page, which disconnects and reconnects it in one go.
  disconnect() {
    this.teardown = setTimeout(() => this.destroy(), 0)
  }

  destroy() {
    clearTimeout(this.hiding)
    this.view?.destroy()
    this.view = null
    this.loading = null
    this.shown = null
    this.overview?.removeAttribute("data-island-view")
  }

  // The permanent element keeps its old attributes, so the new page's start positions are copied over.
  adopt({ detail: { newBody } }) {
    const next = newBody.querySelector(`#${this.element.id}`)
    const regions = next?.getAttribute("data-island-view-regions-value")
    if (regions && regions !== this.element.getAttribute("data-island-view-regions-value")) {
      this.element.setAttribute("data-island-view-regions-value", regions)
    }
  }

  regionsValueChanged() {
    this.shown = null
  }

  get overview() {
    return this.element.closest("[data-explore-depth]") || document.querySelector("[data-explore-depth]")
  }

  get map() {
    return this.overview?.querySelector("[data-map-zoom-target='map']")
  }

  depth() {
    const root = this.overview
    const id = root?.dataset.exploreDepth === "region" ? root.dataset.exploreRegion : null
    const region = id && this.regionsValue[id]
    if (region && !this.unavailable && !window.matchMedia(NARROW).matches) this.show(id, region)
    else this.hide()
  }

  async show(id, region) {
    this.wanted = id
    const view = await this.load(region)
    if (!view || this.wanted !== id) return
    clearTimeout(this.hiding)
    if (this.shown !== id) {
      const scale = this.spec.scale
      const xs = region.outline.map(([x]) => x), ys = region.outline.map(([, y]) => y)
      const centre = [(Math.min(...xs) + Math.max(...xs)) / 2 * scale, (Math.min(...ys) + Math.max(...ys)) / 2 * scale]
      view.setFocus(this.spec.regions.indexOf(region.slug))
      view.straighten()
      view.track(...centre, () => this.mapView())
      view.place(region.start[0] * scale, region.start[1] * scale)
      this.shown = id
      this.moving = false
      this.arrived = null
      this.destination = null
      this.standing = undefined
      this.walkSinceLastVisit(region)
    }
    this.live = true
    view.resume()
    this.toggle(true)
    this.showHint()
  }

  // The view keeps rendering through the fade and until it has turned back to the map's angle,
  // because the water under the map follows it until then.
  hide() {
    this.wanted = null
    const on = this.element.classList.contains("island-view--on")
    this.toggle(false)
    this.dismissHint()
    if (!this.view || !on) return this.view?.pause()
    this.view.straighten()
    const fade = performance.now() + this.fadeMs()
    clearTimeout(this.hiding)
    const finish = () => {
      if (performance.now() < fade || !this.view?.settled()) return (this.hiding = setTimeout(finish, 50))
      this.view.pause()
      this.release()
    }
    finish()
  }

  fadeMs() {
    return Math.max(...getComputedStyle(this.element).transitionDuration.split(",").map((d) => parseFloat(d) * (d.includes("ms") ? 1 : 1000)))
  }

  // Where map unit 0,0 falls on the canvas and CSS pixels per map unit, read from the map SVG's live box.
  mapView() {
    const svg = this.map
    if (!svg) return null
    const { x: vx, y: vy, width: vw, height: vh } = svg.viewBox.baseVal
    const box = svg.getBoundingClientRect()
    const canvas = this.canvasTarget.getBoundingClientRect()
    const s = Math.min(box.width / vw, box.height / vh)
    return {
      x: box.left - canvas.left + (box.width - vw * s) / 2 - vx * s,
      y: box.top - canvas.top + (box.height - vh * s) / 2 - vy * s,
      s
    }
  }

  release() {
    this.live = false
    this.markerTarget.hidden = true
    this.dispatch("frame", { target: window, detail: { project: null } })
  }

  frame() {
    if (!this.live) return
    const box = this.canvasTarget.getBoundingClientRect()
    const scale = this.spec.scale
    const ground = this.view.ground()
    const me = this.view.position()
    this.placeMarker(me)
    this.checkArrival(me)
    this.dispatch("frame", {
      target: window,
      detail: {
        project: (x, y) => {
          const p = this.view.project(x * scale, y * scale)
          return { x: box.left + p.x, y: box.top + p.y }
        },
        ground: { ...ground, e: ground.e + box.left, f: ground.f + box.top },
        here: this.standing
      }
    })
  }

  placeMarker({ target }) {
    const marker = this.markerTarget
    marker.hidden = !target
    if (!target) return
    const p = this.view.project(target[0], target[1])
    marker.style.left = `${p.x}px`
    marker.style.top = `${p.y}px`
  }

  // `standing` is the trail stop index the voyager stands on: undefined before its first walk, null off the trail.
  // Stopping on a stop opens that step, once per arrival.
  checkArrival(me) {
    if (me.moving) {
      if (!this.moving) this.dismissHint()
      this.moving = true
      this.standing = null
      return
    }
    if (!this.moving) return
    this.moving = false
    const index = this.destination ?? this.nodeAt(me.u, me.v)?.dataset.trailIndex ?? null
    this.destination = null
    this.standing = index
    if (index !== null && index !== this.arrived) {
      this.arrived = index
      this.node(index)?.click()
    }
  }

  nodes() {
    return [...document.querySelectorAll(`.map-trail-frame[data-region="${this.shown}"] [data-trail-target~="node"]:not([hidden])`)]
  }

  node(index) {
    return this.nodes().find((n) => n.dataset.trailIndex === String(index))
  }

  nodeAt(u, v) {
    const here = this.view.project(u, v)
    const scale = this.spec.scale
    return this.nodes().find((node) => {
      const p = this.view.project(Number(node.dataset.mapX) * scale, Number(node.dataset.mapY) * scale)
      return Math.hypot(p.x - here.x, p.y - here.y) < NODE_REACH
    })
  }

  walkToNode({ detail: { region, index } }) {
    if (!this.live || region !== this.shown) return
    const node = this.node(index)
    if (!node) return
    const scale = this.spec.scale
    if (!this.view.walkTo(Number(node.dataset.mapX) * scale, Number(node.dataset.mapY) * scale)) return
    this.arrived = this.destination = String(index)
  }

  // The trail marks where the voyager stood on the last visit when steps were finished since then.
  walkSinceLastVisit(region) {
    const trail = document.querySelector(`.map-trail-frame[data-region="${this.shown}"] .map-trail[data-walk-from]`)
    if (!trail) return
    const from = this.node(trail.dataset.walkFrom)
    delete trail.dataset.walkFrom
    if (!from) return
    const scale = this.spec.scale
    this.view.place(Number(from.dataset.mapX) * scale, Number(from.dataset.mapY) * scale)
    if (!this.view.walkTo(region.start[0] * scale, region.start[1] * scale)) return this.view.place(region.start[0] * scale, region.start[1] * scale)
    this.arrived = this.destination = trail.dataset.trailHereValue || null
  }

  // A click on the ground replaces any walk to a trail stop.
  freeWalk() {
    this.destination = null
  }

  turnLeft() {
    this.view?.turn(-1)
    this.dismissHint()
  }

  turnRight() {
    this.view?.turn(1)
    this.dismissHint()
  }

  turned(event) {
    if (event.key === "ArrowLeft" || event.key === "ArrowRight") this.dismissHint()
  }

  showHint() {
    if (!this.hasHintTarget) return
    let seen = false
    try { seen = localStorage.getItem(HINT_KEY) === "1" } catch {}
    this.hintTarget.hidden = seen
  }

  dismissHint() {
    if (!this.hasHintTarget || this.hintTarget.hidden) return
    this.hintTarget.hidden = true
    if (!this.live) return
    try { localStorage.setItem(HINT_KEY, "1") } catch {}
  }

  reset() {
    this.hide()
  }

  // The overview is replaced on every render while this element is kept, so its attribute is set every time.
  toggle(on) {
    this.overview?.toggleAttribute("data-island-view", on)
    if (this.element.classList.contains("island-view--on") === on) return
    this.element.classList.toggle("island-view--on", on)
    this.dispatch("toggle", { detail: { open: on } })
  }

  load(region) {
    this.loading ||= this.mount(region).catch((error) => {
      console.warn("island view unavailable, keeping the 2D map", error)
      this.unavailable = true
      return null
    })
    return this.loading
  }

  async mount(region) {
    if (reducedMotion()) {
      this.unavailable = true
      return null
    }
    const worker = import.meta.resolve("island_engine")
    const { mount, canRun } = await import("island_engine")
    if (!canRun()) {
      this.unavailable = true
      return null
    }
    this.spec = await (await fetch(this.specValue)).json()
    const scale = this.spec.scale
    const view = await mount(this.canvasTarget, {
      spec: this.spec, heightUrl: this.heightValue, spriteUrl: this.spritesValue, worker,
      region: this.spec.regions.indexOf(region.slug), start: [region.start[0] * scale, region.start[1] * scale],
      onSlow: () => this.fallback(),
      onFrame: () => this.frame()
    })
    if (!this.element.isConnected) {
      view.destroy()
      return null
    }
    view.pause()
    return (this.view = view)
  }

  fallback() {
    this.unavailable = true
    clearTimeout(this.hiding)
    this.toggle(false)
    this.dismissHint()
    this.view?.destroy()
    this.view = null
    this.release()
  }
}
