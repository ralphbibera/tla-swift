# Benchmarks

This page reports the checked-in measurement of the checker's speed. The numbers come from the project's macOS measurement report, on a cyclic 3D counter spec with 195,112 distinct states and the invariant `Bounded`. The machine was a MacBook running macOS on arm64 with Swift 6.4.2.

## The measured spec

| Spec | Distinct states | Before | After FP64 table cache | After string fixes |
| --- | ---: | ---: | ---: | ---: |
| Cyclic 3D counter (`Counter3D.tla`) | 195,112 | 1.47 s | 1.06 s | 0.70 s |

The columns are progressive runs of the same spec:

- **Before**: the first run, at 1.47 s real (1.34 s user).
- **After FP64 table cache**: the per-polynomial fingerprint tables are cached once instead of rebuilt per fingerprint, at 1.06 s.
- **After string fixes**: eager string work in the solver is avoided, at 0.70 s real (0.67 s user).

The report notes that timings vary with load from other workers on the machine.

No multi-worker timing has been measured. The checker accepts `-workers`, but this page makes no speedup claim for it.

## Replay results

The same macOS report replayed recorded TLC output on three folders, limiting each to 300 contexts:

| Folder | Passed | Failed |
| --- | ---: | ---: |
| `expressions` | 274 | 26 |
| `checker` | 218 | 82 |
| `standard` | 228 | 72 |

The `expressions` count matched the Linux run, and no case passed on Linux and failed on macOS in these folders.

## What the numbers measure

Each speed number is wall time from the shell's `time` output. The report does not say whether it used a debug or release build, and it does not time a comparison against TLC. It gives the count of distinct states with the time so the same search can be compared.

## Rerun the benchmarks

The repository has no benchmark script and does not include the counter spec used above. To time a spec of your own, build the checker and time one run:

```shell
swift build -c release
/usr/bin/time -p .build/release/tla Spec.tla
```

The `real` line at the end is the wall time. For a spec with a violation the run stops early, so compare times only on specs that finish with the same state counts.

## Next step

[How TLA-swift works](/how-it-works) describes the stages the checker runs, and [TLC compatibility](/tlc-compatibility) describes how close the port is to TLC.
