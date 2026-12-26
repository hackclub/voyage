import { Controller } from "@hotwired/stimulus"
import { SETTINGS, enabled } from "settings"

export default class extends Controller {
  static targets = ["spread", "cover", "pages", "tab", "panel"]
  static OPEN = "is-open"
  static INSTANT = "is-instant"
  static FLIP = 340
  static STAGGER = 80
  static MAX_LEAVES = 3
  static SLIDE = 640
  static BESIDE = "(width >= 64rem)"

  connect() {
    this.wide = window.matchMedia(this.constructor.BESIDE)
    this.resized = () => this.place()
    this.wide.addEventListener("change", this.resized)
    this.opened = this.element.classList.contains(this.constructor.OPEN)
    this.page = Math.max(0, this.tabTargets.findIndex((tab) => tab.getAttribute("aria-selected") === "true"))
    this.under = this.isSheet(this.page) ? 0 : this.page
    this.element.classList.add(this.constructor.INSTANT)
    this.sync()
    this.place()
  }

  disconnect() {
    this.wide.removeEventListener("change", this.resized)
    this.leaves?.forEach((leaf) => leaf.remove())
    this.sliding?.cancel()
  }

  // In tab order: the sheets come last in the page but not in the tab row.
  get panels() {
    return this.tabTargets.map((tab) => this.panelTargets.find((panel) => panel.dataset.page === tab.dataset.page))
  }

  isSheet(index) {
    return this.panels[index]?.hasAttribute("data-sheet")
  }

  get sheets() {
    return this.panelTargets.filter((panel) => panel.hasAttribute("data-sheet"))
  }

  // On wide screens the sheets sit beside the open book on every page; narrower ones keep them behind tabs.
  get beside() {
    return this.wide.matches
  }

  place() {
    if (this.beside && this.isSheet(this.page)) return this.go(this.under, { animate: false })
    this.sliding?.cancel()
    this.show(this.page)
  }

  get animated() {
    return enabled(SETTINGS.transitions)
  }

  open({ instant = false, focus = true } = {}) {
    if (this.opened) return

    this.opened = true
    this.element.classList.toggle(this.constructor.INSTANT, instant || !this.animated)
    this.sync()
    if (focus) this.tabTargets[this.page].focus({ preventScroll: true })
  }

  openFromCover(event) {
    this.open({ instant: this.fromKeyboard(event) })
  }

  close(event, { instant = false } = {}) {
    if (!this.opened || this.element.inert) return

    const hadFocus = [ this.spreadTarget, ...this.sheets ].some((el) => el.contains(document.activeElement))
    this.opened = false
    this.element.classList.toggle(this.constructor.INSTANT, instant || this.fromKeyboard(event) || !this.animated)
    this.sync()
    if (hadFocus) this.coverTarget.focus({ preventScroll: true })
  }

  // Runs in the capture phase so a click on the map closes the book instead of opening a region.
  closeFromOutside(event) {
    if (!this.opened || event.detail === 0 || !event.target.closest?.(".overview__stage, .home-book-backdrop")) return

    event.preventDefault()
    event.stopPropagation()
    this.close(event)
  }

  // The tour points at things inside the book, so it asks the book to show that page first.
  reveal(event) {
    const index = this.panels.findIndex((panel) => panel.contains(event.target))
    if (index === -1) return

    this.open({ instant: true, focus: false })
    this.go(index, { animate: false })
  }

  select(event) {
    this.go(this.tabTargets.indexOf(event.currentTarget))
  }

  move(event) {
    const tabs = this.tabTargets.filter((tab) => tab.checkVisibility())
    const last = tabs.length - 1
    const here = tabs.indexOf(event.currentTarget)
    const next = {
      ArrowDown: here === last ? 0 : here + 1,
      ArrowRight: here === last ? 0 : here + 1,
      ArrowUp: here === 0 ? last : here - 1,
      ArrowLeft: here === 0 ? last : here - 1,
      Home: 0,
      End: last
    }[event.key]
    if (next === undefined) return

    event.preventDefault()
    this.go(this.tabTargets.indexOf(tabs[next]), { animate: false })
    tabs[next].focus()
  }

  // A button activated by Enter or Space fires a click with detail 0.
  fromKeyboard(event) {
    return event instanceof KeyboardEvent || event?.detail === 0
  }

  go(to, { animate = this.animated } = {}) {
    if (to === this.page || to < 0 || (this.beside && this.isSheet(to))) return

    const from = this.page
    this.page = to
    this.tabTargets.forEach((tab, i) => {
      tab.setAttribute("aria-selected", i === to)
      tab.tabIndex = i === to ? 0 : -1
    })

    if (animate && this.opened) {
      return this.isSheet(from) || this.isSheet(to) ? this.slide(from, to) : this.flip(from, to)
    }

    this.turn = null
    this.leaves?.forEach((leaf) => leaf.remove())
    this.sliding?.cancel()
    this.show(to)
  }

