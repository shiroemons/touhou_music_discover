import assert from "node:assert/strict"
import test from "node:test"

import AdminAssociationSelectController from "../../app/javascript/controllers/admin_association_select_controller.js"

function buildController() {
  const controller = Object.create(AdminAssociationSelectController.prototype)
  controller.hasUrlValue = true
  controller.urlValue = "/admin/association-options"
  controller.loadedQuery = null
  controller.requestSequence = 0
  controller.multipleValue = false
  controller.selectedValue = ""
  controller.selectedValues = []
  controller.visibleOptions = () => []
  controller.updateActiveOption = () => {}
  controller.inputTarget = {
    removeAttribute() {}
  }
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

test("shows a retryable error instead of clearing association options after failure", async () => {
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
      json: async () => ({ options: [{ value: "album-1", label: "Album 1" }] })
    }
  }

  try {
    const controller = buildController()
    await controller.loadOptions("Album", { activateFirst: true })

    assert.equal(controller.errorShown, true)
    assert.equal(controller.renderedOptions, undefined)
    assert.equal(typeof controller.retryAction, "function")

    await controller.retry({ preventDefault() {} })

    assert.deepEqual(controller.renderedOptions, [{ value: "album-1", label: "Album 1" }])
    assert.equal(controller.errorShown, false)
    assert.equal(requests.length, 2)
    assert.equal(new URL(requests[0]).searchParams.get("q"), "Album")
    assert.equal(new URL(requests[1]).searchParams.get("q"), "Album")
    assert.equal(controller.listboxTarget.attributes["aria-busy"], undefined)
  } finally {
    globalThis.fetch = previousFetch
    globalThis.window = previousWindow
  }
})

test("ignores a stale association failure after a newer query has started", async () => {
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
      json: async () => ({ options: [{ value: "new-album", label: "New Album" }] })
    })
    await newRequest

    pending.old({ ok: false, status: 503 })
    await oldRequest

    assert.deepEqual(controller.renderedOptions, [{ value: "new-album", label: "New Album" }])
    assert.equal(controller.errorShown, false)
  } finally {
    globalThis.fetch = previousFetch
    globalThis.window = previousWindow
  }
})

test("discards the old JSON body and aborts its fetch without clearing the new busy state", async (context) => {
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
  assert.equal(pending.get("old").signal.aborted, true)
  pending.get("old").resolve({ options: ["old"] })
  await old
  assert.equal(controller.listboxTarget.attributes["aria-busy"], "true")
  pending.get("new").resolve({ options: ["new"] })
  await current
  assert.deepEqual(controller.renderedOptions, ["new"])
  assert.equal(controller.listboxTarget.attributes["aria-busy"], undefined)
})

function buildTypingController({ value, loadedQuery, multiple = false }) {
  const controller = buildController()
  const options = [{ dataset: { value: "album-1", label: "Album 1" } }]
  controller.multipleValue = multiple
  controller.loadedQuery = loadedQuery
  controller.selectedLabel = "Album 0"
  controller.activeIndex = 0
  controller.visibleOptions = () => options
  controller.optionTargets = options
  controller.selectOption = (option) => { controller.chosen = option.dataset.value }
  controller.inputTarget.value = value
  controller.inputTarget.setAttribute = () => {}
  controller.inputTarget.select = () => { controller.textSelected = true }
  controller.listboxTarget.hidden = false
  Object.defineProperty(controller, "element", { value: { classList: { add() {}, remove() {} } } })
  return controller
}

function press(controller, key, event = {}) {
  let prevented = false
  controller.keydown({ key, preventDefault: () => { prevented = true }, ...event })
  return prevented
}

function pressEnter(controller, event) {
  return press(controller, "Enter", event)
}

test("neither chooses an old candidate nor submits the form before new candidates arrive", (context) => {
  context.mock.timers.enable({ apis: ["setTimeout"] })
  const controller = buildTypingController({ value: "new", loadedQuery: "old" })

  controller.filter()
  press(controller, "ArrowDown")

  assert.equal(pressEnter(controller), true)
  assert.equal(controller.chosen, undefined)
})

test("ignores candidates requested before the text was changed", async (context) => {
  context.mock.timers.enable({ apis: ["setTimeout"] })
  context.mock.method(globalThis, "fetch", async () => ({ ok: true, json: async () => ({ options: [{ value: "old-album" }] }) }))
  globalThis.window = { location: { origin: "http://example.test" } }
  context.after(() => { delete globalThis.window })
  const controller = buildTypingController({ value: "new", loadedQuery: null })

  const oldRequest = controller.loadOptions("old", { activateFirst: true })
  controller.filter()
  await oldRequest

  assert.equal(controller.renderedOptions, undefined)
})

test("keeps the candidate when only the conversion was confirmed", (context) => {
  context.mock.timers.enable({ apis: ["setTimeout"] })
  const controller = buildTypingController({ value: "same", loadedQuery: "same" })

  assert.equal(pressEnter(controller, { isComposing: true }), false)
  assert.equal(pressEnter(controller, { keyCode: 229 }), false)
  assert.equal(controller.chosen, undefined)

  controller.filter()

  assert.equal(pressEnter(controller), true)
  assert.equal(controller.chosen, "album-1")
})

