import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["clock"]

  #interval

  clockTargetConnected(clock) {
    const startedAt = Date.parse(clock.dateTime)
    const tick = () => {
      const seconds = Math.min(8 * 3600, Math.max(0, Math.floor((Date.now() - startedAt) / 1000)))
      clock.textContent = new Date(seconds * 1000).toISOString().slice(11, 19)
    }

    tick()
    this.#interval = setInterval(tick, 1000)
  }

  clockTargetDisconnected() {
    clearInterval(this.#interval)
    if (this.element.isConnected && !this.hasClockTarget) {
      document.querySelector(".card-timer[complete]")?.reload()
    }
  }

  beforeCache() {
    this.element.removeAttribute("complete")
    this.element.replaceChildren()
  }

  reload() {
    if (!document.hidden) this.element.reload()
  }

  check({ detail }) {
    if (!detail.success) window.alert("Timer change failed. Check your connection and try again.")
  }
}
