import { Controller } from "@hotwired/stimulus"

// 下が空くほど大きい画面では、たたまずに見せる。CSS だけで中身を出すと、支援技術には閉じたままと伝わる。
export default class extends Controller {
  connect() {
    if (window.matchMedia("(min-width: 2256px) and (min-height: 1200px)").matches) this.element.open = true
  }
}
