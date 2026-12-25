import { Controller } from "@hotwired/stimulus"

// Escape returns to the main card first, and only then leaves the region.
export default class extends Controller {
  static targets = ["stop", "view", "stage", "reward"]

  show(event) {
    const { region, index } = event.detail
    if (region !== this.element.dataset.region) return

    this.open(String(index))
  }

  pick(event) {
    const stop = event.currentTarget
    stop.getAttribute("aria-pressed") === "true" ? this.reset() : this.open(stop.dataset.index)
  }

  open(index) {
    const view = this.viewTargets.find((target) => target.dataset.index.split(" ").includes(index))
    if (!view || index === "main") {
      this.reset()
      if (index === "finish") this.flashReward()
      else this.dispatch("back")
      return
    }

    const key = view.dataset.index.split(" ")[0]
    this.viewTargets.forEach((target) => { target.hidden = target !== view })
    this.stage(this.selectedPath ?? key)
    this.stopTargets.forEach((stop) => stop.setAttribute("aria-pressed", String(stop.dataset.index === key)))
    view.scrollIntoView({ block: "nearest" })
  }

  // The same path has a card in more than one view, so every copy is checked.
  preview({ target }) {
    this.stage(target.dataset.index)
    this.element.querySelectorAll(".campaign-fork__radio").forEach((radio) => { radio.checked = radio.value === target.value })
    this.dispatch("path", { detail: { region: this.element.dataset.region, path: target.value } })
  }

  stage(index) {
    const match = this.stageTargets.some((stage) => stage.dataset.index === index) ? index : "main"
    this.stageTargets.forEach((stage) => { stage.hidden = stage.dataset.index !== match })
  }

  flashReward() {
    if (!this.hasRewardTarget) return
    const card = this.rewardTarget
    card.scrollIntoView({ block: "nearest" })
    card.classList.remove("is-flashing")
    void card.offsetWidth
    card.classList.add("is-flashing")
  }

  back(event) {
    if (!this.isOpen) return

    event.preventDefault()
    event.stopImmediatePropagation()
    this.reset()
    this.dispatch("back")
  }

  reset() {
    this.viewTargets.forEach((target) => { target.hidden = target.dataset.index !== "main" })
    this.stage(this.selectedPath ?? "main")
    this.stopTargets.forEach((stop) => stop.setAttribute("aria-pressed", "false"))
  }

  // The path selected in a view that is open now.
  get selectedPath() {
    const open = this.viewTargets.filter((target) => !target.hidden)
    return open.map((view) => view.querySelector(".campaign-fork__radio:checked")).find(Boolean)?.dataset.index
  }

  get isOpen() {
    return !this.element.hidden && this.viewTargets.some((target) => !target.hidden && target.dataset.index !== "main")
  }
}
