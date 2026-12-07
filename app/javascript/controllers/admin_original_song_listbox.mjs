const MAX_HEIGHT = 320
// 画面に固定した見出しと保存ボタンの後ろに候補が隠れないように空ける高さ。
const COVERED_ABOVE = 140
const COVERED_BELOW = 72

export function originalSongListboxPlacement({ top, bottom }, viewportHeight) {
  const above = top - COVERED_ABOVE
  const below = viewportHeight - bottom - COVERED_BELOW
  const side = below >= MAX_HEIGHT || below >= above ? "below" : "above"

  return { side, height: Math.max(160, Math.min(MAX_HEIGHT, side === "below" ? below : above)) }
}
