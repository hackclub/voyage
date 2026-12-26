import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["panel"]

  open() {
    this.panelTarget.showModal()
    // Turbo drops a click on a link inside a lazy frame until the frame's first load has fully finished.
    this.panelTarget.querySelectorAll("turbo-frame[loading=lazy]").forEach((frame) => { frame.loading = "eager" })
  }

  close() {
    this.panelTarget.close()
  }
}
