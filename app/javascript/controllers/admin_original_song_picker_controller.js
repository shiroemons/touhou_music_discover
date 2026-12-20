import { Controller } from "@hotwired/stimulus"
import {
  cloneOriginalSongOptions,
  isOriginalSongRedoShortcut,
  isOriginalSongUndoShortcut,
  originalSongAssignmentHistoryFor
} from "./admin_original_song_assignment_history.mjs"
import { originalSongListboxPlacement } from "./admin_original_song_listbox.mjs"
import { shouldDistributePastedRows } from "./admin_original_song_paste.mjs"
import {
  addOriginalSongOption,
  buildPendingOriginalSongTerm,
  failedOriginalSongTermOutcome,
  originalSongTermOutcome,
  originalSongTermText,
  settleOriginalSongTerm
} from "./admin_original_song_unresolved.mjs"
import { showAdminToast } from "./admin_toast_controller.mjs"

// すぐ終わる照合まで「確認中」を出すと、貼るたびに行の高さが揺れる。
const PENDING_TERM_DISPLAY_DELAY = 300

export default class extends Controller {
  static targets = ["hidden", "input", "listbox", "selected"]
  static values = {
    url: String,
    resolveUrl: String,
    initialOptions: Array,
    errorText: { type: String, default: "候補の読み込みに失敗しました。" },
    retryText: { type: String, default: "再試行" },
    overflowText: { type: String, default: "%{count}行が入りきりませんでした。" },
    autofocus: Boolean
  }

  connect() {
    this.selectedOptions = this.hasInitialOptionsValue ? [...this.initialOptionsValue] : []
    this.initialCodes = this.selectedOptions.map((option) => option.value)
    this.unresolvedTerms = []
    this.displayedPendingTermIds = new Set()
    this.termEdits = new Map()
    this.activeIndex = -1
    this.loadedQuery = null
    this.requestSequence = (this.requestSequence || 0) + 1
    this.connection = Symbol()
    this.termRequests = new Map()
    this.optionSequence = 0
    this.retryAction = null
    this.shiftKeyDown = false
    this.history = originalSongAssignmentHistoryFor(this.element)
    this.history.register(this.element, this)
    this.resolveRowPasteHandler = (event) => this.resolvePastedRow(event)
    this.element.addEventListener("admin-original-song-picker:resolve-row", this.resolveRowPasteHandler)
    this.unresolvedElement = this.findOrBuildUnresolvedElement()
    this.renderSelectedOptions()
    this.syncHiddenValue()
    this.renderUnresolvedTerms()
    this.closeSearch()
    // Turbo は描画のあとで画面を先頭へ戻すので、その後にフォーカスしないと下のほうの行が見えない。
    if (this.autofocusValue) this.autofocusFrame = requestAnimationFrame(() => this.focusInputQuietly())
  }

  disconnect() {
    cancelAnimationFrame(this.autofocusFrame)
    clearTimeout(this.blurTimer)
    this.cancelSearch()
    this.connection = null
    this.termRequests.forEach((request) => request.abort())
    this.termRequests.clear()
    this.termEdits.forEach((edit) => clearTimeout(edit.timer))
    this.element.removeEventListener("admin-original-song-picker:resolve-row", this.resolveRowPasteHandler)
    this.history.unregister(this.element)
  }

  get selection() {
    return { options: this.selectedOptions, unresolved: this.unresolvedTerms }
  }

  // 候補を選ばずに残した文字は、入れたつもりの原曲かもしれない。数えないと、保存や移動で黙って消える。
  get unsettledTerms() {
    const query = this.inputTarget.value.trim()

    return query === "" ? this.unresolvedTerms : [...this.unresolvedTerms, { query, state: "typed" }]
  }

  get changed() {
    if (this.unsettledTerms.length > 0 || this.selectedOptions.length !== this.initialCodes.length) return true

    return this.selectedOptions.some((option) => !this.initialCodes.includes(option.value))
  }

  focus() {
    // 候補一覧は欄の下に重なるので、開くと未確定の語の選択肢や修正欄が隠れる。
    clearTimeout(this.blurTimer)
    if (this.focusingQuietly || this.prefersUnresolvedTerms()) return

    this.open()
    this.loadOptions(this.inputTarget.value, { activateFirst: false })
  }

