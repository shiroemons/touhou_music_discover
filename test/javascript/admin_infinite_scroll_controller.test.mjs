import assert from "node:assert/strict"
import test from "node:test"

import AdminInfiniteScrollController from "../../app/javascript/controllers/admin_infinite_scroll_controller.js"

function buildController() {
  const controller = Object.create(AdminInfiniteScrollController.prototype)
  controller.nextUrlValue = "/admin/circles?page=2"
  controller.loading = false
  controller.paused = false
  controller.abortController = null
  controller.hasStatusTarget = true
  controller.statusTarget = {
    dataset: {},
    textContent: ""
  }
  controller.hasRetryTarget = true
  controller.retryTarget = { hidden: true }
  controller.rowsTarget = {
    appended: [],
    appendChild(row) {
      this.appended.push(row)
    }
  }
  controller.sentinelTarget = {}
  controller.observer = {
    calls: [],
    observe(element) {
      this.calls.push(["observe", element])
    },
    unobserve(element) {
      this.calls.push(["unobserve", element])
    }
  }
  controller.hideRetry = () => {
    controller.retryTarget.hidden = true
  }
  controller.showRetry = () => {
    controller.retryTarget.hidden = false
  }
  controller.finished = false
  controller.finish = () => {
    controller.finished = true
  }
  return controller
}

async function withResponse(querySelector, callback) {
  const previousFetch = globalThis.fetch
  const previousDOMParser = globalThis.DOMParser
  globalThis.fetch = async () => ({
    ok: true,
    text: async () => ""
  })
  globalThis.DOMParser = class {
    parseFromString() {
      return { querySelector }
    }
  }

  try {
    await callback()
  } finally {
    globalThis.fetch = previousFetch
    globalThis.DOMParser = previousDOMParser
  }
}

function pageWith(rows, nextUrl) {
  return (selector) => selector.includes("rows")
    ? { children: rows }
    : { dataset: { adminInfiniteScrollNextUrlValue: nextUrl } }
}

test("shows retry controls when a successful response is not an infinite-scroll page", async () => {
  await withResponse(() => null, async () => {
    const controller = buildController()
    await controller.loadNextPage()

    assert.equal(controller.paused, true)
    assert.equal(controller.loading, false)
    assert.equal(controller.finished, false)
    assert.equal(controller.rowsTarget.appended.length, 0)
    assert.equal(controller.statusTarget.textContent, "読み込みに失敗しました")
    assert.equal(controller.retryTarget.hidden, false)
  })
})

test("watches the end of the list again after each page so that a tall screen keeps loading", async () => {
  await withResponse(pageWith(["row"], "/admin/circles?page=3"), async () => {
    const controller = buildController()
    await controller.loadNextPage()

    assert.deepEqual(controller.rowsTarget.appended, ["row"])
    assert.equal(controller.nextUrlValue, "/admin/circles?page=3")
    assert.equal(controller.loading, false)
    assert.deepEqual(controller.observer.calls, [
      ["unobserve", controller.sentinelTarget],
      ["observe", controller.sentinelTarget]
    ])
  })
})

test("stops watching after the last page", async () => {
  await withResponse(pageWith(["row"], ""), async () => {
    const controller = buildController()
    await controller.loadNextPage()

    assert.equal(controller.finished, true)
    assert.deepEqual(controller.observer.calls, [])
  })
})

test("同じ配信日の続きは既存の一覧に加え、別の日は見出しごと追加する", async () => {
  const controller = buildController()
  const items = ["first"]
  const group = (day, list) => ({ dataset: { group: day }, querySelector: () => list })
  controller.rowsTarget.lastElementChild = group("2026-09-30", { append: (...more) => items.push(...more) })
  const continuation = group("2026-09-30", { children: ["second", "third"] })
  const older = group("2026-06-30", { children: ["fourth"] })

  await withResponse(pageWith([continuation, older], ""), () => controller.loadNextPage())

  assert.deepEqual(items, ["first", "second", "third"])
  assert.deepEqual(controller.rowsTarget.appended, [older])
})
