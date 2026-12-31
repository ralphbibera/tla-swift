import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const [, , checkout, jar] = process.argv;
if (!checkout || !jar)
  throw new Error(
    "Usage: node scripts/benchmark.mjs <tla-ts checkout> <tla2tools.jar>",
  );
const ts = resolve(checkout, "packages/tla-ts");
const swift = resolve(".build/release/tla");
const models = [
  ["Queue", 87361, 44044],
  ["Philosophers", 524551, 128889],
  ["Commit", 2304538, 282251],
];

function measure(command, cwd, generated, distinct) {
  const start = performance.now();
  const run = spawnSync(command[0], command.slice(1), {
    cwd,
    encoding: "utf8",
  });
  const seconds = (performance.now() - start) / 1000;
  if (run.error) throw run.error;
  const output = run.stdout + run.stderr;
  const counts = [
    ...output.matchAll(
      /(\d+) states generated, (\d+) distinct states found, 0 states left on queue/g,
    ),
  ].at(-1);
  if (
    run.status !== 0 ||
    Number(counts?.[1]) !== generated ||
    Number(counts?.[2]) !== distinct
  ) {
    throw new Error(
      `${command.join(" ")} expected ${generated} generated and ${distinct} distinct states\n${output}`,
    );
  }
  return seconds;
}

console.log(
  "| Model | Workers | Distinct states | TLC | TLA-ts | TLA-swift | Swift default |",
);
console.log("| --- | ---: | ---: | ---: | ---: | ---: | ---: |");
for (const [name, generated, distinct] of models) {
  const cwd = join(ts, "benchmarks", name.toLowerCase());
  for (const workers of ["1", "4"]) {
    const args = ["-fp", "0", "-seed", "0", "-workers", workers, name + ".tla"];
    const search = ["-noGenerateSpecTE", ...args];
    const times = [[], [], [], []];
    for (let i = 0; i < 3; i++) {
      const dir = mkdtempSync(join(tmpdir(), "tla-bench-"));
      try {
        const commands = [
          [
            "java",
            "-XX:+UseParallelGC",
            "-Xmx4g",
            "-Djava.io.tmpdir=" + dir,
            "-cp",
            resolve(jar),
            "tlc2.TLC",
            "-metadir",
            dir,
            ...search,
          ],
          [
            process.execPath,
            "--max-old-space-size=6144",
            join(ts, "dist/cli.js"),
            ...search,
          ],
          [swift, ...search],
          [swift, ...args],
        ];
        commands.forEach((cmd, index) =>
          times[index].push(measure(cmd, cwd, generated, distinct)),
        );
      } finally {
        rmSync(dir, { recursive: true, force: true });
      }
    }
    const medians = times.map(
      (samples) => samples.sort((a, b) => a - b)[1].toFixed(3) + " s",
    );
    console.log(
      `| ${name} | ${workers} | ${distinct.toLocaleString("en-US")} | ${medians.join(" | ")} |`,
    );
  }
}
