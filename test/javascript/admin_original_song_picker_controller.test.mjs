import assert from "node:assert/strict"
import test from "node:test"

import AdminOriginalSongPickerController from "../../app/javascript/controllers/admin_original_song_picker_controller.js"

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
