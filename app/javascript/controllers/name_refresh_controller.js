import { Controller } from "@hotwired/stimulus"

let initialCheckStarted = false

export default class extends Controller {
  static targets = ["status", "reload"]
  static values = { url: String }

  connect() {
    this.onBlur = () => { if (this.waiting) this.away = true }
    this.onVisibility = () => {
      if (document.hidden) this.onBlur()
      else this.checkOnReturn()
    }
    this.onFocus = () => this.checkOnReturn()
    this.onInput = () => { this.dirty = true }
    window.addEventListener("blur", this.onBlur)
    window.addEventListener("focus", this.onFocus)
    document.addEventListener("visibilitychange", this.onVisibility)
    document.addEventListener("input", this.onInput)
    if (!initialCheckStarted) {
      initialCheckStarted = true
      this.check(true)
    }
  }

  disconnect() {
    window.removeEventListener("blur", this.onBlur)
    window.removeEventListener("focus", this.onFocus)
    document.removeEventListener("visibilitychange", this.onVisibility)
    document.removeEventListener("input", this.onInput)
  }

  editing() {
    this.waiting = true
    this.away = false
    this.message("Return to this tab after saving your Auth profile.")
  }

  checkOnReturn() {
    if (!this.waiting || !this.away || document.hidden) return
    this.waiting = false
    this.check()
  }

  async check(quiet = false) {
    if (!quiet) this.message("Checking your Auth profile…")
    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        credentials: "same-origin",
        redirect: "error",
        headers: {
          Accept: "application/json",
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content
        }
      })
      if (!response.ok) throw new Error("Refresh failed")
      const { status } = await response.json()
      if (!this.element.isConnected) return
      if (status === "updated") {
        if (!this.dirty) return this.reload()
        this.message("Your name was updated. Reload when you finish editing.")
        this.reloadTarget.hidden = false
      } else if (quiet) {
        return
      } else if (status === "unchanged") {
        this.message("Auth still shows the same name. Check your profile and try again.")
      } else if (status === "unavailable") {
        this.message("Auth couldn't be reached. Try again shortly.")
      } else {
        this.message("Click Refresh name to reconnect to Auth.")
      }
    } catch {
      if (!quiet && this.element.isConnected) this.message("Couldn't check your name. Click Refresh name to try again.")
    }
  }

  message(text) {
    this.statusTarget.textContent = text
    this.statusTarget.hidden = false
  }

  reload() { window.location.reload() }
}
