# Benchmarks

This page reports release wall-clock timings comparing TLA-swift's default unboxed typed tier (1 worker and 4 workers), its general interpreter tier (`TLA_DISABLE_TYPED=1`), and `tla-ts` (Bun 1.4.5, 1 worker).

## Environment

- Hardware: Apple M4
- OS: macOS 27.0.1 (Build 26A434)
- Swift: Apple Swift 6.4.2 (`swift build -c release`)
- Bun: 1.4.5 (`tla-ts` CLI at `8e57abb1`)
- Method: median of 3 runs per configuration, wall time including startup, `-noGenerateSpecTE`

Every configuration reports the exact same generated and distinct state counts and exits with status 0.

## Timings

| Model | Generated / distinct | Typed (1w) | Typed (4w) | General (1w) | tla-ts (1w) | Typed 1w vs general |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Counter3D | 195,113 / 195,112 | 0.039 s | 0.072 s | 0.496 s | 0.108 s | 12.7× |
| TwoPhase | 83,689 / 21,073 | 0.043 s | 0.023 s | 0.501 s | 0.117 s | 11.7× |
| ChooseFns | 279,937 / 46,656 | 0.047 s | 0.031 s | 0.618 s | 0.119 s | 13.1× |
| Commit | 2,304,538 / 282,251 | 0.538 s | 0.203 s | 10.420 s | 0.234 s | 19.4× |
| Philosophers | 524,551 / 128,889 | 0.179 s | 0.071 s | 2.778 s | 0.179 s | 15.5× |
| Queue | 87,361 / 44,044 | 0.030 s | 0.029 s | 0.353 s | 0.111 s | 11.8× |

`Counter3D`, `TwoPhase`, and `ChooseFns` live in `.github/benchmarks/` inside this repository. `Commit`, `Philosophers`, and `Queue` come from `packages/tla-ts/benchmarks/` in `tla-ts`.

## What stands out

- The typed tier cuts single-worker wall time by 11.7× to 19.4× over the general interpreter across all six models.
- On 1 worker, TLA-swift beats `tla-ts` on 4 of the 6 models, ties on `Philosophers` (`0.179 s`), and trails on `Commit` (`0.538 s` vs `0.234 s`).
- With `-workers 4`, `Commit` drops to `0.203 s` and `Philosophers` to `0.071 s`. Small models with low branching like `Counter3D` pay thread-coordination overhead (`0.072 s` vs `0.039 s`), so the default stays 1 worker.

## Rerun the benchmarks

Build in release mode and time any bundled model in `.github/benchmarks/`:

```shell
swift build -c release
/usr/bin/time -p .build/release/tla -noGenerateSpecTE -config .github/benchmarks/TwoPhase.cfg .github/benchmarks/TwoPhase.tla
```

Pass `-workers 4` to test parallel search, or set `TLA_DISABLE_TYPED=1` to measure the general interpreter tier. The `real` line at the end is wall time.

## Next step

[How TLA-swift works](/how-it-works) describes the stages the checker runs, and [TLC compatibility](/tlc-compatibility) describes how close the port is to TLC.
