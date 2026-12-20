import assert from "node:assert/strict"
import test from "node:test"

import { AdminOriginalSongAssignmentHistory } from "../../app/javascript/controllers/admin_original_song_assignment_history.mjs"
import AdminOriginalSongPickerController from "../../app/javascript/controllers/admin_original_song_picker_controller.js"
import {
  buildPendingOriginalSongTerm,
  describeOriginalSongTerms,
  originalSongTermOutcome,
  settleOriginalSongTerm
} from "../../app/javascript/controllers/admin_original_song_unresolved.mjs"

const SONG_A = { value: "song-a", label: "Song A" }
const SONG_B = { value: "song-b", label: "Song B" }
const SONG_C = { value: "song-c", label: "Song C" }

function buildHistoryController() {
  return {
    options: [],
    unresolvedTerms: [],
    restoreSelectedOptions(options, unresolved) {
      this.options = options
      this.unresolvedTerms = unresolved
    }
  }
}

function buildPicker(history = new AdminOriginalSongAssignmentHistory()) {
  const picker = Object.create(AdminOriginalSongPickerController.prototype)
  Object.defineProperty(picker, "element", { value: {} })
  picker.resolveUrlValue = "/admin/original-song-resolve"
  picker.hasUrlValue = true
  picker.urlValue = "/admin/original-song-options"
  picker.selectedOptions = []
  picker.initialCodes = []
  picker.unresolvedTerms = []
  picker.displayedPendingTermIds = new Set()
  picker.termEdits = new Map()
  picker.termRequests = new Map()
  picker.connection = Symbol()
  picker.requestSequence = 0
  picker.loadedQuery = null
  picker.inputTarget = { value: "" }
  picker.listboxTarget = { setAttribute() {}, removeAttribute() {}, replaceChildren() {} }
  picker.history = history
  for (const name of [
    "renderSelectedOptions", "syncHiddenValue", "renderUnresolvedTerms", "syncMissingQueryInput",
    "renderOptions", "renderError", "activateFirstUnresolvedOption"
  ]) picker[name] = () => {}
  picker.close = () => picker.cancelSearch()
  history.register(picker.element, picker)
  return picker
}

async function withRequests(callback) {
  const previousFetch = globalThis.fetch
  const previousWindow = globalThis.window
  const previousDocument = globalThis.document
  const requests = []
  globalThis.window = { location: { origin: "http://example.test" } }
  globalThis.document = { querySelector: () => ({ content: "csrf-token" }) }
  globalThis.fetch = (url, options) => new Promise((resolve) => {
    const { searchParams } = new URL(url)
    requests.push({
      text: options.method === "POST" ? JSON.parse(options.body).text : searchParams.get("q"),
      options,
      respond: (data) => resolve({ ok: true, json: async () => data }),
      fail: () => resolve({ ok: false, status: 503 })
    })
  })

  try {
    await callback(requests)
  } finally {
    globalThis.fetch = previousFetch
    globalThis.window = previousWindow
    globalThis.document = previousDocument
  }
}

const resolutions = (...entries) => ({ resolutions: entries.map(([query, ...options]) => ({ query, options })) })
const codes = (options) => options.map((option) => option.value)
const queries = (terms) => terms.map((term) => term.query)

test("keeps ambiguous and missing words from one paste as separate terms", () => {
  const term = buildPendingOriginalSongTerm("A / 人気 / ほし")
  const outcome = originalSongTermOutcome(term, resolutions(["A", SONG_A], ["人気", SONG_B, SONG_C], ["ほし"]).resolutions)
  const selection = settleOriginalSongTerm({ options: [SONG_A], unresolved: [term] }, term.id, outcome)

  assert.deepEqual(codes(selection.options), ["song-a"])
  assert.deepEqual(selection.unresolved.map(({ query, state }) => [query, state]), [["人気", "ambiguous"], ["ほし", "missing"]])
  assert.equal(selection.unresolved[0].id, term.id)
  assert.notEqual(selection.unresolved[1].id, term.id)
})

test("describes many unresolved words without listing all of them", () => {
  const terms = ["ほし", "つき", "ゆき\nはな", "かぜ", "とり"].map((query) => ({ query }))

  assert.equal(describeOriginalSongTerms(terms.slice(0, 1)), "『ほし』")
  assert.equal(describeOriginalSongTerms(terms), "『ほし』『つき』『ゆき / はな』ほか2件")
})

