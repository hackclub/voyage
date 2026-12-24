import { Controller } from "@hotwired/stimulus"

const REQUIREMENTS = {
  write_devlogs: [1, 5], comment_on_profile: [1, 3], comment_on_project: [1, 3], follow_user: [1, 5],
  follow_project: [1, 3], mutual_follow: [1, 2], leave_guestbook_sticker: [1, 3], find_rainbow_pot: [1, 2],
  circuit_streak: [1, 4]
}
const SHIP_MIN_HOURS = 5
const ARCADE_KINDS = ["play_arcade_game", "beat_arcade_game", "reach_arcade_target"]

// A step's column decides its path and its place in the trail, so positions and path keys are rewritten
// from the DOM after every drag, move, add or remove. The selected node's fields are moved into the
// inspector; they stay inside the form, so every step still submits.
export default class extends Controller {
  static targets = ["list", "path", "paths", "step", "afterLane", "stepTemplate", "prizeTemplate", "pathTemplate", "problems",
    "inspector", "empty", "addForkButton", "addPathButton"]

  initialize() {
    this.sortable = import("sortablejs").then((module) => module.default)
  }

  connect() {
    this.refresh()
    const failed = [...this.pathTargets, ...this.stepTargets].find((node) => node.dataset.hasErrors === "true")
    if (failed) this.show(failed)
  }

  fieldsOf(node) {
    return node.fields ??= node.querySelector(":scope > .trail-inspector__fields")
  }

  // Required fields of an unselected node are hidden, so the browser can't focus them on submit.
  reveal(event) {
    if (this.revealing) return
    const node = [...this.stepTargets, ...this.pathTargets].find((n) => this.fieldsOf(n).contains(event.target))
    if (!node) return
    this.revealing = true
    requestAnimationFrame(() => { this.revealing = false })
    if (node !== this.selected) this.show(node)
  }

  listTargetConnected(list) {
    this.sortable.then((Sortable) => {
      list.sorter = Sortable.create(list, {
        group: "trail-steps",
        draggable: ".trail-step",
        handle: ".trail-node",
        animation: 150,
        onEnd: () => this.changed()
      })
    })
  }

  listTargetDisconnected(list) {
    list.sorter?.destroy()
  }

  select(event) {
    this.show(event.currentTarget.closest(".trail-step, .trail-branch"))
  }

  show(node) {
    this.hide()
    this.selected = node
    node.classList.add("is-selected")
    const fields = this.fieldsOf(node)
    fields.hidden = false
    this.inspectorTarget.append(fields)
    this.emptyTarget.hidden = true
  }

  hide() {
    if (!this.selected) return
    this.selected.classList.remove("is-selected")
    this.selected.fields.hidden = true
    if (this.selected.isConnected) this.selected.append(this.selected.fields)
    else this.selected.fields.remove()
    this.selected = null
    this.emptyTarget.hidden = false
  }

  addStep(event) {
    const list = event.currentTarget.closest(".trail-segment, .trail-branch")
      .querySelector(":scope > [data-trail-editor-target~='list']")
    const template = event.params.template === "prize" ? this.prizeTemplateTarget : this.stepTemplateTarget
    list.insertAdjacentHTML("beforeend", this.fromTemplate(template))
    this.changed()
    this.show(list.lastElementChild)
    this.selected.fields.querySelector("select")?.focus()
  }

  addPath() {
    const count = this.visible(this.pathTargets).length === 0 ? 2 : 1
    for (let i = 0; i < count; i++) {
      this.pathsTarget.insertAdjacentHTML("beforeend", this.fromTemplate(this.pathTemplateTarget))
    }
    this.changed()
    this.show(this.pathsTarget.children[this.pathsTarget.children.length - count])
    this.selected.fields.querySelector("input[type=text]")?.focus()
  }

  // Publishing needs one ship step per route.
  randomize() {
    const existing = this.visible(this.stepTargets).length + this.visible(this.pathTargets).length
    if (existing && !confirm("Replace the whole trail with random steps?")) return

    this.hide()
    this.visible(this.stepTargets).forEach((step) => this.discard(step))
    this.visible(this.pathTargets).forEach((path) => this.discard(path))

    const pathCount = Math.random() < 0.5 ? 0 : this.between(2, 3)
    for (let i = 1; i <= pathCount; i++) {
      this.pathsTarget.insertAdjacentHTML("beforeend", this.fromTemplate(this.pathTemplateTarget))
      this.fieldsOf(this.pathsTarget.lastElementChild).querySelector("input[name$='[name]']").value = `Path ${i}`
    }
    this.refresh()

    const extras = [...this.stepTemplateTarget.content.querySelector("select[name$='[kind]']").options]
      .map((option) => option.value).filter((kind) => kind && kind !== "ship_project" && !ARCADE_KINDS.includes(kind))
    const [before, ...rest] = this.lists()
    if (pathCount) {
      this.fillList(before, 1, this.between(0, 2), extras)
      rest.slice(0, -1).forEach((list) => this.fillList(list, 0, this.between(1, 2), extras))
      this.fillList(rest.at(-1), 0, this.between(0, 2), extras)
    } else {
      this.fillList(before, 1, this.between(2, 4), extras)
    }
    this.changed()
  }

