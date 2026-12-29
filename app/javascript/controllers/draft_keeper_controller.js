import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { key: String, sentTo: { type: String, default: "/projects/\\d+" } }

  connect() {
    // Read from the form, not Stimulus targets, which miss fields joined to it by a form attribute.
    this.fields = [ ...this.element.elements ].filter((field) => field.dataset.draftKeeperTarget === "field")
    this.restore()
    this.fields.forEach((field) => field.addEventListener("input", this.save))
    // Cleared on submit success, not on submit itself: clearing eagerly would lose the text if the server bounces it.
    this.element.addEventListener("turbo:submit-end", this.clearOnSuccess)
  }

  disconnect() {
    this.fields.forEach((field) => field.removeEventListener("input", this.save))
    this.element.removeEventListener("turbo:submit-end", this.clearOnSuccess)
  }

  // Turbo "success" includes a bounced redirect too, so only a redirect to a page matching sentTo confirms it went through.
  clearOnSuccess = (event) => {
    if (!event.detail?.success) return

    const url = event.detail.fetchResponse?.response?.url || ""
    if (new RegExp(this.sentToValue).test(new URL(url, window.location.href).pathname)) this.clear()
  }

  save = () => {
    const kept = {}
    this.fields.forEach((field) => {
      const value = field.type === "checkbox" ? String(field.checked) : field.value
      // An untouched default isn't kept, or it would replace a newer one from the server.
      if (value !== field.dataset.draftDefault) kept[field.name] = value
    })

    try {
      sessionStorage.setItem(this.keyValue, JSON.stringify(kept))
    } catch {
    }
  }

  restore() {
    let kept
    try {
      kept = JSON.parse(sessionStorage.getItem(this.keyValue) || "null")
    } catch {
      return
    }
    if (!kept) return

    this.fields.forEach((field) => {
      const value = kept[field.name]
      if (!value) return

      if (field.type === "checkbox") field.checked = value === "true"
      else field.value = value
    })
    this.dispatch("restored")
  }

  clear = () => {
    try {
      sessionStorage.removeItem(this.keyValue)
    } catch {
    }
  }
}