  slide(from, to) {
    const out = this.isSheet(to)
    const sheet = this.panels[out ? to : from]
    const turn = (this.turn = {})
    const tucked = { transform: "translateX(0) rotate(0deg) scale(0.97)", zIndex: -1 }
    const peak = { transform: "translateX(52%) rotate(5deg) scale(0.97)" }
    const settled = { transform: "translateX(0) rotate(-1.2deg) scale(1)", zIndex: 2 }
    const keyframes = [
      { ...tucked, offset: 0, easing: "cubic-bezier(0.2, 0.7, 0.3, 1)" },
      { ...peak, zIndex: -1, offset: 0.48 },
      { ...peak, zIndex: 2, offset: 0.48, easing: "cubic-bezier(0.45, 0, 0.2, 1)" },
      { ...settled, offset: 1 }
    ]

    this.leaves?.forEach((leaf) => leaf.remove())
    this.sliding?.cancel()
    this.show(to)
    if (!out) {
      sheet.hidden = false
      sheet.inert = true
    }

    this.sliding = sheet.animate(keyframes, { duration: this.constructor.SLIDE, fill: "both", direction: out ? "normal" : "reverse" })
    this.sliding.finished.then(() => {
      if (this.turn !== turn) return
      this.sliding.cancel()
      this.sliding = null
      this.show(to)
    }, () => {})
  }

  flip(from, to) {
    const { FLIP, STAGGER, MAX_LEAVES } = this.constructor
    const forward = to > from
    const count = Math.min(Math.abs(to - from), MAX_LEAVES)
    const turn = (this.turn = {})
    const angles = forward ? [ "0deg", "-180deg" ] : [ "-180deg", "0deg" ]

    this.leaves?.forEach((leaf) => leaf.remove())
    this.sliding?.cancel()
    this.show(to)

    // The old page stays on the half the leaf hasn't covered yet, so the new page only shows where the leaf lifts off it.
    const leaving = this.panels[from]
    leaving.hidden = false
    leaving.inert = true
    leaving.classList.add("is-leaving")
    this.panels[to].classList.add("is-arriving")
    this.pagesTarget.dataset.turn = forward ? "forward" : "back"

    this.leaves = Array.from({ length: count }, () => {
      const leaf = document.createElement("div")
      leaf.className = "home-book__leaf"
      leaf.setAttribute("aria-hidden", "true")
      this.pagesTarget.append(leaf)
      return leaf
    })

    const turning = this.leaves.map((leaf, i) => leaf.animate(
      [ { transform: `rotateY(${angles[0]})` }, { transform: `rotateY(${angles[1]})` } ],
      { duration: FLIP, delay: i * STAGGER, easing: "cubic-bezier(0.45, 0, 0.25, 1)", fill: "both" }
    ).finished)

    Promise.allSettled(turning).then(() => {
      if (this.turn !== turn) return
      this.leaves.forEach((leaf) => leaf.remove())
      this.leaves = []
      this.show(to)
    })
  }

  show(index) {
    const sheet = this.isSheet(index)
    if (!sheet) this.under = index
    delete this.pagesTarget.dataset.turn
    this.panels.forEach((panel, i) => {
      const beside = this.beside && this.isSheet(i)
      panel.classList.remove("is-leaving", "is-arriving")
      panel.inert = beside ? !this.opened : sheet && i !== index
      panel.hidden = i !== index && !beside && !(sheet && i === this.under)
      if (i === index) panel.scrollTop = 0
    })
    this.remember()
  }

  sync() {
    this.element.classList.toggle(this.constructor.OPEN, this.opened)
    this.coverTarget.setAttribute("aria-expanded", this.opened)
    this.spreadTarget.inert = !this.opened
    if (this.beside) this.sheets.forEach((sheet) => { sheet.inert = !this.opened })
    this.dispatch("toggle", { detail: { open: this.opened } })
    this.remember()
  }

  // Replaces rather than pushes, so turning pages doesn't fill the back button's history.
  remember() {
    const url = new URL(location.href)
    if (this.opened) url.searchParams.set("book", this.tabTargets[this.page].dataset.page)
    else url.searchParams.delete("book")
    if (url.href === location.href) return

    const history = window.Turbo?.navigator.history
    history ? history.replace(url, history.restorationIdentifier) : window.history.replaceState(window.history.state, "", url)
  }
}
