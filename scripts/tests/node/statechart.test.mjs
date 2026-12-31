import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const recordings = fileURLToPath(new URL("../statechart", import.meta.url));
const statechart = fileURLToPath(new URL("../../../skills/tla/statechart.ts", import.meta.url));

// Replays a recorded run in place of tla.
const REPLAY = `#!/bin/sh
for graph; do :; done
cp "$RECORDING/graph.dot" "$graph"
cat "$RECORDING/output.txt"
exit "$(cat "$RECORDING/status")"
`;

const drawRecording = (context, name, view = "") => {
  const folder = mkdtempSync(join(tmpdir(), "tla-statechart-"));
  context.after(() => rmSync(folder, { recursive: true }));
  writeFileSync(join(folder, "tla"), REPLAY, { mode: 0o755 });
  writeFileSync(join(folder, "view.mjs"), view);
  const run = spawnSync(
    process.execPath,
    [statechart, "Shop.swift", "--view", join(folder, "view.mjs"), "--out", folder],
    {
      encoding: "utf8",
      env: {
        ...process.env,
        PATH: `${folder}${delimiter}${process.env.PATH}`,
        RECORDING: join(recordings, name),
      },
    },
  );
  const read = (file) => readFileSync(join(folder, file), "utf8");
  return { run, read };
};

test("names Swift states and steps with a view and marks the bug path", (context) => {
  const { run, read } = drawRecording(
    context,
    "checkout",
    `export const title = "Checkout";
export const state = (checkout) => \`\${checkout.step.t}, \${checkout.charges} charges\`;
export const step = (action, before, after) => (action === "pay" ? "you pay" : action);`,
  );
  assert.equal(run.status, 0, run.stderr);
  const chart = read("chart.mmd");
  assert.match(chart, /state "editing, 0 charges" as s0/);
  assert.match(chart, /\[\*\] --> s0/);
  assert.match(chart, /s0 --> s1: you pay/);
  assert.match(chart, /class s4 breaks/);
  const report = read("report.md");
  assert.match(report, /1 rule breaks: chargesOnce\./);
  assert.match(report, /\n5\. paid, 2 charges \(/);
  assert.match(report, /- NOT COVERED by this result: code in the module that calls Checkout\.init/);
  assert.doesNotMatch(report, /Other errors/);
  const script = /<script>([^]*)<\/script>/.exec(read("chart.html"))[1];
  assert.doesNotThrow(() => new Function(script));
});

test("reports a rule that the initial state breaks", (context) => {
  const { read } = drawRecording(context, "initial-state");
  assert.match(read("report.md"), /1 rule breaks: small\.[^]*1\. a = 5 \(a = 5\)/);
  assert.match(read("chart.html"), /small breaks/);
});

test("doesn't call a run clean when Swift code traps", (context) => {
  const { read } = drawRecording(context, "trap");
  assert.match(read("report.md"), /The check failed with exit status 14\.[^]*Index out of range/);
  assert.doesNotMatch(read("chart.html"), /No error found/);
});

test("names a traced state that the repeated search doesn't reach", (context) => {
  const { read } = drawRecording(
    context,
    "retried",
    "export const state = (variables) => `count ${variables.n.toString()}`;",
  );
  assert.match(read("report.md"), /1 rule breaks: isSmall\.[^]*\n9\. count 8 \(n = 8\)/);
});

test("fails with the compiler's message when there is nothing to draw", (context) => {
  const { run } = drawRecording(context, "not-compiled");
  assert.equal(run.status, 1);
  assert.match(run.stderr, /tla found no states to draw\.[^]*cannot find 'one' in scope/);
});
