import { Controller } from "@hotwired/stimulus"
import { originalSongAssignmentHistoryFor } from "./admin_original_song_assignment_history.mjs"
import { describeOriginalSongTerms } from "./admin_original_song_unresolved.mjs"
import { showAdminToast } from "./admin_toast_controller.mjs"

export default class extends Controller {
  static values = {
    leaveMessage: { type: String, default: "保存していない原曲があります。保存せずに移動しますか？" },
    pendingMessage: { type: String, default: "候補を確認中です。終わってからもう一度保存してください。" },
    unresolvedMessage: { type: String, default: "%{terms}は、まだ原曲が決まっていません。保存すると、この文字は消えます。このまま保存しますか？" }
  }

  connect() {
    this.history = originalSongAssignmentHistoryFor(this.element)
    this.saving = false
    this.listeners = [
      [this.element, "submit", (event) => this.confirmSubmit(event)],
      [this.element, "turbo:submit-start", () => this.startSaving()],
      [this.element, "turbo:submit-end", (event) => this.finishSaving(event)],
      [document, "turbo:before-visit", (event) => this.confirmVisit(event)],
      [window, "beforeunload", (event) => this.confirmUnload(event)]
    ]
    this.listeners.forEach(([target, type, listener]) => target.addEventListener(type, listener))
  }

  disconnect() {
    this.listeners.forEach(([target, type, listener]) => target.removeEventListener(type, listener))
  }

  get unsaved() {
    return !this.saving && this.history.dirty
  }

  confirmSubmit(event) {
    if (this.history.pending) {
      event.preventDefault()
      showAdminToast(this.pendingMessageValue, { variant: "info" })
      return
    }

    const terms = this.history.unsettledTerms
    if (terms.length === 0) return

    const message = this.unresolvedMessageValue.replace("%{terms}", () => describeOriginalSongTerms(terms))
    if (!window.confirm(message)) event.preventDefault()
  }

  // 保存後の転送でも turbo:before-visit が出るので、送信を始めた時点で確認を止める。
  startSaving() {
    this.saving = true
  }

  finishSaving(event) {
    if (!event.detail.success) this.saving = false
  }

  confirmVisit(event) {
    if (!this.unsaved || window.confirm(this.leaveMessageValue)) return

    event.preventDefault()
    // 選ぶだけで送る絞り込みが、表示中の一覧と違う条件のまま残らないようにする。
    document.querySelectorAll('form[role="search"]').forEach((form) => form.reset())
  }

  confirmUnload(event) {
    if (this.unsaved) event.preventDefault()
  }
}