  fillList(list, ships, extraCount, extras) {
    const kinds = [...Array(ships).fill("ship_project"),
      ...Array.from({ length: extraCount }, () => extras[Math.floor(Math.random() * extras.length)])]
    for (let i = kinds.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      [kinds[i], kinds[j]] = [kinds[j], kinds[i]]
    }
    kinds.forEach((kind) => {
      list.insertAdjacentHTML("beforeend", this.fromTemplate(this.stepTemplateTarget))
      const fields = this.fieldsOf(list.lastElementChild)
      const select = fields.querySelector("select[name$='[kind]']")
      select.value = kind
      const [min, max] = REQUIREMENTS[kind] ?? [1, 1]
      fields.querySelector("input[name$='[requirement]']").value = this.between(min, max)
      fields.querySelector("input[name$='[descriptor]']").value = select.selectedOptions[0].text
      if (kind === "circuit_streak") fields.querySelector("input[name$='[min_members]']").value = this.between(2, 4)
      if (kind === "ship_project") {
        fields.querySelector("input[name$='[min_hours]']").value = SHIP_MIN_HOURS
        fields.querySelector("input[name$='[descriptor]']").value = `Ship a project (${SHIP_MIN_HOURS}h+)`
      }
    })
  }

  between(min, max) {
    return min + Math.floor(Math.random() * (max - min + 1))
  }

  removeStep() {
    const step = this.selected
    this.hide()
    this.discard(step)
    this.changed()
  }

  removePath() {
    const path = this.selected
    const steps = this.visible(path.querySelectorAll(".trail-step"))
    if (steps.length && !confirm(`Delete this path and its ${steps.length} ${steps.length === 1 ? "step" : "steps"}?`)) return

    this.hide()
    steps.forEach((step) => this.discard(step))
    this.discard(path)
    this.changed()
  }

  moveUp(event) {
    this.move(event, -1)
  }

  moveDown(event) {
    this.move(event, 1)
  }

  // Moving past the end of a column continues into the next column, so every column is reachable by keyboard.
  move(event, delta) {
    const step = this.selected
    const lists = this.lists()
    const list = step.parentElement
    const steps = this.visible(list.children)
    const neighbour = steps[steps.indexOf(step) + delta]

    if (neighbour) {
      delta < 0 ? neighbour.before(step) : neighbour.after(step)
    } else {
      const next = lists[lists.indexOf(list) + delta]
      if (!next) return
      delta < 0 ? next.append(step) : next.prepend(step)
    }
    event.currentTarget.focus()
    this.changed()
  }

  changed() {
    this.refresh()
    this.element.dispatchEvent(new Event("change", { bubbles: true }))
  }

  refresh() {
    const paths = this.visible(this.pathTargets)
    const [before, ...rest] = this.listTargets
    const after = rest.at(-1)
    this.afterLaneTarget.hidden = paths.length === 0
    this.addForkButtonTarget.hidden = paths.length > 0
    this.addPathButtonTarget.hidden = paths.length === 0
    if (paths.length === 0) before.append(...after.children)

    paths.forEach((path, index) => {
      path.querySelector(":scope > [data-trail-editor-position]").value = index + 1
      const name = this.fieldsOf(path).querySelector("input[name$='[name]']").value.trim()
      path.querySelector("[data-trail-editor-title]").textContent = name || "Unnamed path"
    })

    let position = 0
    let number = 0
    this.lists().forEach((list) => {
      this.visible(list.children).forEach((step) => {
        position += 1
        step.querySelector("[data-trail-editor-position]").value = position
        step.querySelector("[data-trail-editor-path-key]").value = list.dataset.pathKey
        if (step.dataset.prize === "true") {
          this.summarisePrize(step)
        } else {
          step.querySelector("[data-trail-editor-number]").textContent = ++number
          this.summarise(step)
        }
      })
    })

    this.showProblems(paths)
  }

  summarisePrize(step) {
    const fields = this.fieldsOf(step)
    const names = [...fields.querySelectorAll("select")]
      .filter((select) => select.value)
      .map((select) => select.selectedOptions[0].text)
    const gems = Number(fields.querySelector("input[name$='[gems]']").value)
    if (gems > 0) names.push(`${gems} gems`)
    step.querySelector("[data-trail-editor-title]").textContent =
      new Intl.ListFormat("en", { type: "conjunction" }).format(names) || "Empty prize"
    step.querySelector("[data-trail-editor-kind]").textContent = "Prize"
  }

