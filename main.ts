// diff-speed-01-run-20261126 entry driver: the harness runs `node /bot/main.ts` (node22).
// It reads every case from /input/cases.json, answers each one alone with solve.js,
// and writes /output/answers.json: a JSON array of the answers, one per case and in
// the cases' order. Outside a container MAKEFUN_INPUT_DIR and MAKEFUN_OUTPUT_DIR
// stand in for /input and /output.
//
// This driver first tries solve.js's runRaw on the raw cases.json buffer: the
// zero-copy direct-JSON path, which answers every case from the escaped bytes
// without a JSON.parse round-trip. runRaw returns null when the buffer does not
// match the expected layout, and the driver then falls back to the stock
// behaviour (JSON.parse + run() per case), so a layout surprise costs speed,
// never correctness.

import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { setFlagsFromString } from 'node:v8';

// V8's incremental marking off, set before solve.js is imported so all of its work runs under it (the rules: the house
// baseline runs with --no-incremental-marking, and an entry may tune V8's flags too).
setFlagsFromString('--no-incremental-marking');

/** solve.js, imported by its URL (a .js module carries no types) and typed by its contract. */
const mod = (await import(new URL('./solve.js', import.meta.url).href)) as {
  run: (input: unknown) => unknown;
  runRaw?: (buf: Buffer) => string[] | null;
};

const INPUT_DIR = process.env.MAKEFUN_INPUT_DIR ?? '/input';
const OUTPUT_DIR = process.env.MAKEFUN_OUTPUT_DIR ?? '/output';

const raw = readFileSync(join(INPUT_DIR, 'cases.json'));
let answers: unknown[] | null = null;
if (typeof mod.runRaw === 'function') {
  try {
    answers = mod.runRaw(raw);
  } catch {
    answers = null;
  }
}
if (answers === null) {
  const cases = JSON.parse(raw.toString('utf8')) as { id: string; input: unknown }[];
  answers = [];
  for (const c of cases) answers.push(mod.run(c.input));
}
writeFileSync(join(OUTPUT_DIR, 'answers.json'), JSON.stringify(answers));
