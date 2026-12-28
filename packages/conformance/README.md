# Recorded TLC replay

From the repository root, build `tla`, then run:

```sh
swift run conformance
swift run conformance --tla .build/release/tla --filter actions --limit 10
swift run conformance --timeout 5 /path/to/conformance/test/tlc/expressions
```

The default input is `packages/conformance/test/tlc`. The four included fixtures
are an unchanged smoke subset of the `tla-ts` TLC recordings (see the root
`LICENSE`), not a full compatibility benchmark. Pass files or directories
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

The reader supports the corpus's simple indented metadata, lists, literal
blocks and scalar recordings, not arbitrary YAML. Tests with recorded output
files report a failure; auxiliary modules without fixture headers are ignored.
No Java, Node or network access is needed.
