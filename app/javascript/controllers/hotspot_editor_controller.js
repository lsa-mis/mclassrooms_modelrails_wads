import { Controller } from "@hotwired/stimulus"

const CLOSE_RADIUS = 2.5
const MIN_CORNERS = 3
const MAX_CORNERS = 64

const clamp = (n) => Math.min(100, Math.max(0, n))
const round = (n) => Math.round(n * 10) / 10

export function toPercent({ x, y }, rect) {
  return [round(clamp(((x - rect.left) / rect.width) * 100)), round(clamp(((y - rect.top) / rect.height) * 100))]
}

export function rectToPoints([x1, y1], [x2, y2]) {
  const left = Math.min(x1, x2)
  const right = Math.max(x1, x2)
  const top = Math.min(y1, y2)
  const bottom = Math.max(y1, y2)
  return [[left, top], [right, top], [right, bottom], [left, bottom]]
}

export default class extends Controller {
  static targets = [
    "stage", "draft", "handles", "polygonTool", "rectangleTool", "finishButton", "rooms", "picker",
    "createForm", "createPoints", "createSubmit",
    "updateForm", "updatePoints", "updateSubmit", "reshapeHeading"
  ]
  static values = { updateUrl: String, cornerLabel: String }

  connect() {
    this.points = []
    this.closed = false
    this.mode = "polygon"
    this.anchor = null
    this.editingId = null
    this.render()
  }

  createSubmitTargetConnected() {
    if (this.points) this.render()
  }

  roomsTargetConnected() {
    if (!this.points || this.editingId === null) return
    if (!this.roomsTarget.querySelector(`[data-hotspot-id="${this.editingId}"]`)) this.cancelReshape()
  }

  pickerTargetConnected(picker) {
    const select = picker.querySelector("select")
    if (!select || !this.pickedRoomId) return
    if ([...select.options].some((option) => option.value === this.pickedRoomId)) select.value = this.pickedRoomId
  }

  picked(event) {
    this.pickedRoomId = event.target.value
  }

  usePolygon() { this.setMode("polygon") }
  useRectangle() { this.setMode("rectangle") }

  setMode(mode) {
    this.mode = mode
    this.anchor = null
    this.reset()
    this.polygonToolTarget.setAttribute("aria-pressed", String(mode === "polygon"))
    this.rectangleToolTarget.setAttribute("aria-pressed", String(mode === "rectangle"))
  }

  clear() {
    this.editingId = null
    this.reset()
  }

  reset() {
    this.points = []
    this.closed = false
    this.anchor = null
    this.render()
  }

  place(event) {
    if (this.closed || event.target.closest("button")) return
    const point = toPercent({ x: event.clientX, y: event.clientY }, this.stageTarget.getBoundingClientRect())

    if (this.mode === "rectangle") return this.placeRectangleCorner(point)
    if (this.points.length >= MIN_CORNERS && this.near(point, this.points[0])) return this.closeShape()
    if (this.points.length < MAX_CORNERS) this.points.push(point)
    this.render()
  }

  placeRectangleCorner(point) {
    if (!this.anchor) {
      this.anchor = point
      this.points = [point]
    } else {
      this.points = rectToPoints(this.anchor, point)
      this.anchor = null
      this.closed = true
    }
    this.render()
  }

  closeShape() {
    if (this.points.length < MIN_CORNERS) return
    this.closed = true
    this.render()
  }

  near([x1, y1], [x2, y2]) {
    return Math.hypot(x1 - x2, y1 - y2) <= CLOSE_RADIUS
  }

  reshape(event) {
    const id = Number(event.currentTarget.dataset.hotspotId)
    this.editingId = id
    this.points = JSON.parse(event.currentTarget.dataset.points).map(([x, y]) => [x, y])
    this.closed = true
    this.anchor = null
    this.updateFormTarget.action = this.updateUrlValue.replace("__ID__", id)
    this.reshapeHeadingTarget.textContent = event.currentTarget.dataset.roomTitle
    this.render()
    this.stageTarget.scrollIntoView({ block: "nearest" })
  }

