import { Controller } from "@hotwired/stimulus"

const REGIONS = "data-island-view-regions-value"

// Replaces the campaign parts of the map with freshly rendered ones after a game or a catch counts toward
// a step. The rest of the page stays, since a finished board or a running game would be lost with it.
export default class extends Controller {
  async refresh() {
    const request = (this.latest = Symbol("refresh"))
    const page = await this.fetchPage()
    if (!page || request !== this.latest || !this.element.isConnected) return

    // Each panel and trail frame keeps its own element, which holds its visibility and position.
    this.swap(page, ".map-panel[data-map-fit]", (old, fresh) => old.replaceChildren(...fresh.childNodes))
    // Fishing and tbh use trail frames without a view box for their live game.
    this.swap(page, ".map-trail-frame[data-view-box]", (old, fresh) => old.replaceChildren(...fresh.childNodes))
    this.swap(page, ".campaign-summary", (old, fresh) => old.replaceWith(fresh))
    // The voyager reads its position only when it connects. Unpinned ones stay where the member walked them.
    this.swap(page, ".map-walk[data-walk-pinned-value=true]",(old, fresh) => old.replaceWith(fresh))
    this.swap(page, ".island-view", (old, fresh) => old.setAttribute(REGIONS, fresh.getAttribute(REGIONS)))
  }

  disconnect() {
    this.latest = null
  }

  async fetchPage() {
    try {
      const response = await fetch(location.href, { headers: { Accept: "text/html" } })
      if (!response.ok) return null
      return new DOMParser().parseFromString(await response.text(), "text/html")
    } catch {
      return null
    }
  }

  swap(page, selector, replace) {
    const region = ({ dataset }) => dataset.region ?? dataset.walkRegionValue
    const fresh = new Map([...page.querySelectorAll(selector)].map((element) => [region(element), element]))
    this.element.querySelectorAll(selector).forEach((old) => {
      const match = fresh.get(region(old))
      if (match) replace(old, document.adoptNode(match))
    })
  }
}
