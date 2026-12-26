# Run TLA-swift in continuous integration

The `tla` command exits with a nonzero status when a run fails, which fails a continuous integration (CI) job. This page lists the exit statuses and gives a minimal GitHub Actions job.

## Exit statuses

A run that finds no violation exits with status 0. Every failure has its own status:

| Status | Meaning |
| --- | --- |
| 0 | The run finished and found no violation |
| 1 | The command line was wrong, such as an unknown option or no input file |
| 11 | A deadlock was reached in a TLA+ module |
| 12 | An invariant returned `false` |
| 13 | A temporal property was violated |
| 75 | The configuration has no next-state action |
| 150 | A TLA+ module could not be read or had semantic errors |
| 151 | A TLA+ configuration could not be read |
| 255 | A Swift source error, or an evaluation error during the search |

You can see a status in a shell with `$?`. Save a guarded counter as `counter.swift`:

```swift
// counter.swift
var count: Int = 0
func increment() {
  if count >= 2 { return }
  count += 1
}
```

Run `.build/debug/tla counter.swift`. It exits with status 0:

```text
Model checking completed. No error has been found.
3 states generated, 3 distinct states found, 0 states left on queue.
```

Save an unguarded counter with an invariant as `broken.swift`:

```swift
// broken.swift
var count: Int = 0
func increment() {
  count += 1
}
/// @always
func small() -> Bool { return count < 3 }
```

Running `.build/debug/tla broken.swift` exits with status 12:

```text
Error: Invariant small is violated.
4 states generated, 4 distinct states found, 0 states left on queue.
```

[CLI reference](/cli) has the full list of statuses.

## Check several files in one command

The `tla` command takes one input file. Passing a second file does not run a second check, and there is no glob expansion. Run a shell loop to check a folder:

```shell
for f in models/*.swift; do
  .build/debug/tla -noGenerateSpecTE "$f" || exit $?
done
```

A failing file stops the loop with its status; in the example above the loop exits 12 on `models/broken.swift`. Pass `-noGenerateSpecTE` to keep a failing run from writing a trace exploration spec next to the Swift file.

There is no `-github` annotation mode: the option is accepted but prints no `::error` line.

## A GitHub Actions job

This job builds the package with Swift 6.0.3 and checks every Swift model in `models/`:

```yaml
name: verify
on: [push, pull_request]

jobs:
  tla:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: swift-actions/setup-swift@v2
        with:
          swift-version: "6.0.3"
      - run: swift build
      - run: |
          for f in models/*.swift; do
            .build/debug/tla -noGenerateSpecTE "$f" || exit $?
          done
```

The last step uses the loop from the section above. Its nonzero status fails the job, and the trace is in the job log.

If the job also checks TLA+ specs, keep `-noGenerateSpecTE` for those runs too: a failing TLA+ spec otherwise writes its trace to two `_TTrace_` files next to the spec.

## Compare a pull request with its base

The project has no GitHub Action that checks a pull request against its base or comments with new failures. Run the job above on pull requests if you need that check in CI.

## Keep runs short

TLA-swift chooses action parameters and uninitialized state variables from a finite list: `Int` from `-3..3`, `Bool` from `BOOLEAN`, and `String` from three strings. A state variable with an initial value is not limited to that list, so an unguarded counter runs without end. If a model's run doesn't finish, add a guard that bounds its state before you add it to the job.

## Next step

Decide which files the job checks. [Limits](/limits) lists what the Swift translator and the TLA+ checker do not support yet.
