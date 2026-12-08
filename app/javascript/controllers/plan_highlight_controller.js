import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["status"]
  static values = { hint: String }

  preview(event) {
    const link = event.target.closest("a[data-hotspot-room-id]")
    if (!link || !window.matchMedia("(hover: none)").matches || link === this.armed) return

    event.preventDefault()
    this.disarm()
    this.armed = link
    this.on(event)
    if (this.hasStatusTarget) this.statusTarget.textContent = `${link.getAttribute("aria-label")}. ${this.hintValue}`
  }

  disarm() {
    if (this.armed) this.pair({ target: this.armed }).forEach((el) => el.removeAttribute("data-highlighted"))
    this.armed = null
  }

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