test("keeps a paste that only leaves unresolved words in the history", () => {
  const history = new AdminOriginalSongAssignmentHistory()
  const element = {}
  const controller = buildHistoryController()
  const term = { id: "term-1", query: "ほし", state: "missing", options: [] }
  history.register(element, controller)

  history.record(element, [], [], { unresolvedAfter: [term] })

  assert.equal(history.undo(), true)
  assert.deepEqual(controller.unresolvedTerms, [])
  assert.equal(history.redo(), true)
  assert.deepEqual(controller.unresolvedTerms, [term])
})

test("reports unsaved and pending work from the registered rows", () => {
  const history = new AdminOriginalSongAssignmentHistory()
  const picker = buildPicker(history)
  assert.equal(history.dirty, false)
  assert.equal(history.pending, false)

  picker.unresolvedTerms = [buildPendingOriginalSongTerm("ほし")]
  assert.equal(history.dirty, true)
  assert.equal(history.pending, true)

  picker.unresolvedTerms = [{ id: "term-1", query: "ほし", state: "missing", options: [] }]
  assert.equal(history.dirty, true)
  assert.equal(history.pending, false)
})

test("counts words typed but not chosen as unsaved and unsettled", () => {
  const history = new AdminOriginalSongAssignmentHistory()
  const picker = buildPicker(history)
  picker.unresolvedTerms = [{ id: "term-1", query: "ほし", state: "missing", options: [] }]
  picker.inputTarget.value = " おてんば "
  assert.deepEqual(queries(history.unsettledTerms), ["ほし", "おてんば"])

  picker.unresolvedTerms = []
  assert.equal(history.dirty, true)
  assert.equal(history.pending, false)

  picker.inputTarget.value = "　"
  assert.equal(history.dirty, false)
})

test("stays unsaved after undoing every step that is still in the history", () => {
  const history = new AdminOriginalSongAssignmentHistory()
  const picker = buildPicker(history)
  for (let index = 0; index < 51; index += 1) {
    picker.changeSelection({ options: [...picker.selectedOptions, { value: `song-${index}`, label: "" }], unresolved: [] })
  }
  while (history.undo());

  assert.deepEqual(codes(picker.selectedOptions), ["song-0"])
  assert.equal(history.dirty, true)
})

test("is not unsaved when a removed song is selected again", () => {
  const picker = buildPicker()
  picker.selectedOptions = [SONG_A, SONG_B]
  picker.initialCodes = ["song-a", "song-b"]

  picker.changeSelection({ options: [SONG_B], unresolved: [] })
  assert.equal(picker.changed, true)
  picker.changeSelection({ options: [SONG_B, SONG_A], unresolved: [] })
  assert.equal(picker.changed, false)
})

test("applies a paste even when the search field is used before the response", async () => {
  await withRequests(async (requests) => {
    const picker = buildPicker()
    const paste = picker.resolvePastedText("A")
    assert.equal(requests[0].options.method, "POST")
    assert.equal(requests[0].options.headers["X-CSRF-Token"], "csrf-token")
    const search = picker.loadOptions("a", { activateFirst: true })
    requests[1].respond({ options: [SONG_B] })
    await search
    requests[0].respond(resolutions(["A", SONG_A]))
    await paste

    assert.deepEqual(codes(picker.selectedOptions), ["song-a"])
    assert.deepEqual(picker.unresolvedTerms, [])
  })
})

test("does not let an older search response replace a paste", async () => {
  await withRequests(async (requests) => {
    const picker = buildPicker()
    let rendered = false
    picker.renderOptions = () => { rendered = true }
    const search = picker.loadOptions("", { activateFirst: false })
    const paste = picker.resolvePastedText("ほし")
    requests[1].respond(resolutions(["ほし"]))
    await paste
    requests[0].respond({ options: [SONG_B] })
    await search

    assert.equal(rendered, false)
    assert.deepEqual(queries(picker.unresolvedTerms), ["ほし"])
  })
})