  filter() {
    if (this.prefersUnresolvedTerms()) {
      this.closeSearch()
      return
    }

    this.open()
    this.forgetCandidates()
    clearTimeout(this.searchTimer)
    this.searchTimer = setTimeout(() => {
      const query = this.inputTarget.value
      // 空の欄で先頭を選んだ状態にすると、消してから押した Enter で無関係な原曲が付く。
      this.loadOptions(query, { activateFirst: query.trim() !== "" })
    }, 150)
  }

  // 次の候補が届くまでは、打ち直す前の候補が見えている。そのまま Enter を受けると、違う原曲が付く。
  forgetCandidates() {
    this.cancelSearch()
    // 変換の確定だけでは文字が変わらず、見えている候補は正しい。
    if (this.inputTarget.value === this.loadedQuery) return

    this.activeIndex = -1
    this.updateActiveOption()
  }

  keydown(event) {
    if (this.isComposing(event)) return

    if (event.key === "Shift") {
      this.shiftKeyDown = true
      return
    }

    if (this.inputTarget.value === "" && this.isRedoShortcut(event)) {
      if (this.history.redo()) event.preventDefault()
      return
    }

    if (this.inputTarget.value === "" && this.isUndoShortcut(event)) {
      if (this.history.undo()) event.preventDefault()
      return
    }

    if (event.key === "ArrowDown") {
      event.preventDefault()
      this.moveActiveOption(1)
    } else if (event.key === "ArrowUp") {
      event.preventDefault()
      this.moveActiveOption(-1)
    } else if (event.key === "Enter") {
      // 候補がないときに既定の動作へ流すと、入力途中のフォーム全体が保存される。
      event.preventDefault()
      if (this.activeIndex >= 0) this.selectOption(this.visibleOptions()[this.activeIndex])
    } else if (event.key === "Escape") {
      // 検索欄の既定の動作に任せると、文字が消えたときの input で候補が開き直る。
      event.preventDefault()
      this.inputTarget.value = ""
      this.closeSearch()
    }
  }

  keyup(event) {
    if (event.key === "Shift") this.shiftKeyDown = false
  }

  blur() {
    this.shiftKeyDown = false
    clearTimeout(this.blurTimer)
    this.blurTimer = setTimeout(() => {
      if (this.element.contains(document.activeElement)) return

      this.close()
    }, 120)
  }

  choose(event) {
    event.preventDefault()
    this.selectOption(event.currentTarget)
  }

  retry(event) {
    event.preventDefault()
    const action = this.retryAction
    if (!action) return

    this.retryAction = null
    return action()
  }

  // 欄からフォーカスが外れると、再試行の結果が届く前に候補が閉じる。
  keepFocus(event) {
    event.preventDefault()
  }

  retryMissingQuery(event) {
    event.preventDefault()
    const term = this.unresolvedTermFor(event.currentTarget)
    if (!term) return

    if (this.missingQueryInputFor(event.currentTarget).value.trim() === "") {
      this.discardTerm(term)
    } else {
      this.resolveEditedTerm(term.id)
    }
  }

  keydownMissingQuery(event) {
    if (this.isComposing(event)) return

    if (event.key === "Enter") {
      this.retryMissingQuery(event)
    } else if (event.key === "Escape") {
      // 検索欄の既定の動作は文字を消すことで、直している途中の語が空になる。
      event.preventDefault()
      this.focusInputQuietly()
    }
  }

  filterMissingQuery(event) {
    // 変換の途中の読みで1件に決まると、意図しない原曲が入って修正欄ごと消える。
    if (event.isComposing) return

    const term = this.unresolvedTermFor(event.currentTarget)
    if (!term) return

    const edit = this.restartTermEdit(term.id)
    const query = event.currentTarget.value.trim()
    if (!query) return

    this.updateTerm(term.id, { query, error: null })
    edit.timer = setTimeout(() => this.resolveEditedTerm(term.id), 250)
  }

