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

Pass more than one file, or a quoted glob. TLA-swift expands the glob itself, checks each file in sorted order, and prints a `Checking <file>` line before each file when there is more than one:

```shell
.build/debug/tla "*.swift"
```

The output has one section per file:

```text
Checking broken.swift
Error: Invariant small is violated.
Checking counter.swift
Model checking completed. No error has been found.
```

The command checks every file even after one fails, then exits with the first status that isn't 0. In the example above the exit status is 12 from `broken.swift`, even though `counter.swift` runs after it and passes. Pass `-noGenerateSpecTE` to keep a failing run from writing a trace exploration spec next to a TLA+ spec.

## GitHub Actions annotations

Pass `-github` to print a GitHub Actions error annotation for each file that fails. The annotation uses the same format as TLA-ts and points at the file path relative to the working directory:

```shell
.build/debug/tla -github broken.swift
```

The run exits with status 12 and prints:

```text
::error file=broken.swift,title=tla-swift::tla-swift stops with exit status 12. The job log has its output.
```

A run that passes prints no annotation.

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
      - run: .build/debug/tla -noGenerateSpecTE -github "models/*.swift"
```

The last step checks all the models in sorted order and exits with the first failing status, which fails the job. Each failure gets an annotation on the pull request, and the trace is in the job log.

If the job also checks TLA+ specs, keep `-noGenerateSpecTE` for those runs too: a failing TLA+ spec otherwise writes its trace to two `_TTrace_` files next to the spec.

## Compare a pull request with its base

The project has no GitHub Action that checks a pull request against its base or comments with new failures. Run the job above on pull requests if you need that check in CI.

## Keep runs short

TLA-swift chooses action parameters and uninitialized state variables from a finite list: `Int` from `-3..3`, `Bool` from `BOOLEAN`, and `String` from three strings. A state variable with an initial value is not limited to that list, so an unguarded counter runs without end. If a model's run doesn't finish, add a guard that bounds its state before you add it to the job.

## Next step

Decide which files the job checks. [Limits](/limits) lists what the Swift translator and the TLA+ checker do not support yet.
