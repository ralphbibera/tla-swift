# Compatibility with TLC and tlapm

TLA-swift is a Swift port of tla-ts, which ports TLC, SANY and tlapm. It aims for the same results and output as those tools, but it is still in progress and does not match them in every case. This page lists what matches today, the known gaps, and how the project measures the match.

## What matches

`tla` reads the same `Spec.cfg` and takes TLC's command-line options. It prints TLC's messages, such as this line from a passing Swift model:

```text
4 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

It also prints TLC-style traces and statuses, including `Error: Invariant ... is violated.` and the `distinct states found` summary. SANY's parse and semantic errors appear in SANY's format, as [Errors](/errors) shows.

`tla tlapm Module.tla` runs TLA-swift's in-process port of the tlapm proof manager on the module and its options. Its output follows tlapm's text.

## Known gaps

The checker is not complete TLC parity. These gaps are the ones described in the README and `packages/website/docs/limits.md`, and the ones the conformance run below exposes:

- Some recorded TLC cases still differ or fail.
- Liveness checking is partial. `PROPERTY` entries and temporal doc tags run through a narrower checker than TLC's, and `-dfid` does not support liveness properties.
- The CLI is partial. Many TLC options are accepted for compatibility but ignored. Only the options in the [CLI reference](/cli) are known to change how a check runs.
- The checker runs one process with an in-memory state set. Checkpointing, disk-backed state queues and JSON output are not implemented.
- Module lookup reads sibling `.tla` files and the bundled modules; there is no module search path option.
- Swift source support is a deliberately small subset with its own limits, listed in [Limits](/limits).
- Proof checking runs an in-process prover and the backends it finds on `PATH`; it does not need an installed `tlapm`. `tla tlapm File.swift` translates the Swift file and proves its invariants, treating `Int` as unbounded so it does not cover integer overflow.

Any other difference from the reference tool is a bug to fix.

## Where TLA-swift differs on purpose

The project follows tla-ts's rule: match the reference tool and never copy its bugs. A place that deviates on purpose carries a one-line comment in the source starting with `// Deviation from <tool>:`. The source currently has one:

```swift
// Deviation from TLC: it writes a dump of any length, but Node's writeSync refuses a longer buffer.
```

## Kinds of deviation

The kinds are the same as in tla-ts:

| Kind | What the reference does | What TLA-swift does |
| --- | --- | --- |
| Crash | Leaks a Java exception | Reports an error or evaluates the expression |
| Wrong answer | Returns the wrong value | Computes the correct value |
| Wrong parse | Rejects a valid module | Reads it as the grammar does |
| Unsound proof rule | Proves a false obligation | Uses the sound rule |
| Resource exhaustion | Runs out of memory | Avoids the allocation |

The one comment in this tree is a dump-size cap that follows tla-ts's Node limitation rather than an added deviation from TLC.

## How the match is measured

The repository holds a conformance tool that replays recorded TLC output from tla-ts. Its input is the tla-ts conformance corpus; the four fixtures under `packages/conformance/test/tlc` are only a smoke subset. From the repository root, after `swift build`:

```shell
.build/debug/conformance --timeout 3 --limit 100 \
  /path/to/tla-ts/packages/conformance/test/tlc/expressions
```

Each context is one recorded check, and `--limit` counts contexts. On the current build this sample reported:

| Folder | Contexts run | Passed | Failed |
| --- | ---: | ---: | ---: |
| `expressions` | 100 | 100 | 0 |
| `errors` | 50 | 50 | 0 |
| `standard` | 50 | 50 | 0 |
| `modules` | 50 | 50 | 0 |
| `config` | 50 | 50 | 0 |
| `temporal` | 50 | 50 | 0 |

These are samples, not a full score. The tool prints the first differing line or exit code for each failure.

There is no tlapm or npm-package suite in this repository. Proof parity is measured by the tlapm recordings, whose known failures are listed in `packages/conformance/tlapm-baseline.txt`.

## Next step

Run your own spec with both tools and compare the `distinct states found` line. [Checking TLA+ files](/checking-tla) shows the command, and [Contributing](/contributing) shows how to run the conformance tool yourself.
