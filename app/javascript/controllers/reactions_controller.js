import { Controller } from "@hotwired/stimulus"

const OPEN_MS = 300
const CLOSE_MS = 250
const HOLD_MS = 450
const HOLD_SLOP_PX = 10
const GAP_PX = 8
const NAME_PX = 28

// The button just clicked: the pointer is still over its replacement, which would otherwise open the row again.
let clicked = null

export default class extends Controller {
  static targets = ["main", "more", "picker", "option"]

  initialize() {
    this.place = this.place.bind(this)
    this.outside = (event) => { if (!this.element.contains(event.target)) this.close() }
  }

  disconnect() {
    clearTimeout(this.holdTimer)
    this.close()
  }

  hover(event) {
    if (event.pointerType !== "mouse") return

    this.stay()
    if (clicked === this.mainTarget.id || this.isOpen) return
    this.openTimer = setTimeout(() => this.open(), OPEN_MS)
  }

  stay() {
    clearTimeout(this.closeTimer)
  }

  leave(event) {
    if (event.pointerType !== "mouse") return

    clicked = null
    clearTimeout(this.openTimer)
    if (!this.pinned) this.closeTimer = setTimeout(() => this.close(), CLOSE_MS)
  }

  hold(event) {
    this.held = false
    if (event.pointerType === "mouse") return

    this.start = [event.clientX, event.clientY]
    this.holdTimer = setTimeout(() => {
      this.held = true
      this.pinned = true
      this.open()
    }, HOLD_MS)
  }

  move(event) {
    if (!this.start) return
    if (Math.hypot(event.clientX - this.start[0], event.clientY - this.start[1]) > HOLD_SLOP_PX) this.release()
  }

  release() {
    this.start = null
    clearTimeout(this.holdTimer)
  }

  menu(event) {
    if (this.start || this.held) event.preventDefault()
  }

  main(event) {
    // The click that ends a long press only opened the row. A keyboard click has no pointer behind it.
    if (this.held && event.detail > 0) {
      this.held = false
      event.preventDefault()
      return
    }

    this.submitting()
  }

  // Focus moves to the button that keeps its id, so Turbo can restore it after replacing the form.
  pick() {
    this.mainTarget.focus({ preventScroll: true })
    this.submitting()
  }

  // Turbo disables the clicked button while it submits, which would drop the focus.
  keepFocus(event) {
    event.detail.formSubmission.submitter?.removeAttribute("disabled")
  }

  toggle() {
    if (this.isOpen && this.pinned) return this.close()

    this.open()
    this.pinned = true
    const current = this.optionTargets.find((option) => option.getAttribute("aria-pressed") === "true")
    const option = current ?? this.optionTargets[0]
    option.focus({ preventScroll: true })
  }

  keydown(event) {
    const index = this.optionTargets.indexOf(event.target)
    const step = { ArrowRight: 1, ArrowLeft: -1 }[event.key]
    if (index < 0 || !step) return

    event.preventDefault()
    const count = this.optionTargets.length
    this.optionTargets[(index + step + count) % count].focus({ preventScroll: true })
  }

  escape() {
    if (!this.isOpen) return

    const inside = this.pickerTarget.contains(document.activeElement)
    this.close()
    if (inside) this.moreTarget.focus({ preventScroll: true })
  }

  focusout(event) {
    if (event.relatedTarget && !this.element.contains(event.relatedTarget)) this.close()
  }

  submitting() {
    clicked = this.mainTarget.id
    this.close()
  }

  open() {
    clearTimeout(this.openTimer)
    clearTimeout(this.closeTimer)
    if (this.isOpen) return

    this.pickerTarget.showPopover()
    this.moreTarget.setAttribute("aria-expanded", "true")
    this.place()
    window.addEventListener("scroll", this.place, { capture: true, passive: true })
    window.addEventListener("resize", this.place)
    document.addEventListener("pointerdown", this.outside)
  }

  close() {
    clearTimeout(this.openTimer)
    clearTimeout(this.closeTimer)
    this.pinned = false
    window.removeEventListener("scroll", this.place, { capture: true })
    window.removeEventListener("resize", this.place)
    document.removeEventListener("pointerdown", this.outside)
    if (!this.isOpen) return

    this.pickerTarget.hidePopover()
    this.moreTarget.setAttribute("aria-expanded", "false")
  }

  place() {
    const anchor = this.mainTarget.getBoundingClientRect()
    const { offsetWidth: width, offsetHeight: height } = this.pickerTarget
    const above = anchor.top - height - GAP_PX
    const right = document.documentElement.clientWidth - width - GAP_PX

    this.pickerTarget.style.left = `${Math.max(GAP_PX, Math.min(anchor.left, right))}px`
    this.pickerTarget.style.top = `${above > NAME_PX ? above : anchor.bottom + NAME_PX}px`
  }

  get isOpen() {
    return this.hasPickerTarget && this.pickerTarget.matches(":popover-open")
  }
}