test("submits the form with Enter only when nothing is left to choose", () => {
  const submits = ({ value, multiple }) => {
    const controller = buildTypingController({ value, multiple, loadedQuery: "" })
    controller.activeIndex = -1
    return !pressEnter(controller)
  }

  assert.equal(submits({ value: "Album 0" }), true)
  assert.equal(submits({ value: "no match" }), false)
  assert.equal(submits({ value: "", multiple: true }), true)
  assert.equal(submits({ value: "no match", multiple: true }), false)
})

test("gives up the search with Escape and goes back to what is selected", (context) => {
  context.mock.timers.enable({ apis: ["setTimeout"] })
  context.after(() => { delete globalThis.document })
  for (const [multiple, settled] of [[false, "Album 0"], [true, ""]]) {
    const controller = buildTypingController({ value: "new", loadedQuery: "old", multiple })
    globalThis.document = { activeElement: controller.inputTarget }
    controller.loadOptions = () => { controller.searched = true }
    controller.filter()

    assert.equal(press(controller, "Escape"), true)
    context.mock.timers.tick(1000)

    assert.equal(controller.inputTarget.value, settled)
    assert.equal(controller.listboxTarget.hidden, true)
    assert.equal(controller.textSelected, true)
    assert.equal(controller.searched, undefined)
    assert.equal(pressEnter(controller), false)
    assert.equal(controller.chosen, undefined)
  }
})

test("selects the chosen name so that the next typing replaces it", (context) => {
  context.after(() => { delete globalThis.document })
  const choose = ({ focused }) => {
    const controller = buildTypingController({ value: "new", loadedQuery: "new" })
    delete controller.selectOption
    controller.hiddenTarget = {}
    controller.syncSelectedState = () => {}
    globalThis.document = { activeElement: focused ? controller.inputTarget : null }
    pressEnter(controller)
    return controller
  }

  const controller = choose({ focused: true })
  assert.equal(controller.hiddenTarget.value, "album-1")
  assert.equal(controller.inputTarget.value, "Album 1")
  assert.equal(controller.textSelected, true)
  assert.equal(choose({ focused: false }).textSelected, undefined)
})

test("does not submit the form while reopened candidates are still on the way", async (context) => {
  let respond
  context.mock.method(globalThis, "fetch", () => new Promise((resolve) => { respond = resolve }))
  globalThis.window = { location: { origin: "http://example.test" } }
  context.after(() => { delete globalThis.window })
  const controller = buildTypingController({ value: "Album 0", loadedQuery: "old" })
  controller.activeIndex = -1
  controller.listboxTarget.hidden = true

  press(controller, "ArrowDown")
  assert.equal(pressEnter(controller), true)
  assert.equal(controller.chosen, undefined)

  respond({ ok: false, status: 503 })
  await new Promise((resolve) => { setImmediate(resolve) })
  assert.equal(controller.errorShown, true)
  assert.equal(pressEnter(controller), false)
})

test("makes the first candidate ready for Enter only when it fits what was typed", (context) => {
  context.mock.timers.enable({ apis: ["setTimeout"] })
  const ready = ({ value, multiple }) => {
    const controller = buildTypingController({ value, loadedQuery: "old", multiple })
    controller.loadOptions = (_query, { activateFirst }) => { controller.ready = activateFirst }
    controller.filter()
    context.mock.timers.tick(150)
    return controller.ready
  }

  assert.equal(ready({ value: "new" }), true)
  assert.equal(ready({ value: " " }), false)
  assert.equal(ready({ value: "" }), false)
  assert.equal(ready({ value: "", multiple: true }), false)
})

test("says so when no candidate fits, and only then", (context) => {
  globalThis.document = { createElement: () => ({ setAttribute() {}, remove() { this.removed = true } }) }
  context.after(() => { delete globalThis.document })
  const controller = buildController()
  const children = []
  delete controller.visibleOptions
  controller.hasUrlValue = false
  controller.emptyTextValue = "候補がありません"
  controller.optionTargets = [{ dataset: { label: "Album 1" }, closest: () => null }]
  Object.assign(controller.listboxTarget, {
    append: (child) => children.push(child),
    querySelector: () => children.find((child) => !child.removed) || null,
    querySelectorAll: () => []
  })
  const messages = () => children.filter((child) => !child.removed).map((child) => child.textContent)

  controller.loadOptions("album", { activateFirst: true })
  assert.deepEqual(messages(), [])

  controller.loadOptions("no match", { activateFirst: true })
  controller.loadOptions("no match at all", { activateFirst: true })
  assert.deepEqual(messages(), ["候補がありません"])
  assert.equal(controller.activeIndex, -1)

  controller.loadOptions("album", { activateFirst: true })
  assert.deepEqual(messages(), [])
})

test("searches again after a failure even when the text goes back to the last loaded one", async (context) => {
  let failing = false
  context.mock.method(globalThis, "fetch", async () => ({ ok: !failing, json: async () => ({ options: [{ value: "album-1" }] }) }))
  globalThis.window = { location: { origin: "http://example.test" } }
  context.after(() => { delete globalThis.window })
  const controller = buildController()

  await controller.loadOptions("old", { activateFirst: true })
  failing = true
  await controller.loadOptions("new", { activateFirst: true })
  assert.equal(controller.errorShown, true)
  failing = false
  await controller.loadOptions("old", { activateFirst: true })

  assert.equal(controller.errorShown, false)
})
