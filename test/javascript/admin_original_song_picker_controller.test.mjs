import assert from "node:assert/strict"
import test from "node:test"

import { originalSongListboxPlacement } from "../../app/javascript/controllers/admin_original_song_listbox.mjs"
import AdminOriginalSongPickerController from "../../app/javascript/controllers/admin_original_song_picker_controller.js"

function distributeRows(text, { rowsBelow }) {
  const previousWindow = globalThis.window
  const toasts = []
  globalThis.window = { dispatchEvent: (event) => toasts.push(event.detail) }

  const elements = Array.from({ length: rowsBelow }, () => ({
    texts: [],
    dispatchEvent(event) {
      this.texts.push(event.detail.text)
    }
  }))
  const controller = buildController()
  Object.defineProperty(controller, "element", { value: elements[0] })
  controller.overflowTextValue = "%{count}行が入りきりませんでした。"
  controller.pickerElementsForDistribution = () => elements
  controller.history = { controllerFor: () => ({ historyChange: () => ({}) }), begin: () => ({}) }

  try {
    controller.resolvePastedRows(controller.pastedRows(text))
  } finally {
    globalThis.window = previousWindow
  }
  return { assigned: elements.map(({ texts }) => texts), toasts }
}

test("tells how many pasted rows did not fit and assigns the others", () => {
  const { assigned, toasts } = distributeRows("A / B\nC / D\nE\nF", { rowsBelow: 2 })

  assert.deepEqual(assigned, [["A / B"], ["C / D"]])
  assert.deepEqual(toasts.map(({ message, variant }) => [message, variant]), [["2行が入りきりませんでした。", "warning"]])
})

test("stays quiet when every pasted row fits", () => {
  assert.deepEqual(distributeRows("A / B\nC / D", { rowsBelow: 2 }).toasts, [])
  assert.deepEqual(distributeRows("A / B\nC / D", { rowsBelow: 3 }).toasts, [])
})

test("keeps blank rows and empty final TSV cells in their original positions", () => {
  const { assigned, toasts } = distributeRows("\r\ntrack 1\tSong A\r\ntrack 2\t\r\nSong C\r\n", { rowsBelow: 4 })

  assert.deepEqual(assigned, [[], ["Song A"], [], ["Song C"]])
  assert.deepEqual(toasts, [])
})

test("does not use the track title if the only pasted original-song cell is empty", () => {
  assert.deepEqual(buildController().pastedRows("Track name\t"), [""])
})

test("opens the candidates on the side with more room", () => {
  assert.deepEqual(originalSongListboxPlacement({ top: 200, bottom: 234 }, 900), { side: "below", height: 320 })
  assert.deepEqual(originalSongListboxPlacement({ top: 760, bottom: 794 }, 900), { side: "above", height: 320 })
  assert.deepEqual(originalSongListboxPlacement({ top: 300, bottom: 334 }, 600), { side: "below", height: 194 })
})

function buildController() {
  const controller = Object.create(AdminOriginalSongPickerController.prototype)
  controller.hasUrlValue = true
  controller.urlValue = "/admin/original-song-options"
  controller.loadedQuery = null
  controller.requestSequence = 0
  controller.selectedOptions = []
  controller.visibleOptions = () => []
  controller.updateActiveOption = () => {}
  controller.listboxTarget = {
    attributes: {},
    setAttribute(name, value) {
      this.attributes[name] = value
    },
    removeAttribute(name) {
      delete this.attributes[name]
    }
  }
  controller.renderOptions = (options) => {
    controller.renderedOptions = options
    controller.errorShown = false
  }
  controller.renderError = (retryAction) => {
    controller.retryAction = retryAction
    controller.errorShown = true
  }
  return controller
}

test("shows a retryable error instead of an empty result after search failure", async () => {
  const previousFetch = globalThis.fetch
  const previousWindow = globalThis.window
  const requests = []
  let attempt = 0
  globalThis.window = { location: { origin: "http://example.test" } }
  globalThis.fetch = async (url) => {
    requests.push(url.toString())
    attempt += 1
    if (attempt === 1) return { ok: false, status: 503 }

    return {
      ok: true,
      json: async () => ({ options: [{ value: "song-1", label: "Song 1" }] })
    }
  }

  try {
    const controller = buildController()
    await controller.loadOptions("霊夢", { activateFirst: true })

    assert.equal(controller.errorShown, true)
    assert.equal(controller.renderedOptions, undefined)
    assert.equal(typeof controller.retryAction, "function")

    await controller.retry({ preventDefault() {} })

    assert.deepEqual(controller.renderedOptions, [{ value: "song-1", label: "Song 1" }])
    assert.equal(controller.errorShown, false)
    assert.equal(requests.length, 2)
    assert.equal(new URL(requests[0]).searchParams.get("q"), "霊夢")
    assert.equal(new URL(requests[1]).searchParams.get("q"), "霊夢")
    assert.equal(controller.listboxTarget.attributes["aria-busy"], undefined)
  } finally {
    globalThis.fetch = previousFetch
    globalThis.window = previousWindow
  }
})

