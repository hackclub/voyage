import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["field"]

  submitShortcut(event) {
    if (event.key !== "Enter" || !(event.metaKey || event.ctrlKey)) return

    event.preventDefault()
    this.fieldTarget.form?.requestSubmit()
  }

  // execCommand preserves the browser's native undo stack (Ctrl+Z); deprecated
  // but still the only API that does this.
  write(text) {
    this.fieldTarget.focus()

    if (!document.execCommand("insertText", false, text)) {
      const { selectionStart: from, selectionEnd: to, value } = this.fieldTarget
      this.fieldTarget.value = value.slice(0, from) + text + value.slice(to)
      this.fieldTarget.selectionStart = this.fieldTarget.selectionEnd = from + text.length
    }

    this.fieldTarget.dispatchEvent(new Event("input", { bubbles: true }))
  }

  inline(event) {
    const { prefix, suffix = event.params.prefix, placeholder = "text" } = event.params
    const field = this.fieldTarget
    const { selectionStart, selectionEnd } = field
    const highlighted = field.value.slice(selectionStart, selectionEnd)
    const selected = highlighted.trim()
    // Markdown ignores markers with a space just inside them.
    const from = selectionStart + highlighted.length - highlighted.trimStart().length
    const to = from + selected.length
    field.setSelectionRange(from, to)

    // Markdown also ignores markers that span list items or paragraphs, so each line gets its own pair.
    const lines = selected.split("\n").map((line) => {
      const [, lead, text, trail] = line.match(/^(\s*(?:(?:[-*+>]|\d+\.|#{1,6}|\[[ xX]\])\s+)*)(.*?)(\s*)$/)
      const marked = text.startsWith(prefix) && text.endsWith(suffix) && text.length > prefix.length + suffix.length
      return { lead, text, trail, marked }
    })
    const filled = lines.filter(({ text }) => text)

    if (filled.length > 0 && filled.every(({ marked }) => marked)) {
      this.write(lines.map(({ lead, text, trail, marked }) =>
        lead + (marked ? text.slice(prefix.length, text.length - suffix.length) : text) + trail).join("\n"))
      return
    }

    const before = field.value.slice(Math.max(0, from - prefix.length), from)
    const after = field.value.slice(to, to + suffix.length)
    if (before === prefix && after === suffix) {
      field.setSelectionRange(from - prefix.length, to + suffix.length)
      this.write(selected)
      return
    }

    if (filled.length > 0) {
      this.write(lines.map(({ lead, text, trail, marked }) =>
        lead + (text && !marked ? prefix + text + suffix : text) + trail).join("\n"))
      return
    }

    this.write(selected + prefix + placeholder + suffix)
    const start = to + prefix.length
    field.setSelectionRange(start, start + placeholder.length)
  }

  block(event) {
    const { prefix } = event.params
    const field = this.fieldTarget
    const { selectionStart: from, selectionEnd: to } = field
    const start = field.value.lastIndexOf("\n", from - 1) + 1
    const end = field.value.indexOf("\n", to)
    const stop = end === -1 ? field.value.length : end

    const lines = field.value.slice(start, stop).split("\n")
    const marked = lines.every((line) => line.startsWith(prefix))
    const written = lines
      .map((line) => (marked ? line.slice(prefix.length) : prefix + line))
      .join("\n")

    field.setSelectionRange(start, stop)
    this.write(written)
    // Caret only, not a selection: a selection is what the next keystroke
    // replaces, so leaving the line highlighted wiped it on the next keypress.
    field.setSelectionRange(start + written.length, start + written.length)
  }

  insert(event) {
    this.write(event.params.text)
  }

  link() {
    const field = this.fieldTarget
    const { selectionStart: from, selectionEnd: to } = field
    const selected = field.value.slice(from, to) || "text"

    this.write(`[${selected}](https://)`)
    field.setSelectionRange(from + selected.length + 3, field.selectionEnd - 1)
  }
}