test("keeps a failed paste and updates the same term when it is retried", async () => {
  await withRequests(async (requests) => {
    const picker = buildPicker()
    const paste = picker.resolvePastedText("A")
    requests[0].fail()
    await paste

    const [failedTerm] = picker.unresolvedTerms
    assert.equal(failedTerm.state, "failed")
    assert.equal(failedTerm.query, "A")

    picker.unresolvedTermFor = () => failedTerm
    const retry = picker.retryTerm({ preventDefault() {} })
    assert.deepEqual(picker.unresolvedTerms.map(({ id, state }) => [id, state]), [[failedTerm.id, "pending"]])
    requests[1].respond(resolutions(["A", SONG_A]))
    await retry

    assert.deepEqual(codes(picker.selectedOptions), ["song-a"])
    assert.deepEqual(picker.unresolvedTerms, [])
    picker.history.undo()
    assert.deepEqual(picker.selection, { options: [], unresolved: [] })
    picker.history.redo()
    assert.deepEqual(codes(picker.selectedOptions), ["song-a"])
  })
})

test("never restores a word that waits for a finished request", async () => {
  await withRequests(async (requests) => {
    const picker = buildPicker()
    const paste = picker.resolvePastedText("A")
    picker.changeSelection({ options: [SONG_B], unresolved: picker.unresolvedTerms })
    requests[0].respond(resolutions(["A", SONG_A]))
    await paste
    assert.deepEqual(codes(picker.selectedOptions), ["song-b", "song-a"])

    picker.history.undo()
    assert.deepEqual(picker.selection, { options: [SONG_A], unresolved: [] })
    picker.history.undo()
    assert.deepEqual(picker.selection, { options: [], unresolved: [] })
  })
})

test("does not change the row when a response arrives after undo, and redo shows the result", async () => {
  await withRequests(async (requests) => {
    const picker = buildPicker()
    const paste = picker.resolvePastedText("A / ほし")
    picker.history.undo()
    requests[0].respond(resolutions(["A", SONG_A], ["ほし"]))
    await paste
    assert.deepEqual(picker.selection, { options: [], unresolved: [] })

    picker.history.redo()
    assert.deepEqual(codes(picker.selectedOptions), ["song-a"])
    assert.deepEqual(queries(picker.unresolvedTerms), ["ほし"])
    assert.equal(picker.history.pending, false)
  })
})

test("keeps the other words when one candidate is selected", () => {
  const picker = buildPicker()
  const ambiguous = { id: "term-1", query: "人気", state: "ambiguous", options: [SONG_A, SONG_B] }
  const missing = { id: "term-2", query: "ほし", state: "missing", options: [], editable: true }
  picker.unresolvedTerms = [ambiguous, missing]
  picker.unresolvedTermFor = () => ambiguous
  picker.updateActiveOption = () => {}
  picker.focusInputQuietly = () => {}

  picker.selectOption({ dataset: SONG_B })

  assert.deepEqual(codes(picker.selectedOptions), ["song-b"])
  assert.deepEqual(picker.unresolvedTerms, [missing])
  picker.history.undo()
  assert.deepEqual(picker.selection, { options: [], unresolved: [ambiguous, missing] })
})

test("ignores the response for an earlier correction", async () => {
  await withRequests(async (requests) => {
    const picker = buildPicker()
    picker.unresolvedTerms = [{ id: "term-1", query: "お", state: "missing", options: [], editable: true }]
    const earlier = picker.resolveEditedTerm("term-1")
    picker.updateTerm("term-1", { query: "おてんば" })
    const later = picker.resolveEditedTerm("term-1")
    requests[1].respond(resolutions(["おてんば", SONG_A]))
    await later
    requests[0].respond(resolutions(["お", SONG_B]))
    await earlier

    assert.deepEqual(codes(picker.selectedOptions), ["song-a"])
    assert.deepEqual(picker.unresolvedTerms, [])
  })
})

test("closes the candidates after one is selected and keeps the cursor in the field", () => {
  const picker = buildPicker()
  const calls = []
  picker.inputTarget.value = "Song"
  picker.currentOptions = [SONG_A, SONG_B]
  picker.unresolvedTermFor = () => undefined
  picker.close = () => calls.push("close")
  picker.open = () => calls.push("open")
  picker.focusInputQuietly = () => calls.push("focus")

  picker.selectOption({ dataset: SONG_A })

  assert.deepEqual(codes(picker.selectedOptions), ["song-a"])
  assert.equal(picker.inputTarget.value, "")
  assert.deepEqual(calls, ["close", "focus"])
})