test("ignores a stale search failure after a newer query has started", async () => {
  const previousFetch = globalThis.fetch
  const previousWindow = globalThis.window
  const pending = {}
  globalThis.window = { location: { origin: "http://example.test" } }
  globalThis.fetch = async (url) => new Promise((resolve) => {
    pending[new URL(url).searchParams.get("q")] = resolve
  })

  try {
    const controller = buildController()
    const oldRequest = controller.loadOptions("old", { activateFirst: true })
    const newRequest = controller.loadOptions("new", { activateFirst: true })

    pending.new({
      ok: true,
      json: async () => ({ options: [{ value: "new-song", label: "New Song" }] })
    })
    await newRequest

    pending.old({ ok: false, status: 503 })
    await oldRequest

    assert.deepEqual(controller.renderedOptions, [{ value: "new-song", label: "New Song" }])
    assert.equal(controller.errorShown, false)
  } finally {
    globalThis.fetch = previousFetch
    globalThis.window = previousWindow
  }
})

test("ignores JSON completed after a newer search and leaves its candidates in place", async (context) => {
  const originalWindow = globalThis.window
  globalThis.window = { location: { origin: "http://example.test" } }
  context.after(() => { globalThis.window = originalWindow })
  const pending = new Map()
  context.mock.method(globalThis, "fetch", async (url, { signal }) => ({
    ok: true,
    json: () => new Promise((resolve) => pending.set(new URL(url).searchParams.get("q"), { signal, resolve }))
  }))

  const controller = buildController()
  const old = controller.loadOptions("old", { activateFirst: true })
  await Promise.resolve()
  const current = controller.loadOptions("new", { activateFirst: true })
  await Promise.resolve()
  pending.get("new").resolve({ options: ["new"] })
  await current
  assert.equal(pending.get("old").signal.aborted, true)
  pending.get("old").resolve({ options: ["old"] })
  await old
  assert.deepEqual(controller.renderedOptions, ["new"])
  assert.equal(controller.loadedQuery, "new")
})

test("releases the search busy state and offers retry when the request times out", async (context) => {
  const originalWindow = globalThis.window
  globalThis.window = { location: { origin: "http://example.test" } }
  context.after(() => { globalThis.window = originalWindow })
  context.mock.timers.enable({ apis: ["setTimeout"] })
  context.mock.method(globalThis, "fetch", (_url, { signal }) => new Promise((_resolve, reject) => {
    signal.addEventListener("abort", () => reject(signal.reason))
  }))
  const controller = buildController()
  const loading = controller.loadOptions("slow", { activateFirst: true })
  context.mock.timers.tick(10000)
  await loading

  assert.equal(controller.listboxTarget.attributes["aria-busy"], undefined)
  assert.equal(controller.errorShown, true)
  assert.equal(typeof controller.retryAction, "function")
})

function buildKeyboardController({ options = [], activeIndex = -1 } = {}) {
  const controller = buildController()
  controller.inputTarget = { value: "おてんば" }
  controller.visibleOptions = () => options
  controller.activeIndex = activeIndex
  controller.selected = []
  controller.selectOption = (option) => controller.selected.push(option)
  return controller
}

function keyEvent(attributes) {
  return {
    key: "Enter",
    isComposing: false,
    keyCode: 13,
    defaultPrevented: false,
    preventDefault() {
      this.defaultPrevented = true
    },
    ...attributes
  }
}

test("selects the active option with Enter", () => {
  const controller = buildKeyboardController({ options: ["song-1", "song-2"], activeIndex: 1 })
  const event = keyEvent()

  controller.keydown(event)

  assert.deepEqual(controller.selected, ["song-2"])
  assert.equal(event.defaultPrevented, true)
})

