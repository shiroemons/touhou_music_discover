import assert from "node:assert/strict"
import test from "node:test"

import AdminPageWidthController from "../../app/javascript/controllers/admin_page_width_controller.js"

function buildController(t, { width, setItem = () => {} }) {
  const buttons = ["center", "full"].map((value) => ({ value, attributes: {}, setAttribute(name, text) { this.attributes[name] = text } }))
  const root = { dataset: { adminPageWidth: width } }
  const controller = Object.create(AdminPageWidthController.prototype)
  Object.defineProperty(controller, "buttonTargets", { value: buttons })

  const originals = { document: globalThis.document, localStorage: Object.getOwnPropertyDescriptor(globalThis, "localStorage") }
  globalThis.document = { documentElement: root }
  Object.defineProperty(globalThis, "localStorage", { configurable: true, value: { setItem } })
  t.after(() => {
    globalThis.document = originals.document
    if (originals.localStorage) Object.defineProperty(globalThis, "localStorage", originals.localStorage)
    else delete globalThis.localStorage
  })

  return { controller, root, buttons, pressed: () => buttons.filter((button) => button.attributes["aria-pressed"] === "true").map((button) => button.value) }
}

test("marks the width applied before the first paint", (t) => {
  const { controller, pressed } = buildController(t, { width: "full" })

  controller.connect()

  assert.deepEqual(pressed(), ["full"])
})

test("switches the width and remembers it", (t) => {
  const saved = []
  const { controller, root, buttons, pressed } = buildController(t, { width: "center", setItem: (...args) => saved.push(args) })

  controller.set({ currentTarget: buttons[1] })

  assert.equal(root.dataset.adminPageWidth, "full")
  assert.deepEqual(pressed(), ["full"])
  assert.deepEqual(saved, [["touhou-admin-page-width", "full"]])
})

test("still switches when the choice cannot be saved", (t) => {
  const { controller, root, buttons, pressed } = buildController(t, { width: "full", setItem: () => { throw new Error("blocked") } })

  controller.set({ currentTarget: buttons[0] })

  assert.equal(root.dataset.adminPageWidth, "center")
  assert.deepEqual(pressed(), ["center"])
})
