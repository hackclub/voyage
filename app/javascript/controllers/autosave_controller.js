import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

export default class extends Controller {
  static targets = ["field", "media", "previewDialog", "previewFrame", "previewNotice", "submit", "uploadNotice"]
  static values = { url: String, mediaUrl: String, previewUrl: String, delay: { type: Number, default: 800 } }

  connect() {
    this.saved = this.snapshot()
    this.element.addEventListener("input", this.schedule)
    this.element.addEventListener("change", this.upload)
    this.element.addEventListener("lapse-picker:applied", this.lapseApplied)
    this.element.addEventListener("submit", this.holdSubmit)
    this.element.addEventListener("turbo:submit-end", this.resumeAfterFailure)
    document.addEventListener("turbo:before-cache", this.showReady)
    document.addEventListener("visibilitychange", this.flushWhenHidden)
    window.addEventListener("pagehide", this.flush)
  }

  disconnect() {
    clearTimeout(this.timer)
    this.element.removeEventListener("input", this.schedule)
    this.element.removeEventListener("change", this.upload)
    this.element.removeEventListener("lapse-picker:applied", this.lapseApplied)
    this.element.removeEventListener("submit", this.holdSubmit)
    this.element.removeEventListener("turbo:submit-end", this.resumeAfterFailure)
    document.removeEventListener("turbo:before-cache", this.showReady)
    document.removeEventListener("visibilitychange", this.flushWhenHidden)
    window.removeEventListener("pagehide", this.flush)
  }

  schedule = () => {
    if (this.submitting) return

    clearTimeout(this.timer)
    this.timer = setTimeout(this.flush, this.delayValue)
  }

  flushWhenHidden = () => {
    if (document.visibilityState === "hidden") this.flush()
  }

  flush = () => {
    clearTimeout(this.timer)
    if (this.submitting) return

    const values = this.snapshot()
    if (values === this.saved) return

    this.saved = values
    const body = new FormData()
    this.fieldTargets.forEach((field) => body.append(field.name, field.value))
    if (this.lapseIds) {
      body.append("devlog[lapse_ids][]", "")
      this.lapseIds.forEach((id) => body.append("devlog[lapse_ids][]", id))
      Object.entries(this.lapseKinds).forEach(([id, kind]) => body.append(`devlog[lapse_kinds][${id}]`, kind))
    }
    this.inFlight = fetch(this.urlValue, {
      method: "PATCH",
      body,
      keepalive: true,
      headers: { "X-CSRF-Token": this.#csrfToken() }
    }).then((response) => { if (!response.ok) this.saved = null })
      .catch(() => { this.saved = null })
  }

  // Ticked boxes count only once the picker applies them, since closing it without applying restores them.
  lapseApplied = (event) => {
    const boxes = event.target.querySelectorAll("input[type=checkbox][name='devlog[lapse_ids][]']:checked")
    this.lapseIds = Array.from(boxes, (box) => box.value)
    const kinds = event.target.querySelectorAll("input[type=radio][name^='devlog[lapse_kinds]']:checked:not(:disabled)")
    this.lapseKinds = Object.fromEntries(Array.from(kinds, (radio) => [radio.name.match(/\[([^\]]+)\]$/)[1], radio.value]))
    this.flush()
  }

  // Files that fail to upload stay in the input, so the post still sends them.
  upload = (event) => {
    if (!this.hasMediaUrlValue || !this.hasMediaTarget || event.target !== this.mediaTarget) return

    this.#uploadMedia()
  }