  summarise(step) {
    const fields = this.fieldsOf(step)
    const kind = fields.querySelector("select[name$='[kind]']")
    const times = Number(fields.querySelector("input[name$='[requirement]']").value)
    const title = fields.querySelector("input[name$='[descriptor]']").value.trim()
    step.querySelector("[data-trail-editor-title]").textContent = title || "Untitled step"
    step.querySelector("[data-trail-editor-kind]").textContent =
      kind.value ? `${kind.selectedOptions[0].text}${times > 1 ? ` ×${times}` : ""}` : ""
    const circuitSize = fields.querySelector("[data-trail-editor-circuit-size]")
    circuitSize.hidden = kind.value !== "circuit_streak"
    circuitSize.querySelectorAll("input").forEach((input) => { input.disabled = circuitSize.hidden })
    const shipHours = fields.querySelector("[data-trail-editor-ship-hours]")
    shipHours.hidden = kind.value !== "ship_project"
    shipHours.querySelectorAll("input").forEach((input) => { input.disabled = shipHours.hidden })
    this.showArcadeFields(fields, kind.value)
  }

  // "Any game" stays out of a target step, whose target only means something in one game, and a beat
  // step offers only the games that can be won.
  showArcadeFields(fields, kind) {
    const arcade = fields.querySelector("[data-trail-editor-arcade]")
    const game = arcade.querySelector("select[name$='[arcade_game]']")
    const beatable = arcade.dataset.beatable.split(" ")
    arcade.hidden = !ARCADE_KINDS.includes(kind)
    for (const option of game.options) {
      option.disabled = option.value ? kind === "beat_arcade_game" && !beatable.includes(option.value) : kind === "reach_arcade_target"
    }
    if (!arcade.hidden && game.selectedOptions[0].disabled) game.value = [...game.options].find((option) => !option.disabled).value
    const variant = arcade.querySelector("[data-trail-editor-arcade-variant]")
    variant.hidden = game.value !== "lights"
    const target = arcade.querySelector("[data-trail-editor-arcade-target]")
    target.hidden = kind !== "reach_arcade_target"
    target.querySelector("label").textContent = JSON.parse(arcade.dataset.targetLabels)[game.value] ?? "Target"
    for (const part of [arcade, variant, target]) {
      part.querySelectorAll("input, select").forEach((input) => { input.disabled = arcade.hidden || part.hidden })
    }
  }

  showProblems(paths) {
    const ships = (list) => this.visible(list.children)
      .filter((step) => this.fieldsOf(step).querySelector("[name$='[kind]']").value === "ship_project").length
    const lists = this.lists()
    const shared = ships(lists[0]) + (paths.length ? ships(lists.at(-1)) : 0)
    const pathLists = paths.map((path) => path.querySelector(":scope > [data-trail-editor-target~='list']"))
    const fewest = shared + (pathLists.length ? Math.min(...pathLists.map(ships)) : 0)

    const problems = []
    if (paths.length === 1) problems.push("A fork needs at least two paths.")
    if (fewest < 1) problems.push("Every route needs at least one ship-a-project step.")
    if (this.visible(this.stepTargets).some((step) => step.dataset.prize === "true" &&
      step.querySelector("[data-trail-editor-title]").textContent === "Empty prize")) {
      problems.push("A prize has nothing in it.")
    }
    paths.forEach((path, index) => {
      if (this.visible(pathLists[index].children).length) return
      problems.push(`${path.querySelector("[data-trail-editor-title]").textContent} has no steps.`)
    })

    this.problemsTarget.replaceChildren(...problems.map((text) => Object.assign(document.createElement("li"), { textContent: text })))
    this.problemsTarget.hidden = problems.length === 0
  }

  lists() {
    return this.listTargets.filter((list) => !list.closest("[hidden]"))
  }

  visible(elements) {
    return [...elements].filter((element) => element.matches(".trail-step, .trail-branch") && !element.hidden)
  }

  discard(element) {
    if (element.dataset.newRecord === "true") {
      element.remove()
    } else {
      element.querySelector("input[name$='[_destroy]']").value = "1"
      element.hidden = true
    }
  }

  // A counter rather than a random suffix: randomize adds a dozen records in one millisecond.
  fromTemplate(template) {
    this.added = (this.added ?? 0) + 1
    return template.innerHTML.replaceAll("NEW_RECORD", `${Date.now()}${String(this.added).padStart(4, "0")}`)
  }
}
