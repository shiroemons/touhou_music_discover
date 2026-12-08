import { Controller } from "@hotwired/stimulus"

const STORAGE_KEY = "touhou-admin-page-width"

// 本文を中央に置くか、画面いっぱいに広げるか。最初の表示には、描画の前に _page_width_init が当てる。
export default class extends Controller {
  static targets = ["button"]

  connect() {
    this.update()
  }

  set(event) {
    const width = event.currentTarget.value
    document.documentElement.dataset.adminPageWidth = width
    try {
      localStorage.setItem(STORAGE_KEY, width)
    } catch (_error) {
      // 保存できなくても、開いている間は切り替わる。
    }
    this.update()
  }

  update() {
    const width = document.documentElement.dataset.adminPageWidth
    this.buttonTargets.forEach((button) => button.setAttribute("aria-pressed", String(button.value === width)))
  }
}
