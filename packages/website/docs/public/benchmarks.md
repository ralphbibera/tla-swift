# Benchmarks

This page reports the timings and conformance results measured in the TLAS-25 report. All times are wall time, median of five runs, release build, single worker, on a 4-vCPU (2 physical core) Linux cloud box.

## Commits measured

The timings cover these commits on main:

- `c37bd69` `perf(evaluation): evaluate pure integer and boolean expressions through compiled fast nodes`
- `e3a837d` `perf(evaluation): resolve parameterless definitions in the fast path`
- `dabea34` `perf(evaluation): bind operator parameters to fast-path slots`
- `6dfbc45` `perf(evaluation): hold the session per search and drop per-value locks`
- `ab07928` `perf(checker): solve linear pure next-state relations with compiled branches`

## Timings

| Model | Generated / distinct | Baseline `41b7e0d` | After session/locks | After compiled Next | TLC | tla-ts |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Counter3D | 195,113 / 195,112 | 8.204 s | 0.980 s | 0.546 s | 0.691 s | 0.284 s |
| TwoPhase | 83,689 / 21,073 | 9.075 s | 1.794 s | 1.839 s | 0.954 s | 0.351 s |
| ChooseFns | 279,937 / 46,656 | 10.913 s | 2.524 s | 2.382 s | 0.901 s | 0.329 s |
| InlineMC | 750,020 / 36,990 | 17.531 s | | 3.5–3.65 s | 1.373 s | 0.323 s |

The intermediate measurements in the report also list a first baseline of 8.204 s for Counter3D and a final 0.546 s after the compiled next-state solver. Only the measured numbers above are published here.

## Conformance

With `TLA_VERIFY_FAST=1` enabled, the report recorded:

| Corpus | Passed / reported |
| --- | ---: |
| checker | 300 / 300 |
| expressions | 299 / 1 |
| standard | 300 / 300 |
| generated/state_space | 3945 / 55 |
| temporal | 765 / 108 |

The single expressions failure is the pre-existing `nat_with_string_set_incomparable` case.

## What the numbers measure

Each timing is wall-clock time from a release build on the Linux cloud box with a single worker. The report gives the count of generated and distinct states with each time so the same search can be compared.

## Rerun the benchmarks

The repository has no benchmark script and does not include the models used above. To time a spec of your own, build the checker in release mode and time one run:

```shell
swift build -c release
/usr/bin/time -p .build/release/tla Spec.tla
```

The `real` line at the end is the wall time. For a spec with a violation the run stops early, so compare times only on specs that finish with the same state counts.

## Next step

[How TLA-swift works](/how-it-works) describes the stages the checker runs, and [TLC compatibility](/tlc-compatibility) describes how close the port is to TLC.
