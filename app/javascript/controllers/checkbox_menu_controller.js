import { Controller } from "@hotwired/stimulus"

// A <details> of checkboxes in a filter form. The form is submitted once, when the menu closes with a changed choice.
export default class extends Controller {
  connect() {
    this.opened = this.choice
    document.addEventListener("pointerdown", this.onPointerDown)
    this.element.addEventListener("keydown", this.onKeydown)
  }

  disconnect() {
    document.removeEventListener("pointerdown", this.onPointerDown)
    this.element.removeEventListener("keydown", this.onKeydown)
  }

  toggle() {
    if (this.element.open) this.opened = this.choice
    else if (this.choice !== this.opened) this.element.closest("form").requestSubmit()
  }

  onPointerDown = (event) => {
    if (!this.element.contains(event.target)) this.element.open = false
  }

  onKeydown = (event) => {
    if (event.key !== "Escape" || !this.element.open) return
    this.element.open = false
    this.element.querySelector("summary").focus()
  }

  get choice() {
    return [...this.element.querySelectorAll("input:checked")].map((box) => box.value).join()
  }
}
