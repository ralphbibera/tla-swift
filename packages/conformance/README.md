# Recorded TLC replay

From the repository root, build `tla`, then run:

```sh
swift run conformance
swift run conformance --tla .build/release/tla --filter actions --limit 10
swift run conformance --timeout 5 /path/to/conformance/test/tlc/expressions
```

The default input is `packages/conformance/test/tlc`. Its fixtures are unchanged
`tla-ts` recordings (see the root `LICENSE`). They are a smoke subset, not a full
compatibility benchmark. Pass files or directories
to replay additional trusted fixtures. `--filter` matches a path substring;
`--limit` counts contexts, not files. `--list FILE` keeps only fixtures whose
path ends with a line in FILE. `--shard I/N` keeps every Nth context after
sorting paths, so an N-way run covers every context once. The default timeout
is 30 seconds per run. `--reverse` reverses the selected TLC contexts after
sharding and limiting.

By default each case starts a new checker process. With `--reuse-workers`,
each job handles one TLC case at a time in a dedicated checker process.
The runner replaces the process after a crash, timeout, early exit, or 128
completed cases. Use a matching build of `tla` with this option. Proof replays
always start fresh processes.

Each context runs in a fresh temporary directory with the recording removed,
the header retained for source positions, and a generated `.cfg`. The runner
compares the process exit and normalized `-tool` stdout to the recorded context
or its `all` fallback. Missing transcripts mean empty output after normalization,
except for `exit-only` fixtures. Expression contexts omit model statistics.
Failures print the first differing line or exit code. Exit status is 0 for
success, 1 for failed cases, and 2 for setup errors or an empty selection.

With `--compare-tla PATH`, the runner replays each TLC transcript that differs
from its recording with a second checker, such as `packages/tla-ts/dist/cli.js`
of a built tla-ts. It prints `SHARED` instead of `FAIL` when both checkers write
the same bytes. A `SHARED` case still counts as failed. A wrong exit code, a
wrong output file and a fixture with a `correct:` block are always a `FAIL`.

## Corrections

`corrections` holds a `correct:` block for each tla-ts recording that shows a bug of TLC or tlapm and has no such block upstream. This script inserts them into the fixtures of a tla-ts checkout, and stops at a fixture that already has one:

```sh
packages/conformance/scripts/apply-corrections.sh /path/to/tla-ts/packages/conformance/test
```

## Fixture format

The reader supports the corpus's simple indented metadata, lists, literal
blocks and scalar recordings, not arbitrary YAML. Tests with recorded output
files report a failure; auxiliary modules without fixture headers are ignored.
No Java, Node or network access is needed.

## Open-source Swift packages

`swift-packages/packages.json` lists a file from each of several open-source packages at a fixed commit, and `swift-packages/rules` holds a rule for each one. This command fetches them, checks them without changes, and compares the results with the recorded ones:

```sh
swift run scripts check-packages
```

`covered` means every function that changes the state was checked, and `partial` that some were left out. `trap` means a call that crashes the program was found, which can be a call that the package's documentation forbids. `refused` means TLA-swift can't check the file yet. When a result improves, update `packages.json` in the same commit.