  submitted(event) {
    if (!event.detail.success) return
    this.editingId = null
    this.pickedRoomId = null
    this.reset()
  }

  cancelReshape() {
    this.editingId = null
    this.reset()
  }

  startDrag(event) {
    event.preventDefault()
    event.stopPropagation()
    const index = Number(event.currentTarget.dataset.index)
    const button = event.currentTarget
    button.setPointerCapture(event.pointerId)
    const move = (e) => {
      this.points[index] = toPercent({ x: e.clientX, y: e.clientY }, this.stageTarget.getBoundingClientRect())
      this.render(index)
    }
    const stop = () => {
      button.removeEventListener("pointermove", move)
      button.removeEventListener("pointerup", stop)
    }
    button.addEventListener("pointermove", move)
    button.addEventListener("pointerup", stop)
  }

  handleClick(event) {
    event.stopPropagation()
    const index = Number(event.currentTarget.dataset.index)
    if (!this.closed && index === 0 && this.points.length >= MIN_CORNERS) this.closeShape()
  }

  handleKey(event) {
    const index = Number(event.currentTarget.dataset.index)
    const step = event.shiftKey ? 5 : 1
    const moves = { ArrowLeft: [-step, 0], ArrowRight: [step, 0], ArrowUp: [0, -step], ArrowDown: [0, step] }

    if (moves[event.key]) {
      event.preventDefault()
      const [dx, dy] = moves[event.key]
      const [x, y] = this.points[index]
      this.points[index] = [round(clamp(x + dx)), round(clamp(y + dy))]
      this.render(index)
    } else if ((event.key === "Delete" || event.key === "Backspace") && this.points.length > MIN_CORNERS) {
      event.preventDefault()
      this.points.splice(index, 1)
      this.render(Math.max(0, index - 1))
    }
  }

  render(focusIndex = null) {
    this.draftTarget.setAttribute("points", this.points.map(([x, y]) => `${x},${y}`).join(" "))
    this.renderHandles(focusIndex)

    const json = JSON.stringify(this.points)
    const ready = this.closed && this.points.length >= MIN_CORNERS
    const editing = this.editingId !== null

    this.finishButtonTarget.disabled = this.closed || this.points.length < MIN_CORNERS
    this.createPointsTargets.forEach((el) => (el.value = editing ? "" : json))
    this.updatePointsTargets.forEach((el) => (el.value = editing ? json : ""))
    this.createSubmitTargets.forEach((el) => (el.disabled = !ready || editing))
    this.updateSubmitTargets.forEach((el) => (el.disabled = !ready || !editing))
    this.createFormTargets.forEach((el) => el.classList.toggle("hidden", editing))
    this.updateFormTargets.forEach((el) => el.classList.toggle("hidden", !editing))
  }

  renderHandles(focusIndex) {
    const container = this.handlesTarget
    if (container.children.length === this.points.length) return this.positionHandles(focusIndex)

    container.replaceChildren()

    this.points.forEach(([x, y], index) => {
      const button = document.createElement("button")
      button.type = "button"
      button.dataset.index = index
      button.setAttribute("aria-label", this.cornerLabelValue.replace("%n", index + 1))
      button.className =
        "pointer-events-auto absolute flex size-11 -translate-x-1/2 -translate-y-1/2 items-center justify-center rounded-full focus-ring"
      const dot = document.createElement("span")
      dot.className = "size-4 rounded-full border-2 border-text-on-interactive bg-interactive"
      button.append(dot)
      button.addEventListener("pointerdown", (e) => this.startDrag(e))
      button.addEventListener("click", (e) => this.handleClick(e))
      button.addEventListener("keydown", (e) => this.handleKey(e))
      container.append(button)
    })

    this.positionHandles(focusIndex)
  }

  positionHandles(focusIndex) {
    this.points.forEach(([x, y], index) => {
      const button = this.handlesTarget.children[index]
      button.style.left = `${x}%`
      button.style.top = `${y}%`
    })

    if (focusIndex !== null) this.handlesTarget.children[focusIndex]?.focus({ preventScroll: true })
  }
}
