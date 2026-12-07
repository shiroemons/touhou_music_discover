import { Controller } from "@hotwired/stimulus"

// ブラウザーの「戻る」は、送信時に無効にしたボタンや古い状態ごと画面を復元するので、取り直す。
export default class extends Controller {
  reload(event) {
    if (event.persisted) window.location.reload()
  }
}