  // 打ち直すために一度空にしただけの語を消さないよう、欄を離れたときに外す。
  // 別のウィンドウへ移っただけなら、欄はフォーカスを持ったままなので残す。
  blurMissingQuery(event) {
    const input = event.currentTarget
    if (input.value.trim() !== "" || document.activeElement === input) return

    const term = this.unresolvedTermFor(input)
    if (term) this.discardTerm(term)
  }

  retryTerm(event) {
    event.preventDefault()
    const term = this.unresolvedTermFor(event.currentTarget)
    if (!term) return
    if (term.editable) return this.resolveEditedTerm(term.id)

    this.displayedPendingTermIds.add(term.id)
    this.updateTerm(term.id, { state: "pending" })
    return this.resolvePendingTerm(term)
  }

  removeTerm(event) {
    event.preventDefault()
    const term = this.unresolvedTermFor(event.currentTarget)
    if (term) this.discardTerm(term)
  }

  paste(event) {
    const text = event.clipboardData?.getData("text")
    if (!text || !this.hasResolveUrlValue) return

    event.preventDefault()
    const rows = this.pastedRows(text)
    if (rows.every((row) => row === "")) return
    if (rows.length > 1) {
      if (this.shouldDistributePastedRows(rows)) {
        this.resolvePastedRows(rows)
      } else {
        this.resolvePastedText(rows.join("\n"))
      }
    } else {
      this.resolvePastedText(rows[0])
    }
  }

  resolvePastedRow(event) {
    event.preventDefault()
    const text = event.detail?.text?.trim()
    if (!text) return

    this.resolvePastedText(text, { historyEntry: event.detail?.historyEntry })
  }

  remove(event) {
    event.preventDefault()
    const value = event.currentTarget.dataset.value
    this.changeSelection({
      options: this.selectedOptions.filter((option) => option.value !== value),
      unresolved: this.unresolvedTerms
    })
    if (this.currentOptions?.length > 0) this.renderOptions(this.currentOptions, { activateFirst: false })
  }

  open() {
    if (this.listboxTarget.hidden) {
      const { side, height } = originalSongListboxPlacement(
        this.listboxTarget.parentElement.getBoundingClientRect(),
        document.documentElement.clientHeight
      )
      this.listboxTarget.dataset.side = side
      this.listboxTarget.style.maxBlockSize = `${height}px`
    }

    this.listboxTarget.hidden = false
    this.inputTarget.setAttribute("aria-controls", this.listboxTarget.id)
    this.inputTarget.setAttribute("aria-expanded", "true")
  }

  close() {
    this.cancelSearch()
    this.listboxTarget.hidden = true
    this.inputTarget.setAttribute("aria-expanded", "false")
    this.activeIndex = -1
    this.updateActiveOption()
  }

  closeSearch() {
    this.retryAction = null
    this.loadedQuery = null
    this.currentOptions = []
    this.listboxTarget.replaceChildren()
    this.close()
  }

  cancelSearch() {
    clearTimeout(this.searchTimer)
    this.requestSequence += 1
    this.searchRequest?.abort()
    this.searchRequest = null
    this.listboxTarget.removeAttribute("aria-busy")
  }

  prefersUnresolvedTerms() {
    return this.inputTarget.value === "" && this.unresolvedTerms.length > 0
  }

  focusInputQuietly() {
    this.focusingQuietly = true
    this.inputTarget.focus()
    this.focusingQuietly = false
  }

  shouldDistributePastedRows(rows) {
    return shouldDistributePastedRows(rows, this.shiftKeyDown)
  }

  async loadOptions(query, { activateFirst, force = false }) {
    this.cancelSearch()
    if (!this.hasUrlValue || (!force && this.loadedQuery === query)) {
      this.activeIndex = activateFirst && this.visibleOptions().length > 0 ? 0 : -1
      this.updateActiveOption()
      return
    }

    const requestId = this.requestSequence
    const request = new AbortController()
    this.searchRequest = request
    this.retryAction = null
    this.listboxTarget.setAttribute("aria-busy", "true")

    try {
      const url = new URL(this.urlValue, window.location.origin)
      url.searchParams.set("q", query)

      const data = await this.fetchJson(url, request)
      if (requestId !== this.requestSequence || request.signal.aborted) return

      this.loadedQuery = query
      this.currentOptions = data.options || []
      this.retryAction = null
      this.renderOptions(this.currentOptions, { activateFirst })
    } catch (_error) {
      if (requestId === this.requestSequence) {
        this.loadedQuery = null
        this.renderError(() => this.loadOptions(query, { activateFirst, force: true }))
      }
    } finally {
      if (requestId === this.requestSequence) {
        this.searchRequest = null
        this.listboxTarget.removeAttribute("aria-busy")
      }
    }
  }

