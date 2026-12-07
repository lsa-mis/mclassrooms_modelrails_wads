import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  on(event) {
    this.pair(event).forEach((el) => el.setAttribute("data-highlighted", ""))
  }

  off(event) {
    this.pair(event).forEach((el) => el.removeAttribute("data-highlighted"))
  }

  pair(event) {
    const source = event.target.closest("[data-hotspot-room-id], li[data-room-id]")
    if (!source) return []
    const id = source.dataset.hotspotRoomId || source.dataset.roomId
    return this.element.querySelectorAll(`[data-hotspot-room-id="${id}"], li[data-room-id="${id}"]`)
  }
}
