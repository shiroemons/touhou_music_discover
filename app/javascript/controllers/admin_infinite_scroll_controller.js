import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["container", "rows", "sentinel", "status", "retry"]
  static values = {
    enabled: Boolean,
    nextUrl: String
  }

  connect() {
    if (!this.enabledValue || !this.hasSentinelTarget || !this.nextUrlValue) return

    this.loading = false
    this.paused = false
    this.abortController = null
    this.observer = new IntersectionObserver((entries) => {
      if (entries.some((entry) => entry.isIntersecting)) this.loadNextPage()
    }, {
      root: this.hasContainerTarget ? this.containerTarget : null,
      rootMargin: "240px 0px"
    })
    this.observer.observe(this.sentinelTarget)
  }

  disconnect() {
    this.observer?.disconnect()
    this.abortController?.abort()
  }

  retry() {
    if (this.loading || !this.nextUrlValue) return

    this.paused = false
    this.hideRetry()
    this.loadNextPage()
  }

  async loadNextPage() {
    if (this.loading || this.paused || !this.nextUrlValue) return

    this.loading = true
    this.hideRetry()
    this.setStatus(this.statusText("loadingText", "読み込み中..."))
    const abortController = new AbortController()
    this.abortController = abortController

    try {
      const response = await fetch(this.nextUrlValue, {
        headers: {
          Accept: "text/html",
          "X-Requested-With": "XMLHttpRequest"
        },
        signal: abortController.signal
      })
      if (!response.ok) throw new Error(`HTTP ${response.status}`)

      const html = await response.text()
      const documentFragment = new DOMParser().parseFromString(html, "text/html")
      const incomingRowsTarget = documentFragment.querySelector("[data-admin-infinite-scroll-target='rows']")
      const nextPanel = documentFragment.querySelector("[data-controller~='admin-infinite-scroll']")
      if (!incomingRowsTarget || !nextPanel) throw new Error("Invalid infinite scroll response")

      const incomingRows = Array.from(incomingRowsTarget.children)
      incomingRows.forEach((row) => this.appendRow(row))

      this.nextUrlValue = nextPanel?.dataset.adminInfiniteScrollNextUrlValue || ""

      if (this.nextUrlValue) {
        this.setStatus(this.statusText("readyText", "下までスクロールすると追加で読み込みます"))
        this.observeAgain()
      } else {
        this.finish()
      }
    } catch (error) {
      if (error?.name === "AbortError") return

      this.paused = true
      this.setStatus(this.statusText("errorText", "読み込みに失敗しました"))
      this.showRetry()
    } finally {
      if (this.abortController === abortController) this.abortController = null
      this.loading = false
    }
  }

  // 同じ配信日がページをまたぐときは、見出しを繰り返さず最後の一覧に継ぎ足す。
  appendRow(row) {
    const last = this.rowsTarget.lastElementChild
    if (last?.dataset.group && last.dataset.group === row.dataset.group) {
      const items = row.querySelector("[data-group-items]")
      last.querySelector("[data-group-items]").append(...items.children)
    } else {
      this.rowsTarget.appendChild(row)
    }
  }

  // 通知が来るのは、見える・見えないが変わったときだけ。広い画面では、読み足しても末尾が見えたままのことがあり、
  // 監視し直さないと、スクロールもできずにそこで止まる。
  observeAgain() {
    this.observer.unobserve(this.sentinelTarget)
    this.observer.observe(this.sentinelTarget)
  }

  finish() {
    this.observer?.disconnect()
    if (this.hasSentinelTarget) this.sentinelTarget.remove()
    this.hideRetry()
    this.setStatus(this.statusText("completeText", "すべて読み込みました"))
  }

  statusText(name, fallback) {
    return this.hasStatusTarget ? this.statusTarget.dataset[name] || fallback : fallback
  }

  showRetry() {
    if (this.hasRetryTarget) this.retryTarget.hidden = false
  }

  hideRetry() {
    if (this.hasRetryTarget) this.retryTarget.hidden = true
  }

  setStatus(message) {
    if (!this.hasStatusTarget) return

    this.statusTarget.textContent = message
  }
}