  async resolvePastedText(text, { historyEntry = null } = {}) {
    const term = buildPendingOriginalSongTerm(text)
    const entry = historyEntry || this.history.begin([this.historyChange()], { pending: 1 })

    this.inputTarget.value = ""
    this.closeSearch()
    this.applySelection({ options: this.selectedOptions, unresolved: [...this.unresolvedTerms, term] })
    this.history.update(entry, this.element, this.selectedOptions, this.unresolvedTerms)

    const history = this.history
    await this.resolvePendingTerm(term)
    history.complete(entry)
  }

  async resolvePendingTerm(term) {
    const connection = this.connection
    const history = this.history
    const displayTimer = setTimeout(() => {
      if (this.connection !== connection) return
      this.displayedPendingTermIds.add(term.id)
      this.renderUnresolvedTerms()
    }, PENDING_TERM_DISPLAY_DELAY)

    const outcome = await this.lookUpTerm(term)
    clearTimeout(displayTimer)
    if (this.connection !== connection) {
      history.settle(this.element, term.id, failedOriginalSongTermOutcome(term))
      return
    }
    if (!outcome) return
    this.displayedPendingTermIds.delete(term.id)

    this.history.settle(this.element, term.id, outcome)
    this.applySelection(settleOriginalSongTerm(this.selection, term.id, outcome))
    this.activateFirstUnresolvedOption()
  }

  async resolveEditedTerm(termId) {
    const connection = this.connection
    const edit = this.restartTermEdit(termId)
    const { sequence } = edit
    const term = this.unresolvedTerms.find((candidate) => candidate.id === termId)
    if (!term) return

    const outcome = await this.lookUpTerm(term)
    if (this.connection !== connection || edit.sequence !== sequence || !outcome) return

    const selection = settleOriginalSongTerm(this.selection, termId, outcome)
    if (outcome.options.length === 0) {
      this.applySelection(selection)
      return
    }

    this.changeSelection(selection)
    this.syncMissingQueryInput(termId)
  }

