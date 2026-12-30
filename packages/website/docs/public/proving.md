# Proving

A Swift invariant proof covers calls that finish. It does not prove that calls never crash. A successful proof can coexist with an overflow or an invalid index.

## Prove a Swift invariant

The Swift proof command needs global state and parameterless `@always` rules. It checks the initial state and whether completed actions preserve the invariant. This example uses an integer balance.

Save the code as `Deposit.swift`.

```swift
var balance = 0
func deposit(_ amount: Int) {
  if amount > 0 { balance += amount }
}
```

Save the rule as `Rules.swift`.

```swift
/// @always
func solvent() -> Bool { balance >= 0 }
```

Run the proof with the provers installed. These are the warning and result from a successful run.

```shell
tla tlapm Deposit.swift Rules.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
[INFO]: All 4 obligations proved.
```

The guard prevents negative deposits. Adding a large positive amount can still overflow. The proof covers the balance after a completed deposit.

The proof command accepts fewer programs than the model checker. It refuses [temporal rules](/temporal-properties). Save this as `Fair.swift`.

```swift
var stage = 0
/// @fair
func advance() { if stage < 3 { stage += 1 } }
/// @eventually
func finishes() -> Bool { stage == 3 }
```

```shell
tla tlapm Fair.swift
```

```text
TlaUnsupportedError: Fair.swift: only @always is translated for proofs yet (in finishes)
```

## Prover setup

The proof manager calls installed provers on your PATH. Use `tla tlapm --config` to inspect them. Z3 handles the arithmetic theorem below. Temporal reasoning can require LS4. See the [TLAPS releases](https://github.com/tlaplus/tlapm/releases) for backends.

## Prove a theorem

Save this module as `Sum.tla`. The theorem says that adding zero to a natural number changes nothing:

```tla
---- MODULE Sum ----
EXTENDS Integers, TLAPS

THEOREM \A n \in Nat : n + 0 = n
  BY Z3
====
```

Run the prover. `--threads 1` runs one prover at a time:

```shell
tla tlapm --threads 1 Sum.tla
```

```text
(* created new ".tlacache/Sum.tlaps/Sum.thy" *)
(* fingerprints written in ".tlacache/Sum.tlaps/fingerprints" *)
File "./Sum.tla", line 1, character 1 to line 6, character 4:
[INFO]: All 2 obligations proved.
```

The exit code is 0, and Z3 alone proves both obligations. The run stores its results in `.tlacache` in the current folder. The next run starts with `(* loading fingerprints in ".tlacache/Sum.tlaps/fingerprints" *)` and reuses them.

## Break the proof

Save this module as `Bad.tla`. Its theorem is false for every natural number:

```tla
---- MODULE Bad ----
EXTENDS Integers, TLAPS

THEOREM \A n \in Nat : n + 1 > n + 1
  BY Z3
====
```

```shell
tla tlapm --threads 1 Bad.tla
```

```text
File "./Bad.tla", line 5, characters 3-4:
[ERROR]: Could not prove or check:
           ASSUME Z3
           PROVE  \A n \in Nat : n + 1 > n + 1
File "./Bad.tla", line 1, character 1 to line 6, character 4:
[ERROR]: 1/2 obligations failed.
There were backend errors processing module `"Bad"`.
 tlapm ending abnormally with Failure("backend errors: there are unproved obligations")
```

The exit code is 3. The failed obligation is the `BY Z3` step on line 5. The output also includes the stack trace that tlapm prints when it stops.

## Obligation statuses

`TLA.prove` is an `async throws` function (`try await TLA.prove(spec)`) that returns a `ProveResult` with one `ProofObligation` for each obligation. Its `status` is `proved`, `trivial`, `failed` or `unsupported`, and the [API](/api) documents the fields. When `ProveOptions.cacheDirectory` is `nil` and `isCacheDisabled` is `false`, `TLA.prove` caches results in `.tla-proofs`, whereas the `tla tlapm` CLI defaults to `.tlacache` (overridable via `--cache-dir` or `TLAPM_CACHE_DIR`). The `tla tlapm` command prints the text and exit code of the run.

## Backends

The backends are the programs tlapm runs, found on your `PATH`. `tla tlapm --config` lists what it finds: Z3, cvc5, veriT, Yices, Zenon, Isabelle/TLA+, LS4, SPASS, E and Zipperposition. Options such as `--threads` are parsed by the front end.

## Next step

[Compatibility with TLC and tlapm](/tlc-compatibility) describes how far the checker and the proof front end follow the reference tools. [Limits](/limits) lists what is not supported yet.
