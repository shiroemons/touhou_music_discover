import { expect, test } from "@playwright/test"

test("keeps the newest candidates and saves a distributed paste", async ({ page, context }) => {
  const baseUrl = process.env.BROWSER_TEST_BASE_URL
  const albumPath = process.env.BROWSER_TEST_ALBUM_PATH
  await context.route("**/*", (route) => {
    if (new URL(route.request().url()).origin === new URL(baseUrl).origin) return route.continue()
    return route.abort()
  })

  // 古い検索の本文はすでに受信した状態で保留し、新しい検索が描画されてから解決する。
  await page.addInitScript(() => {
    const fetchRequest = window.fetch.bind(window)
    window.fetch = async (url, options) => {
      const response = await fetchRequest(url, options)
      const requestUrl = new URL(url, window.location.origin)
      if (requestUrl.pathname.endsWith("/options") && requestUrl.searchParams.get("q") === "BROWSER-SONG-B") {
        const data = await response.json()
        response.json = () => new Promise((resolve) => {
          window.releaseOldSearch = () => resolve(data)
        })
      }
      return response
    }
  })
  await page.goto(new URL(albumPath, baseUrl).href)

  const pickers = page.locator(".adm-asg-table").first().getByRole("combobox")
  const inputs = page.locator(".adm-asg-table").first().locator("input[name$='[original_song_codes]']")
  const loaded = page.locator(".adm-asg-table").first().locator("input[name$='[loaded_codes]']")
  const first = pickers.first()
  await expect(first).toBeFocused()

  await first.fill("BROWSER-SONG-B")
  await page.waitForFunction(() => Boolean(window.releaseOldSearch))
  await first.fill("BROWSER-SONG-A")
  await expect(page.getByRole("option", { name: /Browser Regression Song A/ })).toBeVisible()
  await first.press("ArrowDown")
  const activeId = await first.getAttribute("aria-activedescendant")
  expect(activeId).toBeTruthy()
  await expect(page.locator(`[id="${activeId}"]`)).toHaveAttribute("aria-selected", "true")
  await page.evaluate(async () => {
    window.releaseOldSearch()
    await new Promise(requestAnimationFrame)
  })
  await expect(page.getByRole("option", { name: /Browser Regression Song B/ })).toHaveCount(0)
  await first.press("Enter")
  await expect(first).not.toHaveAttribute("aria-activedescendant", /.+/)
  await expect(inputs.nth(0)).toHaveValue("BROWSER-SONG-A")
  await first.press("Control+z")
  await expect(inputs.nth(0)).toHaveValue("")

  await page.keyboard.down("Shift")
  await first.evaluate((input) => {
    const clipboardData = new DataTransfer()
    clipboardData.setData("text", "track 1\tBrowser Regression Song A\r\ntrack 2\t\r\ntrack 3\tBrowser Regression Song C\r\n")
    input.dispatchEvent(new ClipboardEvent("paste", { clipboardData, bubbles: true, cancelable: true }))
  })
  await page.keyboard.up("Shift")
  await expect(inputs.nth(0)).toHaveValue("BROWSER-SONG-A")
  await expect(inputs.nth(1)).toHaveValue("BROWSER-SONG-B")
  await expect(inputs.nth(2)).toHaveValue("BROWSER-SONG-C")
  await first.press("Control+z")
  await expect(inputs.nth(0)).toHaveValue("")
  await expect(inputs.nth(1)).toHaveValue("BROWSER-SONG-B")
  await expect(inputs.nth(2)).toHaveValue("")
  await first.press("Control+Shift+z")
  await expect(inputs.nth(0)).toHaveValue("BROWSER-SONG-A")
  await expect(inputs.nth(2)).toHaveValue("BROWSER-SONG-C")

  await first.fill("Unselected original song")
  await first.press("Enter")
  await expect(loaded.nth(0)).toHaveValue("")
  await first.press("Escape")
  await page.getByRole("button", { name: "保存", exact: true }).click()
  await expect(loaded.nth(0)).toHaveValue("BROWSER-SONG-A")
  await page.reload()
  await expect(loaded.nth(0)).toHaveValue("BROWSER-SONG-A")
  await expect(loaded.nth(1)).toHaveValue("BROWSER-SONG-B")
  await expect(loaded.nth(2)).toHaveValue("BROWSER-SONG-C")
})
