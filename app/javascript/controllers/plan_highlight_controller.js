import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  on(event) {
    this.card(event)?.setAttribute("data-highlighted", "")
  }

  off(event) {
    this.card(event)?.removeAttribute("data-highlighted")
  }

  card(event) {
    const shape = event.target.closest("[data-hotspot-room-id]")
    if (!shape) return null
    return this.element.querySelector(`li[data-room-id="${shape.dataset.hotspotRoomId}"]`)
  }
}
