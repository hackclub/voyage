import { Controller } from "@hotwired/stimulus"

// Previews the unsaved edit form. Chosen files are shown from the browser instead of being uploaded.
export default class extends Controller {
  static targets = ["dialog", "frame"]
  static values = { url: String }

  connect() {
    this.fileUrls = []
  }

  disconnect() {
    this.clear()
  }

  async open() {
    this.clear()
    this.#message("Loading…", "text-sm text-ink-500")
    this.dialogTarget.showModal()

    const body = new FormData(this.element)
    const files = body.getAll("devlog[media][]").filter((file) => file.size > 0)
    body.delete("devlog[media][]")
    body.delete("_method")
    if (files.length > 0) body.append("replaces_media", "1")

    const request = this.request = new AbortController()
    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        body,
        signal: request.signal,
        headers: { "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content }
      })
      const page = new DOMParser().parseFromString(await response.text(), "text/html")
      const rendered = page.getElementById(this.frameTarget.id)
      if (!response.ok || !rendered) throw new Error(`Preview failed with ${response.status}`)
      if (request.signal.aborted) return

      this.frameTarget.replaceChildren(...rendered.childNodes)
      if (files.length > 0) this.frameTarget.querySelector(".devlog-card__content").after(this.#media(files))
    } catch {
      if (request.signal.aborted) return
      this.#message("Couldn't load the preview. Try again in a minute.", "text-sm font-semibold text-red-700")
    }
  }

  clear() {
    this.request?.abort()
    this.fileUrls.forEach((url) => URL.revokeObjectURL(url))
    this.fileUrls = []
    this.frameTarget.replaceChildren()
  }

  #message(text, className) {
    const message = document.createElement("p")
    message.className = className
    message.textContent = text
    this.frameTarget.replaceChildren(message)
  }

  #media(files) {
    const grid = document.createElement("div")
    grid.className = files.length > 1 ? "devlog-media devlog-media--grid" : "devlog-media"
    grid.append(...files.map((file) => {
      const url = URL.createObjectURL(file)
      this.fileUrls.push(url)
      const item = document.createElement(file.type.startsWith("video/") ? "video" : "img")
      item.src = url
      if (item.tagName === "VIDEO") item.controls = true
      else item.alt = file.name
      return item
    }))

    const media = document.createElement("div")
    media.className = "devlog-card__media"
    media.append(grid)
    return media
  }
}
