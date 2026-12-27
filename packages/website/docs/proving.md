# Proving TLA+

Run `tla tlapm Module.tla` to check the proofs in a TLA+ module with an installed TLAPS, or `tla tlapm File.swift` to prove the invariants of a Swift file. This page installs TLAPS, proves one example, and lists the limits.

## What a proof check does

A model check visits the states of one finite model. A proof covers every value of the constants and every state. `tla tlapm` is a front end to the `tlapm` proof manager from the TLA+ Proof System (TLAPS). It parses its options, finds the `tlapm` on your `PATH`, and hands the module to it. The provers run as child processes; no stage starts a JVM.

With TLAPS installed, `tla tlapm` passes the module to TLAPS's `tlapm`, which splits the proof into obligations, runs the backends and keeps the results in `.tlacache`. Without TLAPS, the in-process prover splits the obligations and runs the backends it finds on the `PATH`.

## Install the provers

Download TLAPS from its [releases page](https://github.com/tlaplus/tlapm/releases) and put its `bin` directory on your `PATH`. This command downloads the Linux build for x86-64:

```shell
curl -L https://github.com/tlaplus/tlapm/releases/download/1.6.0-pre/tlapm-1.6.0-pre-x86_64-linux-gnu.tar.gz | tar -xz
export PATH="$PWD/tlapm/bin:$PATH"
```

TLAPS includes Z3, Zenon, Isabelle and LS4, the provers that the example below needs. Passing `--config` to the tlapm subcommand prints the path of each prover it finds; without TLAPS on the `PATH` it reports each one as not installed with a link to download it.

Without a `tlapm` on the `PATH`, the in-process prover splits the obligations and runs the backends it finds on the `PATH`; if no backend proves an obligation, the check exits with status 3.

## Prove an invariant

Save this module as `Counter.tla`. The theorem says that `count` stays a natural number forever, where the counter has no upper limit:

```tla
---- MODULE Counter ----
EXTENDS Naturals, TLAPS

VARIABLE count

Init == count = 0

Next == count' = count + 1

Spec == Init /\ [][Next]_count

TypeOK == count \in Nat

THEOREM Spec => []TypeOK
<1>1. Init => TypeOK
  BY DEF Init, TypeOK
<1>2. TypeOK /\ [Next]_count => TypeOK'
  BY DEF TypeOK, Next
<1>3. QED
  BY <1>1, <1>2, PTL DEF Spec
====
```

Run the prover. `--threads 1` runs one prover at a time:

```shell
tla tlapm --threads 1 Counter.tla
```

```text
(* created new ".tlacache/Counter.tlaps/Counter.thy" *)
(* fingerprints written in ".tlacache/Counter.tlaps/fingerprints" *)
File "./Counter.tla", line 1, character 1 to line 21, character 4:
[INFO]: All 6 obligations proved.
```

The exit code is 0. The run stores each result in `.tlacache` in the current folder. The next run starts with `(* loading fingerprints in ".tlacache/Counter.tlaps/fingerprints" *)` and reuses the results.

## Break the proof

Save this full module as `Wrong.tla`. It is `Counter` with the invariant changed to one that a step can break:

```tla
---- MODULE Wrong ----
EXTENDS Naturals, TLAPS

VARIABLE count

Init == count = 0

Next == count' = count + 1

Spec == Init /\ [][Next]_count

TypeOK == count < 3

THEOREM Spec => []TypeOK
<1>1. Init => TypeOK
  BY DEF Init, TypeOK
<1>2. TypeOK /\ [Next]_count => TypeOK'
  BY DEF TypeOK, Next
<1>3. QED
  BY <1>1, <1>2, PTL DEF Spec
====
```

```shell
tla tlapm --threads 1 Wrong.tla
```

```text
Zenon error: exhausted search space without finding a proof
(* created new ".tlacache/Wrong.tlaps/Wrong.thy" *)
(* fingerprints written in ".tlacache/Wrong.tlaps/fingerprints" *)
File "./Wrong.tla", line 18, characters 3-4:
[ERROR]: Could not prove or check:
           ASSUME NEW VARIABLE count,
                  Next == count' = count + 1,
                  TypeOK == count < 3
           PROVE  TypeOK /\ [Next]_(count) => TypeOK'
File "./Wrong.tla", line 1, character 1 to line 21, character 4:
[ERROR]: 1/6 obligations failed.
There were backend errors processing module `"Wrong"`.
 tlapm ending abnormally with Failure("backend errors: there are unproved obligations")
Raised at Stdlib.failwith in file "stdlib.ml", line 29, characters 17-33
Called from Tlapm_lib.process_module in file "src/tlapm_lib.ml", lines 492-493, characters 12-37
Called from Tlapm_lib.main.f in file "src/tlapm_lib.ml", line 640, characters 23-43
Called from Stdlib__List.fold_left in file "list.ml", line 125, characters 24-34
Called from Tlapm_lib.main in file "src/tlapm_lib.ml", line 643, characters 13-40
Called from Tlapm_lib.init in file "src/tlapm_lib.ml", line 660, characters 8-59
```

The exit code is 3. The failed obligation is step `<1>2` on line 18. From `count < 3`, one more increment doesn't give `count < 3`.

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

```text
(* created new ".tlacache/deposit.tlaps/deposit.thy" *)
(* fingerprints written in ".tlacache/deposit.tlaps/fingerprints" *)
Note: the proof treats Int as an unbounded integer, so it does not prove that no Int operation in this file overflows.
File "/path/to/deposit.tla", line 1, character 1 to line 37, character 4:
[INFO]: All 16 obligations proved.
```

The exit code is 0. You don't write the proof. TLA-swift translates the file to a TLA+ module and adds a proof by induction. The proof shows that every invariant holds at the start, and that every exported action keeps it true. `deposit.tla` is the name of that module. The run does not save it in your project.

The `Note:` line appears when the file adds, subtracts or multiplies `Int`. The proof covers an unbounded `Int`, while Swift stops the program on overflow, so the invariants hold in every state the real program reaches, but the proof does not show that no overflow happens.

### When the proof fails

Delete the `if amount <= 0 { return }` line and save the file as `broken.swift`. The run exits with 3 and prints the obligation it couldn't prove:

```text
Zenon error: exhausted search space without finding a proof
(* created new ".tlacache/broken.tlaps/broken.thy" *)
(* fingerprints written in ".tlacache/broken.tlaps/fingerprints" *)
File "/path/to/broken.tla", line 29, characters 5-6:
[ERROR]: Could not prove or check:
           ASSUME NEW VARIABLE balance,
                  vars == <<balance>>,
                  TypeOK == balance \in Int,
                  deposit(amount) == balance' = balance + amount,
                  isSolvent == balance >= 0,
                  Inv == /\ TypeOK
                         /\ isSolvent,
                  Inv ,
                  [Next]_vars ,
                  NEW CONSTANT amount \in Int,
                  <2>1
           PROVE  Inv'
File "/path/to/broken.tla", line 1, character 1 to line 37, character 4:
[ERROR]: 1/16 obligations failed.
broken.swift:3: action 'deposit' can break invariant 'isSolvent' (declared at broken.swift:7)
```

`PROVE  Inv'` asks for the invariants after a step. `deposit(amount)` adds any integer, so `balance` can go below zero.

A failed proof doesn't give you a trace. Run `tla check broken.swift` to look for one.

An invariant can also be true and still fail to prove. The proof starts from every state where the invariants hold, including states your code never reaches. This file fails for that reason:

```swift
var x = 0
var y = 0

func step() {
  x += 1
  y += x
}

func isPositive() -> Bool { return y >= 0 }
```

`isPositive` allows a state where `x` is -5, and a step from there can take `y` below zero. Export the fact that rules those states out, and the file proves:

```swift
func isStarted() -> Bool { return x >= 0 }
```

### What the proof covers

- An exported function that returns a boolean, takes no parameters and changes no state is an invariant. A file without one proves only that each variable keeps its type.
- The file needs state. Without any, the run stops with `tla-swift finds no state to prove: declare the state with a top-level var`.
- State variables of `Int`, `Bool`, `String`, an enum, a struct, a tuple, an array, a set or a dictionary get their TLA+ domain: `Int`, `BOOLEAN`, `STRING`, the set of enum cases, a record of field domains, a Cartesian product, `Seq`, `SUBSET`, and a partial function type for a dictionary.
- An optional state variable gets its inner domain plus `Null`, a nil value the module defines.
- A `for` loop with literal integer bounds is unrolled. A `for ... in` loop over an array is summarized when it counts the items or sets a boolean true when any item matches (or false when all match); other array loops are refused with the loop's line, as are loops whose bounds change with the state and functions that throw.
- `number`/`Int` means the unbounded integers. The proof doesn't cover fractions. Swift stops the program on overflow, so the proof does not show that the program itself never traps; it only proves the invariants hold for every integer value.
- The proof uses the exported functions as actions and invariants; a Boolean function tagged as a temporal property is not proved by `tla tlapm` yet and stops the run.

## Obligation statuses

TLA-swift has no per-obligation result API. `tla tlapm` prints the text and exit code that TLAPS's `tlapm` produces; `proved`, `failed` and `unsupported` obligations are not exposed as Swift values.

## Backends

The backends are whatever TLAPS's `tlapm` provides. `tla tlapm --config` lists the installed ones; on the TLAPS build used for this page, the entries were Z3, Zenon, Isabelle/TLA+, LS4 and SMT. Options such as `--threads` are parsed by the front end and passed to tlapm.

## Next step

[Compatibility with TLC and tlapm](/tlc-compatibility) describes how far the checker and the proof front end follow the reference tools. [Limits](/limits) lists what is not supported yet.
