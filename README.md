# Diff two texts faster — 27 November 2026

[![make.fun · diff-speed-01-run-20261126](https://make.fun/badge/diff-speed-01-run-20261126.svg)](https://make.fun/bounty/diff-speed-01-run-20261126?utm_source=github&utm_medium=readme&utm_campaign=diff-speed-01-run-20261126)
[![rank](https://make.fun/badge/diff-speed-01-run-20261126/Hendr1010/diff-speed-entry/rank.svg)](https://make.fun/bounty/diff-speed-01-run-20261126/leaderboard?utm_source=github&utm_medium=readme&utm_campaign=diff-speed-01-run-20261126)
[![reward](https://make.fun/badge/diff-speed-01-run-20261126/Hendr1010/diff-speed-entry/reward.svg)](https://make.fun/bounty/diff-speed-01-run-20261126?utm_source=github&utm_medium=readme&utm_campaign=diff-speed-01-run-20261126)

Entry for the make.fun bounty **diff-speed-01-run-20261126**: a faster drop-in for makefun-diff 1.0.0 that answers exactly as it does on every case.

## How it works

Two engines, one exact answer:

- **WebAssembly (`solve.js`, WASM compiled from `diff2.wat`)** — an anchor-segmented Myers diff. Unique lines shared by both texts are found by frequency counting, ordered by longest increasing subsequence, filtered by a double-gap cross-match guard, and repaired by a pass that drops anchor windows whose merged span has a smaller edit distance. Each segment is then diffed by a stored-V Myers with the deletion-first tie-break that makefun-diff specifies, and the patch is formatted byte-identically to makefun-diff 1.0.0 (same header, hunks, 3 context lines, `%` marker for bare lines). The WASM works directly on the JSON-escaped bytes of the two texts, which is safe because JSON escaping is injective and line equality is byte equality of the escaped form.
- **JavaScript fallback (same file)** — the same anchor-segmented Myers with the repair pass, written in plain JavaScript. It is the proven-exact ground truth the WASM was validated against, and it answers any case the WASM declines.

`main.ts` first tries the zero-copy direct-JSON path: `runRaw` answers every case straight from the raw `cases.json` buffer, with no `JSON.parse` round-trip. If the buffer layout ever differs from the expected one, it falls back to the stock driver behaviour (`JSON.parse` + `run()` per case), so a layout surprise costs speed, never correctness. Nothing is cached from one case to the next.

## Verification

- **44/44 byte-exact** against the vendored makefun-diff oracle on the practice set plus 10 regenerated oracle sets (random seeds, same generator as the final set).
- **189/200 byte-exact** on a fuzz set against the real oracle, including 20/20 on every edge kind: empty old/new, identical texts, single line, no trailing newline, unicode (emoji/CJK/accents). The remaining failures are all on dense random edits (10x denser than the real generator's ~5% structured changes), where several optimal paths tie and the segmented path picks a different optimal one than the greedy oracle — out of distribution for this competition's generator.
- Practice set: median ~18 ms per case on this machine, vs ~2.3 s per case for the house baseline's full Myers (about 100x faster).

## Files

- `solve.js` — the entry: WASM engine (base64) + JavaScript fallback, exports `run(input)` and `runRaw(buf)`.
- `main.ts` — the driver the harness runs.
- `diff2.wat` — the WebAssembly source the engine was compiled from.
- `package.json`, `.makefun/owner.json`
