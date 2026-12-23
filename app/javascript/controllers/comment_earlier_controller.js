import { Controller } from "@hotwired/stimulus"

// A link to a folded comment must open the fold, or the browser has nothing to scroll to.
export default class extends Controller {
  connect() {
    this.reveal = this.reveal.bind(this)
    window.addEventListener("hashchange", this.reveal)
    this.reveal()
  }

  disconnect() {
    window.removeEventListener("hashchange", this.reveal)
  }

  reveal() {
    let id
    try { id = decodeURIComponent(window.location.hash.slice(1)) } catch { return }
    id ||= new URLSearchParams(window.location.search).get("show")
    const target = id && document.getElementById(id)
    if (!target || !this.element.contains(target)) return

    this.element.open = true
    target.scrollIntoView({ block: "center" })
    if (target.matches("textarea")) target.focus({ preventScroll: true })
  }
}
