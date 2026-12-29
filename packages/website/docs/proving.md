# Proving TLA+

Run `tla tlapm Module.tla` to check the proofs in a TLA+ module, or `tla tlapm File.swift` to prove the invariants of a Swift file. This page installs the provers, proves one example, and lists the limits.

## What a proof check does

A model check visits the states of one finite model. A proof covers every value of the constants and every state. `tla tlapm` runs TLA-swift's in-process port of tlapm, the TLA+ proof manager. It splits the proof into obligations and sends each obligation to a backend: a separate prover program found on your `PATH`, such as Z3 or Zenon. It does not run an installed `tlapm` and no stage starts a JVM.

A step that names no backend tries `smt` (Z3), then Zenon, then Isabelle. A temporal step that cites `PTL` needs LS4. Results are kept in `.tlacache` in the current folder.

## Install the provers

Download TLAPS from its [releases page](https://github.com/tlaplus/tlapm/releases) and put its `bin` directory on your `PATH`. This command downloads the Linux build for x86-64:

```shell
curl -L https://github.com/tlaplus/tlapm/releases/download/1.6.0-pre/tlapm-1.6.0-pre-x86_64-linux-gnu.tar.gz | tar -xz
export PATH="$PWD/tlapm/bin:$PATH"
```

TLAPS includes Z3, Zenon, Isabelle and LS4. For proofs that only use the SMT backend, Z3 alone is enough. Run `tla tlapm --config` to print the path of each backend it finds on your `PATH`; a missing backend is listed with a link to download it.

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

## Prove a Swift file

`tla tlapm` also takes a `.swift` file. Save this as `deposit.swift`:

```swift
var balance = 0

func deposit(amount: Int) {
  if amount <= 0 { return }
  balance += amount
}

func isSolvent() -> Bool { return balance >= 0 }
```

`tla check deposit.swift` cannot finish, because `balance` has no upper limit. A proof doesn't visit the states one by one, so it can:

```shell
tla tlapm deposit.swift
```

You don't write the proof. TLA-swift translates the file to a TLA+ module and adds a proof by induction. The proof shows that every invariant holds at the start, and that every exported action keeps it true. `deposit.tla` is the name of that module. The run keeps it in a temporary folder and does not save it in your project.

The generated proof uses temporal reasoning for the induction, so it needs LS4 in addition to an SMT solver. On a machine with Z3 but no LS4, the run exits with status 3 and reports the unproved `PTL` obligations:

```text
LS4 is not installed. It comes with TLAPS: get TLAPS from https://github.com/tlaplus/tlapm/releases and put tlapm on the PATH.
File "/path/to/deposit.tla", line 35, characters 29-30:
[ERROR]: Could not prove or check:
File "/path/to/deposit.tla", line 1, character 1 to line 37, character 4:
[ERROR]: 2/16 obligations failed.
deposit.swift:3: action 'deposit' can break invariant 'isSolvent' (declared at deposit.swift:8)
```

With LS4 installed as well, the same command proves the 16 obligations and exits 0.

The proof treats `Int` as an unbounded integer, so it does not prove that no `Int` operation in this file overflows. The `Note:` line appears when the file adds, subtracts or multiplies `Int`. Swift stops the program on overflow, while the proof covers every integer, so the invariants hold in every state the real program reaches, but the proof does not show that no overflow happens.

### What the proof covers

- An exported function that returns a boolean, takes no parameters and changes no state is an invariant. A file without one proves only that each variable keeps its type.
- The file needs state. Without any, the run stops with `tla-swift finds no state to prove: declare the state with a top-level var`.
- State variables of `Int`, `Bool`, `String`, an enum, a struct, a tuple, an array, a set or a dictionary get their TLA+ domain: `Int`, `BOOLEAN`, `STRING`, the set of enum cases, a record of field domains, a Cartesian product, `Seq`, `SUBSET`, and a partial function type for a dictionary.
- An optional state variable gets its inner domain plus `Null`, a nil value the module defines.
- A `for` loop with literal integer bounds is unrolled. A `for ... in` loop over an array is summarized when it counts the items or sets a boolean true when any item matches (or false when all match); other array loops are refused with the loop's line, as are loops whose bounds change with the state and functions that throw.
- `number`/`Int` means the unbounded integers. The proof doesn't cover fractions. Swift stops the program on overflow, so the proof does not show that the program itself never traps; it only proves the invariants hold for every integer value.
- The proof uses the exported functions as actions and invariants; a Boolean function tagged as a temporal property is not proved by `tla tlapm` yet and stops the run.

## Obligation statuses

`TLA.prove` is an `async throws` function (`try await TLA.prove(spec)`) that returns a `ProveResult` with one `ProofObligation` for each obligation. Its `status` is `proved`, `trivial`, `failed` or `unsupported`, and the [API](/api) documents the fields. When `ProveOptions.cacheDirectory` is `nil` and `isCacheDisabled` is `false`, `TLA.prove` caches results in `.tla-proofs`, whereas the `tla tlapm` CLI defaults to `.tlacache` (overridable via `--cache-dir` or `TLAPM_CACHE_DIR`). The `tla tlapm` command prints the text and exit code of the run.

## Backends

The backends are the programs tlapm runs, found on your `PATH`. `tla tlapm --config` lists what it finds: Z3, cvc5, veriT, Yices, Zenon, Isabelle/TLA+, LS4, SPASS, E and Zipperposition. Options such as `--threads` are parsed by the front end.

## Next step

[Compatibility with TLC and tlapm](/tlc-compatibility) describes how far the checker and the proof front end follow the reference tools. [Limits](/limits) lists what is not supported yet.
