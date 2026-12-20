import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["hidden", "input", "listbox", "option", "selected"]
  static values = {
    url: String,
    submitOnSelect: Boolean,
    multiple: Boolean,
    inputName: String,
    removeLabel: String,
    errorText: { type: String, default: "候補の読み込みに失敗しました。" },
    retryText: { type: String, default: "再試行" },
    emptyText: { type: String, default: "候補がありません" }
  }

  connect() {
    this.activeIndex = -1
    this.selectedValues = this.hiddenTargets
      .map((input) => input.value)
      .filter((value) => value !== "")
      .filter((value, index, values) => values.indexOf(value) === index)
    this.selectedValue = this.selectedValues[0] || ""
    this.selectedLabel = this.inputTarget.value
    this.query = null
    this.loadedQuery = null
    this.requestSequence = (this.requestSequence || 0) + 1
    this.retryAction = null
    this.syncSelectedState()
    this.renderSelectedOptions()
    this.close()
  }

  disconnect() {
    this.cancelSearch()
    clearTimeout(this.blurTimer)
  }

  filter() {
    this.open()
    this.forgetCandidates(this.inputTarget.value)
    clearTimeout(this.blurTimer)
    this.searchTimer = setTimeout(() => {
      const query = this.inputTarget.value
      // 空の欄で先頭を選んだ状態にすると、消してから押した Enter で無関係なものを選ぶ。
      this.loadOptions(query, { activateFirst: query.trim() !== "" })
    }, 150)
  }

  focus() {
    clearTimeout(this.blurTimer)
    this.open()
    this.forgetCandidates("")
    this.loadOptions("", { activateFirst: false })

    if (this.inputMatchesSelectedOption()) {
      this.inputTarget.select()
    }
  }

  // 次の候補が届くまでは、打ち直す前の候補が見えている。そのまま Enter を受けると、違うものを選ぶ。
  forgetCandidates(query) {
    this.cancelSearch()
    this.query = query
    // 変換の確定だけでは文字が変わらず、見えている候補は正しい。
    if (query === this.loadedQuery) return

    this.activeIndex = -1
    this.updateActiveOption()
  }

  cancelSearch() {
    clearTimeout(this.searchTimer)
    this.requestSequence += 1
    this.searchRequest?.abort()
    this.searchRequest = null
    this.activationPending = false
    this.listboxTarget.removeAttribute("aria-busy")
  }

  open() {
    this.listboxTarget.hidden = false
    this.inputTarget.setAttribute("aria-expanded", "true")
    this.element.classList.add("is-open")
  }

  close() {
    this.cancelSearch()
    this.activeIndex = -1
    this.updateActiveOption()
    this.listboxTarget.hidden = true
    this.inputTarget.setAttribute("aria-expanded", "false")
    this.element.classList.remove("is-open")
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

  remove(event) {
    event.preventDefault()
    if (!this.multipleValue) return

    const value = event.currentTarget.dataset.value
    this.selectedValues = this.selectedValues.filter((selectedValue) => selectedValue !== value)
    this.syncHiddenInputs()
    this.renderSelectedOptions()
    this.syncSelectedState()
    this.inputTarget.focus()
    this.open()
    this.loadOptions(this.inputTarget.value, { activateFirst: false })
  }

  keydown(event) {
    // Safari は変換を確定する Enter で isComposing が false になり、keyCode だけが 229 になる。
    if (event.isComposing || event.keyCode === 229) return

    if (event.key === "ArrowDown") {
      event.preventDefault()
      this.moveActiveOption(1)
    } else if (event.key === "ArrowUp") {
      event.preventDefault()
      this.moveActiveOption(-1)
    } else if (event.key === "Enter") {
      // 選び終える前に既定の動作へ流すと、前の値のままフォームが送られる。
      if (this.activeIndex >= 0 || this.activationPending || this.inputUnsettled()) event.preventDefault()
      if (this.activeIndex >= 0) this.selectOption(this.visibleOptions()[this.activeIndex])
    } else if (event.key === "Escape") {
      // 検索欄の既定の動作は文字を消すことで、その input で候補が開き直る。
      event.preventDefault()
      this.settleInput()
      this.close()
      this.selectText()
    }
  }

  moveActiveOption(step) {
    if (this.listboxTarget.hidden) {
      this.open()
      this.loadOptions(this.inputUnsettled() ? this.inputTarget.value : "", { activateFirst: true })
      return
    }
    if (this.query !== this.loadedQuery) return

    this.activeIndex = Math.min(Math.max(this.activeIndex + step, 0), this.visibleOptions().length - 1)
    this.updateActiveOption()
  }

  inputUnsettled() {
    return this.inputTarget.value !== this.settledText()
  }

  settleInput() {
    this.inputTarget.value = this.settledText()
  }

  settledText() {
    return this.multipleValue ? "" : this.selectedLabel
  }

  // 続けて打った文字が、選択中の名前の後ろにつながらないようにする。
  selectText() {
    if (document.activeElement === this.inputTarget) this.inputTarget.select()
  }

  blur() {
    clearTimeout(this.blurTimer)
    this.blurTimer = setTimeout(() => {
      this.settleInput()
      this.close()
      this.blurTimer = null
    }, 120)
  }

  selectOption(option) {
    if (!option) return

    if (this.multipleValue) {
      this.toggleOption(option)
      return
    }

    this.hiddenTarget.value = option.dataset.value
    this.inputTarget.value = option.dataset.label
    this.selectedValue = option.dataset.value
    this.selectedValues = this.selectedValue === "" ? [] : [this.selectedValue]
    this.selectedLabel = option.dataset.label
    this.syncSelectedState()
    this.close()
    this.selectText()

    if (this.submitOnSelectValue) this.hiddenTarget.form?.requestSubmit()
  }

  toggleOption(option) {
    const value = option.dataset.value

    if (value === "") {
      this.selectedValues = []
    } else if (this.selectedValues.includes(value)) {
      this.selectedValues = this.selectedValues.filter((selectedValue) => selectedValue !== value)
    } else {
      this.selectedValues = [...this.selectedValues, value]
    }

    this.syncHiddenInputs()
    this.renderSelectedOptions()
    this.syncSelectedState()
    this.inputTarget.value = ""
    this.activeIndex = this.visibleOptions().indexOf(option)
    this.updateActiveOption()
  }

  inputMatchesSelectedOption() {
    if (this.multipleValue) return false

    return this.selectedValue !== "" && this.inputTarget.value === this.selectedLabel
  }

  visibleOptions() {
    return this.optionTargets.filter((option) => (
      !option.hidden && !option.closest("[data-admin-association-select-option-group]")?.hidden
    ))
  }

  async loadOptions(query, { activateFirst, force = false }) {
    this.cancelSearch()
    this.query = query
    if (!this.hasUrlValue) {
      this.filterStaticOptions(query, { activateFirst })
      return
    }

    if (!force && this.loadedQuery === query) {
      this.activeIndex = activateFirst && this.visibleOptions().length > 0 ? 0 : -1
      this.updateActiveOption()
      return
    }

    const requestId = this.requestSequence
    const request = new AbortController()
    this.searchRequest = request
    const timeout = setTimeout(() => request.abort(), 10000)
    this.retryAction = null
    this.activationPending = activateFirst
    this.listboxTarget.setAttribute("aria-busy", "true")

    try {
      const url = new URL(this.urlValue, window.location.origin)
      url.searchParams.set("q", query)
      if (this.multipleValue) {
        this.selectedValues.forEach((value) => url.searchParams.append("selected[]", value))
      } else if (this.selectedValue !== "") {
        url.searchParams.set("selected", this.selectedValue)
      }

      const response = await fetch(url.toString(), {
        signal: request.signal,
        headers: {
          Accept: "application/json"
        }
      })

      if (!response.ok) throw new Error(`HTTP ${response.status}`)

      const data = await response.json()
      if (requestId !== this.requestSequence) return
      if (request.signal.aborted) throw new Error("Request aborted")

      this.loadedQuery = query
      this.retryAction = null
      this.renderOptions(data.options || [], { activateFirst })
    } catch (_error) {
      if (requestId === this.requestSequence) {
        this.loadedQuery = null
        this.renderError(() => this.loadOptions(query, { activateFirst, force: true }))
      }
    } finally {
      clearTimeout(timeout)
      if (requestId === this.requestSequence) {
        this.searchRequest = null
        this.activationPending = false
        this.listboxTarget.removeAttribute("aria-busy")
      }
    }
  }

  filterStaticOptions(query, { activateFirst }) {
    const normalizedQuery = query.trim().toLowerCase()

    this.loadedQuery = query
    this.optionTargets.forEach((option) => {
      const searchText = (option.dataset.searchText || option.dataset.label || option.textContent).toLowerCase()
      option.hidden = normalizedQuery !== "" && !searchText.includes(normalizedQuery)
    })

    this.updateOptionGroups()
    this.updateEmptyMessage()
    this.activeIndex = activateFirst && this.visibleOptions().length > 0 ? 0 : -1
    this.updateActiveOption()
  }

  renderOptions(options, { activateFirst }) {
    this.retryAction = null
    this.listboxTarget.replaceChildren(...options.map((option) => this.buildOption(option)))
    this.ensureOptionIds()
    this.updateEmptyMessage()
    this.syncSelectedState()
    this.activeIndex = activateFirst && this.visibleOptions().length > 0 ? 0 : -1
    this.updateActiveOption()
  }

  updateEmptyMessage() {
    const message = this.listboxTarget.querySelector(".admin-association-option-empty")
    if (this.visibleOptions().length > 0) {
      message?.remove()
    } else if (!message) {
      const empty = document.createElement("div")
      empty.className = "admin-association-option-empty"
      empty.setAttribute("role", "status")
      empty.textContent = this.emptyTextValue
      this.listboxTarget.append(empty)
    }
  }

  renderError(retryAction) {
    this.retryAction = retryAction

    const container = document.createElement("div")
    container.className = "admin-association-option-error"

    const message = document.createElement("span")
    message.setAttribute("role", "status")
    message.textContent = this.errorTextValue || "候補の読み込みに失敗しました。"

    const button = document.createElement("button")
    button.type = "button"
    button.className = "adm-btn adm-btn--sm admin-association-retry"
    button.dataset.action = "mousedown->admin-association-select#keepFocus click->admin-association-select#retry"
    button.textContent = this.retryTextValue || "再試行"

    container.append(message, button)
    this.listboxTarget.replaceChildren(container)
    this.activeIndex = -1
    this.inputTarget.removeAttribute("aria-activedescendant")
  }

  buildOption(option) {
    const button = document.createElement("button")
    button.type = "button"
    button.className = "admin-association-option"
    button.setAttribute("role", "option")
    button.setAttribute("aria-selected", "false")
    button.setAttribute("data-admin-association-select-target", "option")
    button.setAttribute("data-action", "mousedown->admin-association-select#choose")
    button.dataset.value = option.value
    button.dataset.label = option.label
    button.textContent = option.label
    return button
  }

  updateActiveOption() {
    const visibleOptions = this.visibleOptions()

    this.optionTargets.forEach((option) => option.classList.remove("is-active"))
    this.syncSelectedState()

    const activeOption = visibleOptions[this.activeIndex]
    if (!activeOption) {
      this.inputTarget.removeAttribute("aria-activedescendant")
      return
    }

    this.ensureOptionIds()
    activeOption.classList.add("is-active")
    this.inputTarget.setAttribute("aria-activedescendant", activeOption.id)
    activeOption.scrollIntoView({ block: "nearest" })
  }

  syncSelectedState() {
    this.optionTargets.forEach((option) => {
      const selected = this.optionSelected(option)
      option.classList.toggle("is-selected", selected)
      option.setAttribute("aria-selected", selected.toString())
    })
  }

  optionSelected(option) {
    if (this.multipleValue) {
      return option.dataset.value === ""
        ? this.selectedValues.length === 0
        : this.selectedValues.includes(option.dataset.value)
    }

    return option.dataset.value === this.selectedValue
  }

  updateOptionGroups() {
    this.listboxTarget.querySelectorAll("[data-admin-association-select-option-group]").forEach((group) => {
      group.hidden = !Array.from(group.querySelectorAll('[role="option"]')).some((option) => !option.hidden)
    })
  }

  ensureOptionIds() {
    this.optionTargets.forEach((option, index) => {
      if (!option.id) option.id = `${this.inputTarget.id}-option-${index}`
    })
  }

  syncHiddenInputs() {
    if (!this.multipleValue) return

    const hiddenInputs = this.hiddenTargets.slice()
    const inputName = this.inputNameValue || hiddenInputs[0]?.name
    hiddenInputs.forEach((input) => input.remove())
    if (!inputName) return

    this.selectedValues.forEach((value) => {
      const input = document.createElement("input")
      input.type = "hidden"
      input.name = inputName
      input.value = value
      input.dataset.adminAssociationSelectTarget = "hidden"
      this.element.prepend(input)
    })
  }

  renderSelectedOptions() {
    if (!this.hasSelectedTarget) return

    const selectedOptions = this.selectedValues.map((value) => (
      this.optionTargets.find((option) => option.dataset.value === value)
    )).filter(Boolean)

    this.selectedTarget.replaceChildren(...selectedOptions.map((option) => {
      const button = document.createElement("button")
      button.type = "button"
      button.className = "admin-association-selection-chip"
      button.dataset.value = option.dataset.value
      button.dataset.action = "mousedown->admin-association-select#remove"
      button.setAttribute("aria-label", this.removeLabel(option.dataset.label))

      const label = document.createElement("span")
      label.textContent = option.dataset.label
      const close = document.createElement("span")
      close.textContent = "×"
      close.setAttribute("aria-hidden", "true")
      button.append(label, close)
      return button
    }))
  }

  removeLabel(label) {
    return (this.removeLabelValue || "%{label}").replace("%{label}", label)
  }
}