  async lookUpTerm(term) {
    this.termRequests.get(term.id)?.abort()
    const request = new AbortController()
    this.termRequests.set(term.id, request)
    try {
      const url = new URL(this.resolveUrlValue, window.location.origin)
      const data = await this.fetchJson(url, request, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || ""
        },
        body: JSON.stringify({ text: term.query })
      })
      if (this.termRequests.get(term.id) !== request) return null
      return originalSongTermOutcome(term, data.resolutions || [])
    } catch (error) {
      if (this.termRequests.get(term.id) !== request) return null
      const outcome = failedOriginalSongTermOutcome(term)
      if (error.resolutionError) {
        outcome.unresolved[0].error = error.resolutionError
        outcome.unresolved[0].editable = true
      }
      return outcome
    } finally {
      if (this.termRequests.get(term.id) === request) this.termRequests.delete(term.id)
    }
  }

  async fetchJson(url, request, options = {}) {
    const timeout = setTimeout(() => request.abort(), 10000)
    try {
      const response = await fetch(url.toString(), {
        ...options,
        signal: request.signal,
        headers: { Accept: "application/json", ...options.headers }
      })
      if (response.status === 422) {
        const data = await response.json()
        const error = new Error("HTTP 422")
        error.resolutionError = data.error
        throw error
      }
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      const data = await response.json()
      if (request.signal.aborted) throw new Error("Request aborted")
      return data
    } finally {
      clearTimeout(timeout)
    }
  }

  // 修正欄へ入力するたびに番号を進め、前の入力に対する応答を捨てる。
  restartTermEdit(termId) {
    this.termRequests.get(termId)?.abort()
    this.termRequests.delete(termId)
    const edit = this.termEdits.get(termId) || { sequence: 0, timer: null }
    clearTimeout(edit.timer)
    edit.sequence += 1
    this.termEdits.set(termId, edit)
    return edit
  }

  updateTerm(termId, attributes) {
    this.unresolvedTerms = this.unresolvedTerms.map((term) => (
      term.id === termId ? { ...term, ...attributes } : term
    ))
    this.renderUnresolvedTerms()
  }

  discardTerm(term) {
    this.changeSelection({
      options: this.selectedOptions,
      unresolved: this.unresolvedTerms.filter((candidate) => candidate.id !== term.id)
    })
  }

  selectOption(optionElement) {
    if (!optionElement) return

    const term = this.unresolvedTermFor(optionElement)
    this.retryAction = null
    this.changeSelection({
      options: addOriginalSongOption(this.selectedOptions, {
        value: optionElement.dataset.value,
        label: optionElement.dataset.label,
        title: optionElement.dataset.title,
        source: optionElement.dataset.source
      }),
      unresolved: this.unresolvedTerms.filter((candidate) => candidate.id !== term?.id)
    })

    if (term) {
      this.activeIndex = -1
      this.updateActiveOption()
      this.focusInputQuietly()
      return
    }

    // 開いたままだと下の行に重なり、次の曲の欄を押せない。続けて選ぶときは、入力か↓で開く。
    this.inputTarget.value = ""
    this.closeSearch()
    this.focusInputQuietly()
  }

  changeSelection(selection) {
    const before = this.selection
    this.applySelection(selection)
    this.history.record(this.element, before.options, selection.options, {
      unresolvedBefore: before.unresolved,
      unresolvedAfter: selection.unresolved
    })
  }

  applySelection({ options, unresolved }) {
    this.selectedOptions = options
    this.unresolvedTerms = unresolved
    this.renderSelectedOptions()
    this.syncHiddenValue()
    this.renderUnresolvedTerms()
  }

  renderSelectedOptions() {
    this.selectedTarget.replaceChildren(...this.selectedOptions.map((option) => this.buildSelectedOption(option)))
  }

  buildSelectedOption(option) {
    const chip = document.createElement("span")
    chip.className = "admin-original-song-chip"
    chip.title = option.label

    const label = document.createElement("span")
    label.textContent = option.title

    const button = document.createElement("button")
    button.type = "button"
    button.className = "admin-original-song-chip-remove"
    button.dataset.value = option.value
    button.dataset.action = "admin-original-song-picker#remove"
    button.setAttribute("aria-label", `${option.label}を削除`)
    button.textContent = "×"

    chip.append(label, button)
    return chip
  }

  renderOptions(options, { activateFirst }) {
    this.retryAction = null
    const availableOptions = options.filter((option) => (
      !this.selectedOptions.some((selectedOption) => selectedOption.value === option.value)
    ))

    if (availableOptions.length === 0) {
      const empty = document.createElement("div")
      empty.className = "admin-original-song-option-empty"
      empty.textContent = "候補がありません"
      this.listboxTarget.replaceChildren(empty)
      this.activeIndex = -1
      this.updateActiveOption()
      return
    }

    this.listboxTarget.replaceChildren(...availableOptions.map((option) => this.buildOption(option)))
    this.activeIndex = activateFirst ? 0 : -1
    this.updateActiveOption()
  }

  renderError(retryAction) {
    this.retryAction = retryAction

    const container = document.createElement("div")
    container.className = "admin-original-song-option-empty admin-original-song-option-error"

    const message = document.createElement("span")
    message.setAttribute("role", "status")
    message.textContent = this.errorTextValue || "候補の読み込みに失敗しました。"

    const button = this.buildButton(
      "admin-original-song-missing-button",
      "mousedown->admin-original-song-picker#keepFocus click->admin-original-song-picker#retry"
    )
    button.textContent = this.retryTextValue || "再試行"

    container.append(message, button)
    this.listboxTarget.replaceChildren(container)
    this.activeIndex = -1
    this.updateActiveOption()
  }

  // Turbo のキャッシュから戻った画面には、前に作った要素が残っている。
  findOrBuildUnresolvedElement() {
    const existingElement = this.element.querySelector(".admin-original-song-unresolved")
    if (existingElement) return existingElement

    const container = document.createElement("div")
    container.className = "admin-original-song-unresolved"
    container.setAttribute("role", "group")
    container.setAttribute("aria-label", "未確定の原曲")
    this.listboxTarget.parentElement.after(container)
    return container
  }

  // 修正欄への入力や変換の途中で描き直すことがあるので、残る語の要素は作り直さない。
  renderUnresolvedTerms() {
    const previousActive = this.unresolvedElement.querySelector(".admin-original-song-option.is-active")
    const terms = this.unresolvedTerms.filter((term) => (
      term.state !== "pending" || this.displayedPendingTermIds.has(term.id)
    ))
    const items = new Map(Array.from(this.unresolvedElement.children, (item) => [item.dataset.unresolvedId, item]))
    const removedItems = Array.from(items.values()).filter((item) => (
      !terms.some((term) => term.id === item.dataset.unresolvedId)
    ))
    const losesFocus = removedItems.some((item) => item.contains(document.activeElement))

    removedItems.forEach((item) => item.remove())
    terms.forEach((term, index) => {
      const item = items.get(term.id) || this.buildUnresolvedItem(term)
      this.updateUnresolvedItem(item, term)
      if (this.unresolvedElement.children[index] !== item) {
        this.unresolvedElement.insertBefore(item, this.unresolvedElement.children[index] || null)
      }
    })
    this.unresolvedElement.hidden = terms.length === 0
    if (previousActive) {
      this.activeIndex = this.visibleOptions().indexOf(previousActive)
      this.updateActiveOption()
    }
    if (losesFocus) this.focusInputQuietly()
  }

  buildUnresolvedItem(term) {
    const item = document.createElement("div")
    item.className = "admin-original-song-unresolved-item"
    item.dataset.unresolvedId = term.id

    const heading = document.createElement("div")
    heading.className = "admin-original-song-unresolved-heading"

    const query = document.createElement("span")
    query.className = "admin-original-song-unresolved-query"

    const label = document.createElement("span")
    label.className = "admin-original-song-unresolved-label"
    label.setAttribute("role", "status")

    const retryButton = this.buildButton(
      "admin-original-song-unresolved-retry",
      "click->admin-original-song-picker#retryTerm"
    )
    retryButton.textContent = this.retryTextValue

    const removeButton = this.buildButton(
      "admin-original-song-unresolved-remove",
      "click->admin-original-song-picker#removeTerm"
    )
    removeButton.textContent = "×"

    const options = document.createElement("div")
    options.className = "admin-original-song-unresolved-options"
    options.id = `${this.listboxTarget.id}-${term.id}`
    options.setAttribute("role", "listbox")

    heading.append(query, label, retryButton, removeButton)
    item.append(heading, options)
    return item
  }

  updateUnresolvedItem(item, term) {
    const text = originalSongTermText(term)
    item.dataset.state = term.state

    const query = item.querySelector(".admin-original-song-unresolved-query")
    query.textContent = `「${text}」`
    query.hidden = term.editable

    item.querySelector(".admin-original-song-unresolved-label").textContent = this.unresolvedLabel(term)
    item.querySelector(".admin-original-song-unresolved-retry").hidden = term.state !== "failed"
    item.querySelector(".admin-original-song-unresolved-remove").setAttribute("aria-label", `「${text}」を未確定から外す`)

    if (term.editable && !this.missingQueryInputFor(item)) {
      item.querySelector(".admin-original-song-unresolved-heading").after(this.buildMissingQueryControls(term))
    }

    const options = item.querySelector(".admin-original-song-unresolved-options")
    const values = term.options.map((option) => option.value).join(",")
    options.hidden = term.options.length === 0
    options.setAttribute("aria-label", `「${text}」の候補`)
    if (options.dataset.values !== values) {
      options.dataset.values = values
      options.replaceChildren(...term.options.map((option) => this.buildUnresolvedOption(option)))
    }
  }

  unresolvedLabel(term) {
    switch (term.state) {
      case "pending": return "候補を確認中です"
      case "failed": return term.error || this.errorTextValue
      case "ambiguous": return "候補が複数あります。選んでください"
      default: return "候補が見つかりません"
    }
  }

  buildMissingQueryControls(term) {
    const controls = document.createElement("div")
    controls.className = "admin-original-song-missing-controls"

    const input = document.createElement("input")
    input.type = "search"
    input.className = "admin-original-song-missing-input"
    input.value = term.query
    input.setAttribute("aria-label", "候補が見つからなかった原曲名を修正")
    input.dataset.action = [
      "input->admin-original-song-picker#filterMissingQuery",
      "compositionend->admin-original-song-picker#filterMissingQuery",
      "keydown->admin-original-song-picker#keydownMissingQuery",
      "blur->admin-original-song-picker#blurMissingQuery"
    ].join(" ")

    const button = this.buildButton(
      "admin-original-song-missing-button",
      "click->admin-original-song-picker#retryMissingQuery"
    )
    button.textContent = "候補検索"

    controls.append(input, button)
    return controls
  }

  buildButton(className, action) {
    const button = document.createElement("button")
    button.type = "button"
    button.className = className
    button.dataset.action = action
    return button
  }

  buildOption(option) {
    const button = this.buildButton("admin-original-song-option", "mousedown->admin-original-song-picker#choose")
    this.optionSequence += 1
    button.id = `${this.listboxTarget.id}-option-${this.optionSequence}`
    button.setAttribute("role", "option")
    button.setAttribute("aria-selected", "false")
    button.setAttribute("data-admin-original-song-picker-target", "option")
    button.dataset.value = option.value
    button.dataset.label = option.label
    button.dataset.title = option.title
    button.dataset.source = option.source || ""
    button.title = option.label

    const title = document.createElement("span")
    title.textContent = option.title
    const source = document.createElement("small")
    source.textContent = [option.source, option.value].filter(Boolean).join(" ")
    button.append(title, source)
    return button
  }

  // 未確定の語の選択肢は画面に残り続けるので、Tab で移って Enter や Space でも選べるようにする。
  buildUnresolvedOption(option) {
    const button = this.buildOption(option)
    button.dataset.action += " click->admin-original-song-picker#choose"
    return button
  }

  moveActiveOption(step) {
    if (this.listboxTarget.hidden && this.unresolvedOptions().length === 0) {
      this.open()
      this.loadOptions(this.inputTarget.value, { activateFirst: true })
      return
    }
    // 打ち直す前の候補が見えている間は動かさない。
    if (!this.listboxTarget.hidden && this.inputTarget.value !== this.loadedQuery) return

    this.activeIndex = step > 0
      ? Math.min(this.activeIndex + 1, this.visibleOptions().length - 1)
      : Math.max(this.activeIndex - 1, 0)
    this.updateActiveOption()
  }

  activateFirstUnresolvedOption() {
    if (!this.listboxTarget.hidden || document.activeElement !== this.inputTarget) return

    this.activeIndex = this.unresolvedOptions().length > 0 ? 0 : -1
    this.updateActiveOption()
  }

  updateActiveOption() {
    this.inputTarget.removeAttribute("aria-activedescendant")
    this.inputTarget.setAttribute("aria-controls", this.listboxTarget.id)
    this.inputTarget.setAttribute("aria-expanded", String(!this.listboxTarget.hidden))
    this.element.querySelectorAll(".admin-original-song-option.is-active").forEach((option) => {
      option.classList.remove("is-active")
      option.setAttribute("aria-selected", "false")
    })

    const activeOption = this.visibleOptions()[this.activeIndex]
    if (!activeOption) return

    activeOption.classList.add("is-active")
    activeOption.setAttribute("aria-selected", "true")
    this.inputTarget.setAttribute("aria-controls", activeOption.closest('[role="listbox"]').id)
    this.inputTarget.setAttribute("aria-expanded", "true")
    this.inputTarget.setAttribute("aria-activedescendant", activeOption.id)
    activeOption.scrollIntoView({ block: "nearest" })
  }

  visibleOptions() {
    if (this.listboxTarget.hidden) return this.unresolvedOptions()

    return Array.from(this.listboxTarget.querySelectorAll(".admin-original-song-option"))
  }

  unresolvedOptions() {
    return Array.from(this.unresolvedElement.querySelectorAll(".admin-original-song-option"))
  }

  resolvePastedRows(rows) {
    const pickerElements = this.pickerElementsForDistribution()
    const startIndex = pickerElements.indexOf(this.element)
    if (startIndex < 0) return

    const targets = rows.map((rowText, offset) => {
      if (!rowText) return null
      const pickerElement = pickerElements[startIndex + offset]
      if (!pickerElement) return null

      const controller = this.history.controllerFor(pickerElement)
      if (!controller) return null

      return {
        element: pickerElement,
        controller,
        text: rowText
      }
    }).filter(Boolean)
    const overflow = rows.filter(Boolean).length - targets.length
    if (overflow > 0) {
      showAdminToast(this.overflowTextValue.replace("%{count}", overflow), { variant: "warning" })
    }
    if (targets.length === 0) return

    const historyEntry = this.history.begin(
      targets.map(({ controller }) => controller.historyChange()),
      { pending: targets.length }
    )

    targets.forEach(({ element, text: rowText }) => {
      element.dispatchEvent(new CustomEvent("admin-original-song-picker:resolve-row", {
        detail: { text: rowText, historyEntry }
      }))
    })
  }

  historyChange() {
    return { element: this.element, before: this.selectedOptions, unresolvedBefore: this.unresolvedTerms }
  }

  pickerElementsForDistribution() {
    const albumDetails = this.element.closest("details.admin-original-song-album-details")
    const scope = albumDetails || this.element.closest("table") || this.element.closest("form") || document

    return Array.from(scope.querySelectorAll('[data-controller~="admin-original-song-picker"]'))
  }

  pastedRows(text) {
    return text
      .replace(/\r\n/g, "\n")
      .replace(/\r/g, "\n")
      // 表計算ソフトが付ける最後の改行は行区切り。途中の空行と末尾の空セルは配布位置を消費する。
      .replace(/\n$/, "")
      .split("\n")
      .map((row) => this.pastedRowValue(row))
  }

  pastedRowValue(row) {
    return this.normalizePastedCell(row.split("\t").at(-1))
  }

  normalizePastedCell(value) {
    const trimmedValue = value.trim()
    if (/^["'`]{3,}$/.test(trimmedValue)) return ""

    return trimmedValue.replace(/^原曲\s*[:：]\s*/, "").trim()
  }

  // Safari は変換を確定する Enter で isComposing が false になり、keyCode だけが 229 になる。
  isComposing(event) {
    return event.isComposing || event.keyCode === 229
  }

  isUndoShortcut(event) {
    return isOriginalSongUndoShortcut(event)
  }

  isRedoShortcut(event) {
    return isOriginalSongRedoShortcut(event)
  }

  restoreSelectedOptions(options, unresolved = []) {
    this.applySelection({ options: cloneOriginalSongOptions(options), unresolved })
    this.renderOptions(this.currentOptions || [], { activateFirst: false })
  }

  unresolvedTermFor(element) {
    const termId = element.closest("[data-unresolved-id]")?.dataset.unresolvedId
    return this.unresolvedTerms.find((term) => term.id === termId)
  }

  missingQueryInputFor(element) {
    return element.closest("[data-unresolved-id]")?.querySelector(".admin-original-song-missing-input")
  }

  // 「A / B」と直して A だけ決まったときは、欄に残る語も B だけにする。
  syncMissingQueryInput(termId) {
    const term = this.unresolvedTerms.find((candidate) => candidate.id === termId)
    const item = this.unresolvedElement.querySelector(`[data-unresolved-id="${termId}"]`)
    if (term && item) this.missingQueryInputFor(item).value = term.query
  }

  syncHiddenValue() {
    this.hiddenTarget.value = this.selectedOptions.map((option) => option.value).join(",")
  }
}
