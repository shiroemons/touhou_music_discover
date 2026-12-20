import { defineConfig } from "@playwright/test"

export default defineConfig({
  testDir: ".",
  testMatch: "*.spec.mjs",
  workers: 1,
  outputDir: "../../tmp/browser-test-results",
  use: {
    browserName: "chromium",
    viewport: { width: 1440, height: 1000 }
  }
})
