import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["body", "counter", "media", "files"]
  static values = { min: Number }

  connect() {
    this.urls = []
    this.count()
    if (this.hasMediaTarget && this.mediaTarget.files.length > 0) this.listFiles()
  }

  disconnect() {
    this.#revoke()
  }

  count() {
    const length = this.bodyTarget.value.trim().length
    const remaining = this.minValue - length
    this.counterTarget.textContent = length > 0 && remaining > 0
      ? `${remaining} more character${remaining === 1 ? "" : "s"}`
      : ""
  }

  listFiles() {
    this.#revoke()
    const files = Array.from(this.mediaTarget.files)
    this.filesTarget.replaceChildren(...files.map((file, index) => this.#item(file, index)))
    this.filesTarget.hidden = files.length === 0
  }

  remove(event) {
    const index = Number(event.currentTarget.dataset.index)
    const files = Array.from(this.mediaTarget.files)
    const [ removed ] = files.splice(index, 1)
    const transfer = new DataTransfer()
    files.forEach((file) => transfer.items.add(file))
    this.mediaTarget.files = transfer.files
    this.listFiles()
    this.dispatch("removed", { detail: { file: removed } })
  }

  toggle(event) {
    const button = event.currentTarget
    const section = document.getElementById(button.getAttribute("aria-controls"))
    if (!section) return

    const open = section.hidden
    section.hidden = !open
    button.setAttribute("aria-expanded", String(open))
    if (open) section.querySelector("input:not([type=hidden]), button")?.focus()
  }

  #item(file, index) {
    const item = document.createElement("li")
    item.className = "composer__file-item"

    const url = URL.createObjectURL(file)
    this.urls.push(url)
    const preview = document.createElement(file.type.startsWith("video/") ? "video" : "img")
    preview.src = url
    preview.className = "composer__thumb"
    if (preview.tagName === "IMG") preview.alt = ""
    else preview.muted = true

    const name = document.createElement("span")
    name.className = "composer__file-name"
    name.textContent = file.name

    const remove = document.createElement("button")
    remove.type = "button"
    remove.className = "composer__file-remove"
    remove.textContent = "×"
    remove.setAttribute("aria-label", `Remove ${file.name}`)
    remove.dataset.index = index
    remove.dataset.action = "devlog-composer#remove"

    item.append(preview, name, remove)
    return item
  }

  #revoke() {
    this.urls.forEach((url) => URL.revokeObjectURL(url))
    this.urls = []
  }
}
