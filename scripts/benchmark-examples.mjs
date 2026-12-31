import { spawnSync } from "node:child_process";
import {
  copyFileSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const [, , checkout, examples, tlaps, relation, engine = "swift"] =
  process.argv;
if (!relation || !["swift", "ts"].includes(engine))
  throw new Error(
    "Usage: node scripts/benchmark-examples.mjs <tla-ts> <Examples> <TLAPS.tla> <Relation.tla> [swift|ts]",
  );
const ts = resolve(checkout, "packages/tla-ts");
const command =
  engine === "swift"
    ? [resolve(".build/release/tla")]
    : [process.execPath, "--max-old-space-size=6144", join(ts, "dist/cli.js")];
const models = [
  ["Queue", 87361, 44044],
  ["Philosophers", 524551, 128889],
  ["Commit", 2304538, 282251],
  ["GameOfLife", 131072, 65536, "GameOfLife"],
  ["MCBakery", 3403584, 655200, "Bakery-Boulangerie", tlaps],
  ["MCLamportMutex", 2729079, 724274, "lamport_mutex"],
  ["MCbtree", 2820091, 374727, "btree", relation],
  ["EWD840", 4615557, 172286, "ewd840", tlaps],
  ["FastPaxos", 320053, 25617, "SimplifiedFastPaxos"],
  ["PaxosCommit", 16959159, 1321761, "transaction_commit"],
];

console.log("| Model | Generated | Distinct | Seconds | Peak RSS (MiB) |");
console.log("| --- | ---: | ---: | ---: | ---: |");
for (const [name, generated, distinct, folder, dependency] of models) {
  const dir = mkdtempSync(join(tmpdir(), "tla-examples-"));
  try {
    const source = folder
      ? join(examples, "specifications", folder)
      : join(ts, "benchmarks", name.toLowerCase());
    for (const file of readdirSync(source))
      if (/\.(cfg|tla)$/.test(file))
        copyFileSync(join(source, file), join(dir, file));
    if (dependency)
      copyFileSync(
        dependency,
        join(dir, dependency === tlaps ? "TLAPS.tla" : "Relation.tla"),
      );
    if (name === "EWD840") {
      const cfg = join(dir, name + ".cfg");
      const original = readFileSync(cfg, "utf8");
      if (!original.includes("N = 3")) throw new Error("Unexpected EWD840.cfg");
      writeFileSync(cfg, original.replace("N = 3", "N = 7"));
    }
    const darwin = process.platform === "darwin";
    const args = [
      darwin ? "-l" : "-v",
      ...command,
      "-noGenerateSpecTE",
      "-fp",
      "0",
      "-seed",
      "0",
      "-workers",
      "1",
      name + ".tla",
    ];
    const start = performance.now();
    const run = spawnSync("/usr/bin/time", args, {
      cwd: dir,
      encoding: "utf8",
      env: { ...process.env, LC_ALL: "C" },
    });
    const seconds = (performance.now() - start) / 1000;
    if (run.error) throw run.error;
    const rss = darwin
      ? Number(run.stderr.match(/(\d+)\s+maximum resident set size/)?.[1]) /
        1048576
      : Number(
          run.stderr.match(/Maximum resident set size \(kbytes\): (\d+)/)?.[1],
        ) / 1024;
    const counts = run.stdout.match(
      /^(\d+) states generated, (\d+) distinct states found, 0 states left on queue\.$/m,
    );
    if (
      run.status !== 0 ||
      !(rss > 0) ||
      Number(counts?.[1]) !== generated ||
      Number(counts?.[2]) !== distinct
    )
      throw new Error(
        `${name} expected ${generated} generated and ${distinct} distinct states\n${run.stdout}\n${run.stderr}`,
      );
    console.log(
      `| ${name} | ${generated} | ${distinct} | ${seconds.toFixed(3)} | ${rss.toFixed(1)} |`,
    );
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}
