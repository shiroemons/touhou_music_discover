const MAX_DESCRIBED_TERMS = 3

let termSequence = 0

function nextTermId() {
  termSequence += 1
  return `original-song-term-${termSequence}`
}

export function buildPendingOriginalSongTerm(query) {
  return { id: nextTermId(), query, state: "pending", options: [], editable: false }
}

// 1つの貼り付けから未確定の語が複数残ることがある。先頭が元の ID を引き継ぐので、
// 再試行や修正のあとも同じ語として扱える。
export function originalSongTermOutcome(term, resolutions) {
  const options = []
  const unresolved = []

  resolutions.forEach((resolution) => {
    const candidates = resolution.options || []
    if (candidates.length === 1) {
      options.push(candidates[0])
      return
    }

    const missing = candidates.length === 0
    unresolved.push({
      id: unresolved.length === 0 ? term.id : nextTermId(),
      query: resolution.query,
      state: missing ? "missing" : "ambiguous",
      options: candidates,
      editable: term.editable || missing
    })
  })

  return { options, unresolved }
}

export function failedOriginalSongTermOutcome(term) {
  return { options: [], unresolved: [{ ...term, state: "failed", options: [] }] }
}

export function settleOriginalSongTerm(selection, termId, outcome) {
  if (!selection.unresolved.some((term) => term.id === termId)) return selection

  return {
    options: outcome.options.reduce(addOriginalSongOption, selection.options),
    unresolved: selection.unresolved.flatMap((term) => (term.id === termId ? outcome.unresolved : [term]))
  }
}

export function addOriginalSongOption(options, option) {
  if (!option?.value || options.some((selectedOption) => selectedOption.value === option.value)) return options

  return [...options, option]
}

export function originalSongTermText(term) {
  return term.query.replace(/\s*\n\s*/g, " / ")
}

export function describeOriginalSongTerms(terms) {
  const described = terms.slice(0, MAX_DESCRIBED_TERMS).map((term) => `『${originalSongTermText(term)}』`).join("")
  const restCount = terms.length - MAX_DESCRIBED_TERMS

  return restCount > 0 ? `${described}ほか${restCount}件` : described
}

export function sameOriginalSongTerms(left, right) {
  if (left.length !== right.length) return false

  return left.every((term, index) => (
    term.id === right[index].id && term.state === right[index].state && term.query === right[index].query
  ))
}
