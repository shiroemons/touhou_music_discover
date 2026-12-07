import assert from "node:assert/strict"
import test from "node:test"

import ReloadOnRestoreController from "../../app/javascript/controllers/reload_on_restore_controller.js"

function reloadsOn(event) {
  const originalWindow = globalThis.window
  let reloads = 0
  globalThis.window = { location: { reload: () => { reloads += 1 } } }

  try {
    Object.create(ReloadOnRestoreController.prototype).reload(event)
  } finally {
    globalThis.window = originalWindow
  }

  return reloads
}

test("reloads a page the browser restored", () => {
  assert.equal(reloadsOn({ persisted: true }), 1)
})

test("leaves a page that was just loaded alone", () => {
  assert.equal(reloadsOn({ persisted: false }), 0)
})
