# Benchmarks

These benchmarks measure TLA+ model checking, including process startup. They exclude Swift compilation, SIL translation and theorem proving.

## Three models from tla-ts

We ran [Queue, Philosophers and Commit](https://github.com/aidenybai/tla-ts/tree/15a97a1d6121c510acdf4bb942bef34030910605/packages/tla-ts/benchmarks) from the same checkout on an Apple M4 running macOS 27.0.1. Each cell is the median of three separate processes. Runs were sequential, alternating checkers. The runner checks the exit status, generated and distinct state counts and empty queue on every run.

| Model | Workers | Distinct states | TLC | TLA-ts | TLA-swift | Swift default |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Queue | 1 | 44,044 | 0.343 s | 0.156 s | 0.027 s | 0.370 s |
| Queue | 4 | 44,044 | 0.354 s | 0.163 s | 0.025 s | 0.195 s |
| Philosophers | 1 | 128,889 | 0.977 s | 0.193 s | 0.195 s | 2.898 s |
| Philosophers | 4 | 128,889 | 0.592 s | 0.211 s | 0.069 s | 1.026 s |
| Commit | 1 | 282,251 | 4.087 s | 0.257 s | 0.532 s | 10.861 s |
| Commit | 4 | 282,251 | 1.543 s | 0.235 s | 0.201 s | 5.177 s |

The first three timings use `-noGenerateSpecTE` to disable generation of a trace exploration spec. The last column keeps Swift's default trace settings. All columns use `-fp 0 -seed 0` and the indicated worker count.

By default the CLI prepares to write a binary trace if the model fails. That rules out the typed search engine even when the model passes. Disabling trace generation lets eligible models use typed search. It also means a failure won't produce a trace exploration spec. The checker still reports a counterexample on the terminal.

| Model | Generated | Distinct |
| --- | ---: | ---: |
| Queue | 87,361 | 44,044 |
| Philosophers | 524,551 | 128,889 |
| Commit | 2,304,538 | 282,251 |

The [tla-ts README](https://github.com/aidenybai/tla-ts/blob/15a97a1d6121c510acdf4bb942bef34030910605/README.md#benchmarks) also includes seven models from the TLA+ Examples repository. This table covers only the three shipped with tla-ts.

## Reproduce the table

Use a release build of TLA-swift at `4d959db4` with the benchmark script from this checkout. We used Apple Swift 6.4.2, Node 26.13.1 with a 6 GB heap, and [TLC 1.8.0](https://github.com/tlaplus/tlaplus/releases/tag/v1.8.0) on OpenJDK 21.0.13 with a 4 GB heap and Parallel GC.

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
