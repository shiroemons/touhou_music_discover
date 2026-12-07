import { Controller } from "@hotwired/stimulus"

const EDITABLE = "input, textarea, select, [contenteditable]"

// 「/」で検索欄へ移る。画面の中に検索欄があればそこへ、なければ上部の「全体から探す」へ。
export default class extends Controller {
  focus(event) {
    if (event.key !== "/" || event.defaultPrevented || event.isComposing) return
    if (event.ctrlKey || event.metaKey || event.altKey) return
    if (event.target.closest?.(EDITABLE) || document.querySelector("dialog[open]")) return

    const input = this.searchInputs().find((candidate) => candidate.checkVisibility())
    if (!input) return

    event.preventDefault()
    input.focus()
    input.select()
  }

  searchInputs() {
    return ["main", ".adm-top"].flatMap((area) => (
      Array.from(this.element.querySelectorAll(`${area} form[role="search"] input[type="search"][name="q"]`))
    ))
  }
}
