import assert from "node:assert/strict"
import test from "node:test"

import AdminSearchShortcutController from "../../app/javascript/controllers/admin_search_shortcut_controller.js"

function searchInput({ visible = true } = {}) {
  return {
    focused: false,
    selected: false,
    checkVisibility: () => visible,
    focus() { this.focused = true },
    select() { this.selected = true }
  }
}

function press({ key = "/", main = [], top = [], editing = false, dialog = null, ...rest } = {}) {
  const controller = Object.create(AdminSearchShortcutController.prototype)
  const event = {
    key,
    prevented: false,
    target: { closest: () => (editing ? {} : null) },
    preventDefault() { this.prevented = true },
    ...rest
  }
  const previousDocument = globalThis.document

  Object.defineProperty(controller, "element", {
    value: { querySelectorAll: (selector) => (selector.startsWith("main") ? main : top) }
  })
  globalThis.document = { querySelector: () => dialog }
  try {
    controller.focus(event)
  } finally {
    globalThis.document = previousDocument
  }
  return event
}

test("moves to the search field on the page before the one in the top bar", () => {
  const main = searchInput()
  const top = searchInput()
  const event = press({ main: [main], top: [top] })

  assert.equal(main.focused, true)
  assert.equal(main.selected, true)
  assert.equal(top.focused, false)
  assert.equal(event.prevented, true)
})

test("uses the top bar when the page has no visible search field", () => {
  const top = searchInput()

  press({ main: [searchInput({ visible: false })], top: [top] })

  assert.equal(top.focused, true)
})

test("leaves the key alone while typing, in a dialog, or with a modifier", () => {
  for (const situation of [{ editing: true }, { dialog: {} }, { metaKey: true }, { ctrlKey: true }, { isComposing: true }, { key: "a" }]) {
    const main = searchInput()
    const event = press({ main: [main], ...situation })

    assert.equal(main.focused, false)
    assert.equal(event.prevented, false)
  }
})

test("does not swallow the key when there is nowhere to move", () => {
  assert.equal(press().prevented, false)
})