  mediaRemoved({ detail: { file } }) {
    if (this.mediaTarget.files.length === 0) this.uploadNoticeTarget.hidden = true
    const index = this.sending?.findIndex((sent, i) => !this.discarded.has(i) && this.#sameFile(sent, file))
    if (index >= 0) this.discarded.add(index)
  }

  removeMedia(event) {
    this.#streamRequest(event.currentTarget.dataset.url, { method: "DELETE" })
  }

  // The preview is rendered from the saved draft, so it waits for the save and any upload to finish.
  preview() {
    this.flush()
    // Files the server refused would be refused again, so only an upload that got no response is retried.
    if (this.uploadUnanswered && !this.uploading) this.#uploadMedia()

    const frame = this.previewFrameTarget
    const loading = document.createElement("p")
    loading.className = "text-sm text-ink-500"
    loading.textContent = "Loading…"
    frame.replaceChildren(loading)
    this.previewNoticeTarget.hidden = true
    this.previewDialogTarget.showModal()
    Promise.allSettled([this.inFlight, this.uploading].filter(Boolean)).then(() => {
      if (!this.previewDialogTarget.open) return

      this.previewNoticeTarget.hidden = !this.hasMediaTarget || this.mediaTarget.files.length === 0
      frame.src = this.previewUrlValue
    })
  }

  // Without a src the frame fetches again on the next open, and a playing video stops.
  clearPreview() {
    this.previewFrameTarget.removeAttribute("src")
    this.previewFrameTarget.replaceChildren()
  }

  // A save or upload still in flight could recreate the draft after the post deletes it, so the post waits for it.
  holdSubmit = (event) => {
    clearTimeout(this.timer)
    // A shorter label would let the button move up a line beside the payout text.
    this.submitTarget.style.minWidth = `${this.submitTarget.offsetWidth}px`
    const pending = [this.inFlight, this.uploading].filter(Boolean)
    if (!this.holding && (this.submitting || pending.length === 0)) {
      this.submitting = true
      return
    }

    event.preventDefault()
    event.stopImmediatePropagation()
    if (this.holding) return

    this.holding = true
    const uploading = Boolean(this.uploading)
    if (uploading) this.#showUploading()
    const submitter = event.submitter
    Promise.allSettled(pending).then(() => {
      this.holding = false
      this.showReady()
      // Posting now would send the same files again with no sign that the first try failed.
      if (uploading && this.uploadUnanswered) return

      this.inFlight = null
      this.uploading = null
      this.submitting = true
      this.element.requestSubmit(submitter)
    })
  }

  showReady = () => {
    if (!this.readyLabel) return

    this.submitTarget.replaceChildren(...this.readyLabel)
    this.submitTarget.disabled = false
    this.readyLabel = null
  }

  resumeAfterFailure = (event) => {
    if (event.detail?.success) return

    this.submitting = false
    const status = event.detail?.fetchResponse?.statusCode
    if (!status || status >= 500) this.uploadNoticeTarget.hidden = this.mediaTarget.files.length === 0
  }

  snapshot() {
    return JSON.stringify([this.fieldTargets.map((field) => field.value), this.lapseIds ?? null, this.lapseKinds ?? null])
  }

  #showUploading() {
    this.readyLabel = Array.from(this.submitTarget.childNodes)
    this.submitTarget.replaceChildren("Uploading…")
    this.submitTarget.disabled = true
  }

  #uploadMedia() {
    this.uploadNoticeTarget.hidden = true
    if (this.uploading || this.mediaTarget.files.length === 0) return

    const request = this.#sendChosenMedia().finally(() => {
      this.sending = null
      if (this.uploading === request) this.uploading = null
    })
    this.uploading = request
  }

  // Files chosen during an upload are sent after it, so that no file is sent twice.
  async #sendChosenMedia() {
    while (this.mediaTarget.files.length > 0) {
      const chosen = this.mediaTarget.files
      this.sending = Array.from(chosen)
      this.discarded = new Set()
      const body = new FormData()
      this.sending.forEach((file) => body.append("media[]", file))
      const { ok, html } = await this.#streamRequest(this.mediaUrlValue, { method: "POST", body })

      this.uploadUnanswered = ok === null && this.mediaTarget.files.length > 0
      this.uploadNoticeTarget.hidden = !this.uploadUnanswered
      if (ok) await this.#settleSentMedia(html)
      else if (this.mediaTarget.files === chosen) return
    }
  }

  async #settleSentMedia(html) {
    const { sending, discarded } = this
    this.sending = null
    const saved = sending.filter((_, index) => !discarded.has(index))
    const remaining = new DataTransfer()
    Array.from(this.mediaTarget.files).forEach((file) => {
      const index = saved.findIndex((sent) => this.#sameFile(sent, file))
      if (index >= 0) saved.splice(index, 1)
      else remaining.items.add(file)
    })
    this.mediaTarget.files = remaining.files
    this.mediaTarget.dispatchEvent(new Event("change", { bubbles: true }))
    if (discarded.size === 0) return

    // The draft lists its files oldest first, so the ones just sent are last.
    const template = new DOMParser().parseFromString(html, "text/html").querySelector("template")
    const urls = Array.from(template.content.querySelectorAll("[data-url]"), (button) => button.dataset.url)
      .slice(-sending.length)
    for (const index of discarded) await this.#streamRequest(urls[index], { method: "DELETE" })
  }

  #sameFile(a, b) {
    return a.name === b.name && a.size === b.size && a.lastModified === b.lastModified
  }

  #streamRequest(url, options) {
    return fetch(url, {
      ...options,
      headers: { "X-CSRF-Token": this.#csrfToken(), Accept: "text/vnd.turbo-stream.html" }
    }).then(async (response) => {
      const answered = response.headers.get("Content-Type")?.includes("turbo-stream")
      const html = answered ? await response.text() : ""
      if (answered) Turbo.renderStreamMessage(html)
      // A proxy error or a rate limit says nothing about the files, so it counts as no response.
      return { ok: response.ok || (answered ? false : null), html }
    }).catch(() => ({ ok: null, html: "" }))
  }

  #csrfToken() {
    return document.querySelector("meta[name=csrf-token]")?.content
  }
}
