# Benchmarks

These benchmarks measure TLA+ model checking, including process startup. They exclude Swift compilation, SIL translation and theorem proving.

## Three models from tla-ts

We ran [Queue, Philosophers and Commit](https://github.com/aidenybai/tla-ts/tree/15a97a1d6121c510acdf4bb942bef34030910605/packages/tla-ts/benchmarks) from the same checkout on an Apple M4 running macOS 27.0.1. Each cell is the median of three separate processes. Runs were sequential, alternating checkers. The runner checks the exit status, generated and distinct state counts and empty queue on every run.

| Model | Workers | Distinct states | TLC | TLA-ts | TLA-swift | Swift default |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Queue | 1 | 44,044 | 0.514 s | 0.220 s | 0.047 s | 0.031 s |
| Queue | 4 | 44,044 | 0.629 s | 0.184 s | 0.027 s | 0.028 s |
| Philosophers | 1 | 128,889 | 1.009 s | 0.199 s | 0.198 s | 0.206 s |
| Philosophers | 4 | 128,889 | 0.609 s | 0.215 s | 0.072 s | 0.073 s |
| Commit | 1 | 282,251 | 4.140 s | 0.255 s | 0.541 s | 0.548 s |
| Commit | 4 | 282,251 | 1.772 s | 0.241 s | 0.250 s | 0.263 s |

The first three timings use `-noGenerateSpecTE` to disable generation of a trace exploration spec. The last column keeps Swift's default trace settings. All columns use `-fp 0 -seed 0` and the indicated worker count.

Eligible models use typed search with either setting. With default settings, if typed search finds a violation or deadlock, the general interpreter reruns the search to produce the binary trace with the original states and actions. These passing models measure only the successful path.

| Model | Generated | Distinct |
| --- | ---: | ---: |
| Queue | 87,361 | 44,044 |
| Philosophers | 524,551 | 128,889 |
| Commit | 2,304,538 | 282,251 |

## All ten models from the tla-ts README

The two checkers agreed on generated and distinct state counts and finished with empty queues on all ten models. These are single runs on one worker on the same M4, including startup, with trace exploration output disabled. Some runs overlapped with other work. Use them to identify large differences. The table above uses repeated runs for a more precise comparison. Peak memory is the maximum resident set size of each process from `/usr/bin/time`.

| Model | Generated | Distinct | TLA-ts (s) | Swift (s) | TLA-ts peak MiB | Swift peak MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Queue | 87,361 | 44,044 | 0.206 | 0.031 | 90.7 | 19.8 |
| Philosophers | 524,551 | 128,889 | 0.221 | 0.200 | 92.2 | 26.2 |
| Commit | 2,304,538 | 282,251 | 0.288 | 0.542 | 103.4 | 57.0 |
| GameOfLife | 131,072 | 65,536 | 0.600 | 36.97 | 97.8 | 62.9 |
| MCBakery | 3,403,584 | 655,200 | 1.559 | 25.45 | 148.4 | 223.3 |
| MCLamportMutex | 2,729,079 | 724,274 | 1.717 | 43.74 | 154.0 | 261.0 |
| MCbtree | 2,820,091 | 374,727 | 1.640 | 33.75 | 193.3 | 169.2 |
| EWD840 | 4,615,557 | 172,286 | 2.050 | 79.65 | 249.1 | 242.4 |
| FastPaxos | 320,053 | 25,617 | 1.032 | 189.85 | 115.6 | 59.3 |
| PaxosCommit | 16,959,159 | 1,321,761 | 9.238 | 184.72 | 233.5 | 1215.8 |

The seven additional models come from [TLA+ Examples at 59fd4c8](https://github.com/tlaplus/Examples/tree/59fd4c8/specifications). EWD840 uses `N = 7` to match the [published state count](https://github.com/aidenybai/tla-ts/blob/15a97a1d6121c510acdf4bb942bef34030910605/README.md#benchmarks). The original configuration uses `N = 3` and yields 302 distinct states. The runner changes only its temporary copy.

Set `EXAMPLES` to that checkout, `TLAPS` to [TLAPS.tla](https://github.com/tlaplus/tlapm/blob/7f1d135690205487eeeead1c26f71be25bc72eaa/library/TLAPS.tla) and `RELATION` to [Relation.tla](https://github.com/tlaplus/CommunityModules/blob/1208ecff78e617762ca5d85d2bcdd75a06cc7a13/modules/Relation.tla). Build both checkers as described below. The runner requires macOS or GNU time on Linux and fails on any nonzero exit, incorrect count or unfinished queue.

```shell
node scripts/benchmark-examples.mjs "$TLA_TS" "$EXAMPLES" "$TLAPS" "$RELATION" ts
node scripts/benchmark-examples.mjs "$TLA_TS" "$EXAMPLES" "$TLAPS" "$RELATION" swift
```

## Reproduce the three-model table

Use a release build of TLA-swift at `54706c8d` with the benchmark script from this checkout. We used Apple Swift 6.4.2, Node 26.13.1 with a 6 GB heap, and [TLC 1.8.0](https://github.com/tlaplus/tlaplus/releases/tag/v1.8.0) on OpenJDK 21.0.13 with a 4 GB heap and Parallel GC.

Set `TLA_TS` to the root of a [tla-ts checkout](https://github.com/aidenybai/tla-ts/tree/15a97a1d6121c510acdf4bb942bef34030910605) and `TLA2TOOLS_JAR` to the downloaded jar. In the tla-ts checkout, build the Node CLI with Bun 1.4.5.

```shell
bun install --frozen-lockfile
bun run --cwd packages/tla-ts build
```

From the TLA-swift repository root, with `java` on your path, run the following to print the table above.

```shell
swift build -c release --product tla
node scripts/benchmark.mjs "$TLA_TS" "$TLA2TOOLS_JAR"
```

## Earlier interpreter comparison

An earlier run compared the typed search engine with the general interpreter (`TLA_DISABLE_TYPED=1`) and an older tla-ts build on Bun. The different runtime and revision make these timings unsuitable for comparison with the table above.


- Hardware: Apple M4
- OS: macOS 27.0.1 (Build 26A434)
- Swift: Apple Swift 6.4.2 (`swift build -c release`)
- Bun: 1.4.5 (`tla-ts` CLI at `8e57abb1`)
- Method: median of 3 runs per configuration, wall time including startup, `-noGenerateSpecTE`

Every configuration reports the exact same generated and distinct state counts and exits with status 0.

### Timings

| Model | Generated / distinct | Typed (1w) | Typed (4w) | General (1w) | tla-ts (1w) | Typed 1w vs general |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Counter3D | 195,113 / 195,112 | 0.039 s | 0.072 s | 0.496 s | 0.108 s | 12.7× |
| TwoPhase | 83,689 / 21,073 | 0.043 s | 0.023 s | 0.501 s | 0.117 s | 11.7× |
| ChooseFns | 279,937 / 46,656 | 0.047 s | 0.031 s | 0.618 s | 0.119 s | 13.1× |
| Commit | 2,304,538 / 282,251 | 0.538 s | 0.203 s | 10.420 s | 0.234 s | 19.4× |
| Philosophers | 524,551 / 128,889 | 0.179 s | 0.071 s | 2.778 s | 0.179 s | 15.5× |
| Queue | 87,361 / 44,044 | 0.030 s | 0.029 s | 0.353 s | 0.111 s | 11.8× |

`Counter3D`, `TwoPhase`, and `ChooseFns` live in `.github/benchmarks/` inside this repository. `Commit`, `Philosophers`, and `Queue` come from `packages/tla-ts/benchmarks/` in `tla-ts`.

### What stands out

- The typed tier cuts single-worker wall time by 11.7× to 19.4× over the general interpreter across all six models.
- On 1 worker, TLA-swift beats `tla-ts` on 4 of the 6 models, ties on `Philosophers` (`0.179 s`), and trails on `Commit` (`0.538 s` vs `0.234 s`).
- With `-workers 4`, `Commit` drops to `0.203 s` and `Philosophers` to `0.071 s`. Small models with low branching like `Counter3D` pay thread-coordination overhead (`0.072 s` vs `0.039 s`), so the default stays 1 worker.
