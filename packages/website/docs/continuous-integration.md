# Run TLA-swift in continuous integration

The `tla` command exits with a nonzero status when a run fails, which fails a continuous integration (CI) job. This page lists the exit statuses and gives a minimal GitHub Actions job.

## Exit statuses

A run that finds no violation exits with status 0. Every failure has its own status:

| Status | Meaning |
| --- | --- |
| 0 | The run finished and found no violation |
| 1 | The command line was wrong, such as an unknown option or no input file |
| 10 | An assumption, postcondition, or periodic check failed |
| 11 | A deadlock was reached in a TLA+ module |
| 12 | An invariant or safety property returned `false` |
| 13 | A liveness (temporal) property was violated |
| 14 | An `Assert` failed |
| 75 | Spec evaluation failure (for example, the configuration has no next-state action) |
| 76 | Safety evaluation failure (error evaluating an invariant or safety property) |
| 77 | Liveness evaluation failure (error evaluating a temporal property) |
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

Pass more than one Swift file, or a quoted glob, when they belong to one model. TLA-swift expands the glob itself and compiles the Swift inputs as one module: the first `[name].tla.swift` input names the module, or the first input when none has that suffix. A model file can call functions in its helper files without an import:

```shell
.build/debug/tla "models/*.swift"
```

With several TLA+ files, TLA-swift checks each file in sorted order and prints a `Checking <file> with <stem>.cfg` line before each one. The command checks every TLA+ file even after one fails, then exits with the first status that isn't 0. Pass `-noGenerateSpecTE` to keep a failing run from writing a trace exploration spec next to a TLA+ spec.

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

## Use the GitHub Action

On supported release platforms (Linux x86_64, Linux arm64, and macOS arm64), you can install the verified release binary and check your files without compiling TLA-swift from source:

```yaml
name: verify
on: [push, pull_request]

jobs:
  tla:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: ralphbibera/tla-swift@v0.1.0
        with:
          specs: '"models/*.swift"'
```

Pass `args` (such as `-workers 2`) or `version` (to pin a release tag) when needed. The action verifies the archive against `SHA256SUMS`, runs `tla -noGenerateSpecTE -github`, posts the output to the job summary, and exits with `tla`'s exit status.

## Keep runs short

TLA-swift chooses action parameters and uninitialized state variables from a finite list: `Int` from `-3..3`, `Bool` from `BOOLEAN`, and `String` from three strings. A state variable with an initial value is not limited to that list, so an unguarded counter runs without end. If a model's run doesn't finish, add a guard that bounds its state before you add it to the job.

## Next step

Decide which files the job checks. [Limits](/limits) lists what the Swift translator and the TLA+ checker do not support yet.
