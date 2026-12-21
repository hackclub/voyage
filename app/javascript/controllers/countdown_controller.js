import { Controller } from "@hotwired/stimulus"

// Keeps the server-rendered time left current while the page stays open. Same format as CountdownHelper#countdown_text.
export default class extends Controller {
  static values = { at: String, doneLabel: String }

  connect() {
    this.timer = setInterval(() => this.render(), 30_000)
    this.doneTimer = setTimeout(() => this.render(), Math.min(Math.max(new Date(this.atValue) - Date.now(), 0), 2 ** 31 - 1))
  }

  disconnect() {
    clearInterval(this.timer)
    clearTimeout(this.doneTimer)
  }

  atValueChanged() {
    this.render()
  }

  render() {
    const minutes = Math.max(Math.ceil((new Date(this.atValue) - Date.now()) / 60_000), 0)
    const days = Math.floor(minutes / 1440)
    const hours = Math.floor((minutes % 1440) / 60)
    const mins = minutes % 60

    if (minutes === 0 && this.hasDoneLabelValue) return this.finish()

    if (days > 0) this.element.textContent = `${days}d ${hours}h`
    else if (hours > 0) this.element.textContent = `${hours}h ${mins}m`
    else this.element.textContent = `${mins}m`
  }

  finish() {
    const button = this.element.closest("button")
    if (!button) return

    button.disabled = false
    button.removeAttribute("title")
    button.textContent = this.doneLabelValue
  }
}
