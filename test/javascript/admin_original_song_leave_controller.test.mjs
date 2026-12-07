import assert from "node:assert/strict"
import test from "node:test"

import AdminOriginalSongLeaveController from "../../app/javascript/controllers/admin_original_song_leave_controller.js"

function withLeaveController({ dirty = false, pending = false, unresolvedTerms = [], accepts = false }, callback) {
  const previousWindow = globalThis.window
  const previousDocument = globalThis.document
  const confirmations = []
  const toasts = []
  const searchForm = { resets: 0, reset() { this.resets += 1 } }
  globalThis.document = { querySelectorAll: () => [searchForm] }
  globalThis.window = {
    confirm(message) {
      confirmations.push(message)
      return accepts
    },
    dispatchEvent(event) {
      toasts.push(event.detail.message)
    }
  }

  const controller = Object.create(AdminOriginalSongLeaveController.prototype)
  controller.history = { dirty, pending, unresolvedTerms }
  controller.saving = false
  controller.leaveMessageValue = "保存せずに移動しますか？"
  controller.pendingMessageValue = "候補を確認中です"
  controller.unresolvedMessageValue = "%{terms}が未確定です。残して進みますか？"

  try {
    callback({ controller, confirmations, toasts, searchForm })
  } finally {
    globalThis.window = previousWindow
    globalThis.document = previousDocument
  }
}

function cancelableEvent(detail = {}) {
  return {
    detail,
    defaultPrevented: false,
    preventDefault() {
      this.defaultPrevented = true
    }
  }
}

test("asks before leaving only when there are unsaved changes", () => {
  withLeaveController({ dirty: false }, ({ controller, confirmations }) => {
    const visit = cancelableEvent()
    const unload = cancelableEvent()
    controller.confirmVisit(visit)
    controller.confirmUnload(unload)

    assert.deepEqual(confirmations, [])
    assert.equal(visit.defaultPrevented, false)
    assert.equal(unload.defaultPrevented, false)
  })

  withLeaveController({ dirty: true }, ({ controller, confirmations }) => {
    const visit = cancelableEvent()
    const unload = cancelableEvent()
    controller.confirmVisit(visit)
    controller.confirmUnload(unload)

    assert.deepEqual(confirmations, ["保存せずに移動しますか？"])
    assert.equal(visit.defaultPrevented, true)
    assert.equal(unload.defaultPrevented, true)
  })
})

test("leaves when the confirmation is accepted", () => {
  withLeaveController({ dirty: true, accepts: true }, ({ controller, searchForm }) => {
    const visit = cancelableEvent()
    controller.confirmVisit(visit)

    assert.equal(visit.defaultPrevented, false)
    assert.equal(searchForm.resets, 0)
  })
})

test("restores the list conditions when staying on the page", () => {
  withLeaveController({ dirty: true }, ({ controller, searchForm }) => {
    controller.confirmVisit(cancelableEvent())

    assert.equal(searchForm.resets, 1)
  })
})

test("does not ask while saving, and asks again after the save fails", () => {
  withLeaveController({ dirty: true }, ({ controller, confirmations }) => {
    controller.startSaving()
    controller.finishSaving(cancelableEvent({ success: true }))
    controller.confirmVisit(cancelableEvent())
    assert.deepEqual(confirmations, [])

    controller.startSaving()
    controller.finishSaving(cancelableEvent({ success: false }))
    controller.confirmVisit(cancelableEvent())
    assert.equal(confirmations.length, 1)
  })
})

test("stops a save while pasted words are being checked", () => {
  withLeaveController({ pending: true, unresolvedTerms: [{ query: "ほし" }], accepts: true }, ({ controller, confirmations, toasts }) => {
    const submit = cancelableEvent()
    controller.confirmSubmit(submit)

    assert.equal(submit.defaultPrevented, true)
    assert.deepEqual(toasts, ["候補を確認中です"])
    assert.deepEqual(confirmations, [])
  })
})

test("asks before saving when unresolved words remain", () => {
  for (const accepts of [true, false]) {
    withLeaveController({ unresolvedTerms: [{ query: "$& ほし" }], accepts }, ({ controller, confirmations }) => {
      const submit = cancelableEvent()
      controller.confirmSubmit(submit)

      assert.deepEqual(confirmations, ["『$& ほし』が未確定です。残して進みますか？"])
      assert.equal(submit.defaultPrevented, !accepts)
    })
  }
})

test("saves without asking when every word is resolved", () => {
  withLeaveController({ dirty: true }, ({ controller, confirmations }) => {
    const submit = cancelableEvent()
    controller.confirmSubmit(submit)

    assert.equal(submit.defaultPrevented, false)
    assert.deepEqual(confirmations, [])
  })
})
