import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["error"]

  static values = {
    url: String,
    interval: { type: Number, default: 1000 }
  }

  connect() {
    this.fetching = false
    this.timer = null
    this.poll()
  }

  disconnect() {
    this.stopPolling()
    this.request?.abort()
    this.request = null
    this.fetching = false
  }

  poll() {
    if (this.timer) return

    this.timer = setInterval(() => {
      this.fetchRefreshCounts()
    }, this.intervalValue)
  }

  stopPolling() {
    if (this.timer) {
      clearInterval(this.timer)
      this.timer = null
    }
  }

  async fetchRefreshCounts() {
    if (this.fetching) return

    this.fetching = true
    const request = new AbortController()
    this.request = request
    const timeout = setTimeout(() => request.abort(), 10000)

    try {
      const response = await fetch(this.urlValue, {
        signal: request.signal,
        headers: {
          'Accept': 'text/vnd.turbo-stream.html'
        }
      })
      if (this.request !== request) return

      if (response.ok) {
        const html = await response.text()
        if (this.request !== request) return
        if (request.signal.aborted) throw new Error("Request aborted")
        Turbo.renderStreamMessage(html)

        // 完了またはエラー時はポーリング停止
        const completedCard = document.querySelector('.refresh-counts-completed')
        const errorCard = document.querySelector('.refresh-counts-error')
        if (completedCard || errorCard) {
          this.stopPolling()
        }
      } else if (response.status === 401) {
        // セッション切れの場合は、ログインし直せるプレイリスト更新の画面へ移動する
        this.stopPolling()
        window.location.href = '/spotify/playlist_updates'
      } else {
        throw new Error(`Refresh counts request failed: ${response.status}`)
      }
    } catch (error) {
      if (this.request !== request) return
      console.error('Refresh counts fetch error:', error)
      this.stopPolling()
      this.showError()
    } finally {
      clearTimeout(timeout)
      if (this.request === request) {
        this.request = null
        this.fetching = false
      }
    }
  }

  retry() {
    if (this.fetching) return

    this.hideError()
    this.poll()
    return this.fetchRefreshCounts()
  }

  showError() {
    if (this.hasErrorTarget) {
      this.errorTarget.hidden = false
    }
  }

  hideError() {
    if (this.hasErrorTarget) {
      this.errorTarget.hidden = true
    }
  }
}
