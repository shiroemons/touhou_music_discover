import { sameOriginalSongTerms, settleOriginalSongTerm } from "./admin_original_song_unresolved.mjs"

const MAX_HISTORY_ENTRIES = 50
const HISTORY_PROPERTY = Symbol("adminOriginalSongAssignmentHistory")

export function isOriginalSongUndoShortcut(event) {
  return (event.ctrlKey || event.metaKey) && !event.shiftKey && event.key.toLowerCase() === "z"
}

export function isOriginalSongRedoShortcut(event) {
  return (event.ctrlKey || event.metaKey) && event.shiftKey && event.key.toLowerCase() === "z"
}

export function cloneOriginalSongOptions(options) {
  return (options || []).map((option) => ({ ...option }))
}

function sameOriginalSongOptions(left, right) {
  if (left.length !== right.length) return false

  return left.every((option, index) => (
    option.value === right[index]?.value && option.label === right[index]?.label
  ))
}

export class AdminOriginalSongAssignmentHistory {
  constructor() {
    this.controllers = new Map()
    this.undoStack = []
    this.redoStack = []
  }

  // 履歴は件数の上限で古い分が消えるため、undo できる変更の有無では未保存かどうかを判断できない。
  get dirty() {
    return this.registeredControllers.some((controller) => controller.changed)
  }

  get pending() {
    return this.unresolvedTerms.some((term) => term.state === "pending")
  }

  get unresolvedTerms() {
    return this.registeredControllers.flatMap((controller) => controller.unresolvedTerms || [])
  }

  get registeredControllers() {
    return Array.from(this.controllers.values())
  }

  register(element, controller) {
    this.controllers.set(element, controller)
  }

  unregister(element) {
    this.controllers.delete(element)
  }

  controllerFor(element) {
    return this.controllers.get(element)
  }

  begin(changes, { pending = 0 } = {}) {
    const entry = {
      changes: changes.map(({ element, before, unresolvedBefore = [] }) => ({
        element,
        before: cloneOriginalSongOptions(before),
        after: cloneOriginalSongOptions(before),
        unresolvedBefore,
        unresolvedAfter: unresolvedBefore
      })),
      pending,
      state: "applied"
    }

    this.undoStack.push(entry)
    this.redoStack = []
    this.trimUndoStack()

    return entry
  }

  record(element, before, after, { unresolvedBefore = [], unresolvedAfter = [] } = {}) {
    const entry = this.begin([{ element, before, unresolvedBefore }], { pending: 1 })
    this.update(entry, element, after, unresolvedAfter)
    this.complete(entry)
    return entry
  }

  update(entry, element, after, unresolvedAfter = []) {
    if (!entry || entry.state !== "applied") return

    const change = entry.changes.find((candidate) => candidate.element === element)
    if (!change) return

    change.after = cloneOriginalSongOptions(after)
    change.unresolvedAfter = unresolvedAfter
  }

  // 照合を待つ間に、別の変更や undo が挟まることがある。その語を含むすべての時点へ結果を反映しないと、
  // undo や redo のあとに、応答がもう来ない「確認中」の語が残って保存できなくなる。
  settle(element, termId, outcome) {
    const entries = [...this.undoStack, ...this.redoStack]
    entries.flatMap((entry) => entry.changes).filter((change) => change.element === element).forEach((change) => {
      const before = settleOriginalSongTerm({ options: change.before, unresolved: change.unresolvedBefore }, termId, outcome)
      const after = settleOriginalSongTerm({ options: change.after, unresolved: change.unresolvedAfter }, termId, outcome)
      change.before = before.options
      change.unresolvedBefore = before.unresolved
      change.after = after.options
      change.unresolvedAfter = after.unresolved
    })
  }

  complete(entry) {
    if (!entry) return

    entry.pending = Math.max(0, entry.pending - 1)
    if (entry.pending === 0 && !this.hasChanges(entry)) this.discard(entry)
  }

  undo() {
    const entry = this.undoStack.pop()
    if (!entry) return false

    entry.state = "undone"
    entry.changes.forEach((change) => {
      this.controllerFor(change.element)?.restoreSelectedOptions(change.before, change.unresolvedBefore)
    })
    this.redoStack.push(entry)
    return true
  }

  redo() {
    const entry = this.redoStack.pop()
    if (!entry) return false

    entry.state = "applied"
    entry.changes.forEach((change) => {
      this.controllerFor(change.element)?.restoreSelectedOptions(change.after, change.unresolvedAfter)
    })
    this.undoStack.push(entry)
    this.trimUndoStack()
    return true
  }

  discard(entry) {
    this.undoStack = this.undoStack.filter((candidate) => candidate !== entry)
    this.redoStack = this.redoStack.filter((candidate) => candidate !== entry)
  }

  hasChanges(entry) {
    return entry.changes.some((change) => (
      !sameOriginalSongOptions(change.before, change.after) ||
      !sameOriginalSongTerms(change.unresolvedBefore, change.unresolvedAfter)
    ))
  }

  trimUndoStack() {
    if (this.undoStack.length > MAX_HISTORY_ENTRIES) {
      this.undoStack.splice(0, this.undoStack.length - MAX_HISTORY_ENTRIES)
    }
  }
}

export function originalSongAssignmentHistoryFor(element) {
  const owner = element.closest('form') || element
  if (!owner[HISTORY_PROPERTY]) owner[HISTORY_PROPERTY] = new AdminOriginalSongAssignmentHistory()

  return owner[HISTORY_PROPERTY]
}