function editText(controller) {
  controller.inputTarget = { value: "恋色" }
  controller.unresolvedTerms = []
  controller.open = () => {}
  controller.filter()
  clearTimeout(controller.searchTimer)
}

test("does not select a candidate for the previous text with Enter", () => {
  const controller = buildKeyboardController({ options: ["song-1"], activeIndex: 0 })

  editText(controller)
  controller.keydown(keyEvent({ key: "ArrowDown" }))
  controller.keydown(keyEvent())

  assert.deepEqual(controller.selected, [])
})

test("gives up the search with Escape without opening the candidates again", (context) => {
  context.mock.timers.enable({ apis: ["setTimeout"] })
  const controller = buildKeyboardController({ options: ["song-1"], activeIndex: 0 })
  controller.unresolvedTerms = []
  controller.inputTarget.setAttribute = () => {}
  controller.listboxTarget.replaceChildren = () => {}
  controller.open = () => {}
  controller.loadOptions = () => { controller.searched = true }
  const event = keyEvent({ key: "Escape" })

  controller.filter()
  controller.keydown(event)
  context.mock.timers.tick(1000)
  controller.keydown(keyEvent())

  assert.equal(event.defaultPrevented, true)
  assert.equal(controller.inputTarget.value, "")
  assert.equal(controller.listboxTarget.hidden, true)
  assert.equal(controller.searched, undefined)
  assert.deepEqual(controller.selected, [])
})

test("does not make an unrelated song ready for Enter when the text is cleared", (context) => {
  context.mock.timers.enable({ apis: ["setTimeout"] })
  const ready = (value) => {
    const controller = buildKeyboardController()
    controller.unresolvedTerms = []
    controller.inputTarget.value = value
    controller.open = () => {}
    controller.loadOptions = (_query, { activateFirst }) => { controller.ready = activateFirst }
    controller.filter()
    context.mock.timers.tick(150)
    return controller.ready
  }

  assert.equal(ready("恋色"), true)
  assert.equal(ready(""), false)
})

test("keeps the candidate when the text is confirmed without being changed", () => {
  const controller = buildKeyboardController({ options: ["song-1"], activeIndex: 0 })
  controller.loadedQuery = "恋色"

  editText(controller)
  controller.keydown(keyEvent())

  assert.deepEqual(controller.selected, ["song-1"])
})

test("ignores the candidates for a text that has been changed since", async () => {
  const previousFetch = globalThis.fetch
  const previousWindow = globalThis.window
  let respond
  globalThis.window = { location: { origin: "http://example.test" } }
  globalThis.fetch = () => new Promise((resolve) => { respond = resolve })

  try {
    const controller = buildController()
    const loading = controller.loadOptions("恋", { activateFirst: true })
    assert.equal(controller.listboxTarget.attributes["aria-busy"], "true")

    editText(controller)
    respond({ ok: true, json: async () => ({ options: [{ value: "song-1", label: "Song 1" }] }) })
    await loading

    assert.equal(controller.renderedOptions, undefined)
    assert.equal(controller.activeIndex, -1)
    assert.equal(controller.listboxTarget.attributes["aria-busy"], undefined)
  } finally {
    globalThis.fetch = previousFetch
    globalThis.window = previousWindow
  }
})

test("does not submit the form with Enter when no option is active", () => {
  const controller = buildKeyboardController()
  const event = keyEvent()

  controller.keydown(event)

  assert.deepEqual(controller.selected, [])
  assert.equal(event.defaultPrevented, true)
})

test("ignores Enter that confirms an input method conversion", () => {
  const controller = buildKeyboardController({ options: ["song-1"], activeIndex: 0 })
  let retried = false
  controller.retryMissingQuery = () => { retried = true }

  for (const attributes of [{ isComposing: true }, { keyCode: 229 }]) {
    const event = keyEvent(attributes)
    controller.keydown(event)
    controller.keydownMissingQuery(event)
    assert.equal(event.defaultPrevented, false)
  }

  assert.deepEqual(controller.selected, [])
  assert.equal(retried, false)
})

test("keeps the text being corrected when leaving it with Escape", () => {
  const controller = buildKeyboardController()
  let focused = false
  controller.focusInputQuietly = () => { focused = true }
  const event = keyEvent({ key: "Escape" })

  controller.keydownMissingQuery(event)

  assert.equal(event.defaultPrevented, true)
  assert.equal(focused, true)
})
