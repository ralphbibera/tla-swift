# Compatibility with TLC and tlapm

TLA-swift is a Swift port of tla-ts, which ports TLC, SANY and tlapm. It matches all 72,885 recorded TLC conformance checks with full liveness and multi-worker parity.

## What matches

`tla` reads the same `Spec.cfg` and takes TLC's command-line options. It prints TLC's messages, such as this line from a passing Swift model:

```text
9 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

It also prints TLC-style traces and statuses, including `Error: Invariant ... is violated.` and the `distinct states found` summary. SANY's parse and semantic errors appear in SANY's format, as [Errors](/errors) shows.

- **TLC conformance**: 72,885 / 72,885 recorded checks pass (14 / 14 shards, 0 failures).
- **Liveness**: full tableau-based temporal checking for `PROPERTY` entries, fairness (`@fair`, `@strongFair`), and temporal doc tags (`@eventually`, `@alwaysEventually`, `@eventuallyAlways`, `@leadsTo`).
- **Multi-worker search**: `-workers <n|auto>` runs parallel state exploration with TLC-compatible behavior and warnings.
- **Proof checking**: `tla tlapm Module.tla` runs TLA-swift's in-process port of the tlapm proof manager using installed backends on `PATH` (no installed `tlapm` required). `tla tlapm File.swift` translates the Swift file and checks invariants for completed calls. It does not establish freedom from crashes.

## Remaining scope limits

These are deliberate architectural limits rather than TLC mismatches:

- `-dfid` does not support liveness properties, matching TLC.
- The checker runs one process with an in-memory state set. Checkpointing, disk-backed state queues and JSON output are not implemented.
- Module lookup reads sibling `.tla` files and the bundled standard modules; there is no module search path flag for `tla` (use `-I` with `tla tlapm`).
- Swift source verification covers the documented subset and bounds listed in [Types and bounds](/types-and-bounds) and [Limits](/limits).
- CI checks proof results against the tlapm recordings. The files in `packages/conformance/tlapm-baseline.txt` are allowed to differ.

Any unintended difference from the reference tool is a bug to fix.

## Where TLA-swift differs on purpose

The project follows tla-ts's rule: match the reference tool and never copy its bugs. Every intentional difference carries a one-line comment in the source starting with `// Deviation from <tool>:`.

`packages/tla-swift/src/` currently contains 309 such comments:

| Reference tool | Deviation comments |
| --- | ---: |
| TLC / TLC 1.7.4 | 199 |
| SANY / SANY 1.7.4 | 58 |
| tlapm | 51 |
| Zenon | 1 |

Representative examples taken verbatim from the source:

```swift
// Deviation from TLC: Bags#BagIn and Bags#CopiesIn read the null that toFcnRcd gives for a value that isn't a function and leak a NullPointerException, where tla-ts reports the argument as not a bag.
// Deviation from TLC: Bags#BagDiff subtracts counts as Java ints that wrap, where tla-ts reports the overflow as - does.
// Deviation from TLC: Tool#contexts walks a bound through IntervalValue#toSetEnum and runs out of memory on a large interval.
// Deviation from TLC: RandomSubsetGenerator never ends, so TLC hangs when no subset gives a state, where tla-ts stops after a draw past the last new subset. It draws up to 1000 subsets if the body draws random numbers, since the body may then take a subset it rejected before.
// Deviation from TLC: TraceExplorationSpec#generate drops its filter's result, so TLC repeats a model value the configuration assigns.
// Deviation from TLC: LiveCheck1#printErrorTrace shows the behavior's states in order, not those of the lasso it found, which differ once the behavior revisits a state.
// Deviation from SANY: OpApplNode#levelCheck looks up alp.op here, which drops the level an argument puts on the operator parameter it is passed to, so x'' passes and TLC crashes.
// Deviation from SANY: Generator#checkSubstitutionForCorrectArity accepts a module instance of the right arity, and level checking the substitute then throws a NullPointerException.
// Deviation from tlapm: A missing ./Test.tla must not silently prove a different file on the search path.
// Deviation from tlapm: LevelComparison can prove a false goal if it ignores later CASE arms.
// Deviation from tlapm: b91fb6c ignores the bound of NEW, so PTL takes f \in {x} as true in every state. tlapm fixed it in f8e0a45, which also rejects constant bounds.
// Deviation from Zenon: its rule not_subseteq_cap drops one of the two sets, which proves false theorems.
```

## Kinds of deviation

The kinds are the same as in tla-ts:

| Kind | What the reference does | What TLA-swift does |
| --- | --- | --- |
| Crash | Leaks a Java exception | Reports an error or evaluates the expression |
| Wrong answer | Returns the wrong value | Computes the correct value |
| Wrong parse | Rejects a valid module | Reads it as the grammar does |
| Unsound proof rule | Proves a false obligation | Uses the sound rule |
| Resource exhaustion | Runs out of memory or hangs | Avoids the allocation or terminates |

## How the match is measured

The repository holds a conformance tool that replays recorded TLC output from tla-ts. Its input is the tla-ts conformance corpus; the four fixtures under `packages/conformance/test/tlc` are only a smoke subset. From the repository root, after `swift build`:

```shell
.build/debug/conformance --timeout 3 --limit 100 \
  /path/to/tla-ts/packages/conformance/test/tlc/expressions
```

Across the full tla-ts TLC corpus (14 shards, no `--limit`), TLA-swift passes **72,885 / 72,885** recorded contexts with **0 failures**. The tool prints the first differing line or exit code for each failure.

The proof job compares solver results and transcripts. A passing job can include differences listed in `packages/conformance/tlapm-baseline.txt`.

## Next step

Run your own spec with both tools and compare the `distinct states found` line. [Checking TLA+ files](/checking-tla) shows the command, and [Contributing](/contributing) shows how to run the conformance tool yourself.
