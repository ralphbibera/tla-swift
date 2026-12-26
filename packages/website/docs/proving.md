# Proving TLA+

Run `tla tlapm Module.tla` to check the proofs in a TLA+ module with an installed TLAPS. TLA-swift does not translate Swift files into proofs. This page installs TLAPS, proves one example, and lists the limits.

## What a proof check does

A model check visits the states of one finite model. A proof covers every value of the constants and every state. `tla tlapm` is a front end to the `tlapm` proof manager from the TLA+ Proof System (TLAPS). It parses its options, finds the `tlapm` on your `PATH`, and hands the module to it. The provers run as child processes; no stage starts a JVM.

`tla tlapm` does not encode obligations or choose provers itself. TLAPS's `tlapm` splits the proof into obligations, runs the backends and keeps the results in `.tlacache`.

## Install the provers

Download TLAPS from its [releases page](https://github.com/tlaplus/tlapm/releases) and put its `bin` directory on your `PATH`. This command downloads the Linux build for x86-64:

```shell
curl -L https://github.com/tlaplus/tlapm/releases/download/1.6.0-pre/tlapm-1.6.0-pre-x86_64-linux-gnu.tar.gz | tar -xz
export PATH="$PWD/tlapm/bin:$PATH"
```

TLAPS includes Z3, Zenon, Isabelle and LS4, the provers that the example below needs. `tla tlapm --config` prints the path of each prover it finds. Without TLAPS on the `PATH` the command reports them as missing:

```text
Z3 is not installed. Get it from https://github.com/Z3Prover/z3/releases and put it on the PATH.
Zenon is not installed. It comes with TLAPS: get TLAPS from https://github.com/tlaplus/tlapm/releases and put tlapm on the PATH.
Isabelle/TLA+ is not installed. It comes with TLAPS: get TLAPS from https://github.com/tlaplus/tlapm/releases and put tlapm on the PATH.
LS4 is not installed. It comes with TLAPS: get TLAPS from https://github.com/tlaplus/tlapm/releases and put tlapm on the PATH.
```

Without a `tlapm` on the `PATH`, a proof check exits with status 3:

```text
Error: proof verification requires TLAPM. Install TLAPS and put tlapm on the PATH.
```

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

Copy the module to `Wrong.tla`, rename it to `Wrong`, and change the invariant to one that a step can break:

```tla
TypeOK == count < 3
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

`tla tlapm` does not support Swift source files. It passes its file argument to `tlapm`; a `.swift` file is not translated and tlapm reports it as not found:

```text
File "<unknown>":
Error: File "Deposit.swift" not found
 tlapm ending abnormally with Failure("Module.Parser.parse_file")
```

There is no Swift proof translator, no proof-by-induction for a Swift contract, and no `prove` function in the `TLA` library. Proof checking in this tree is only a front end for TLA+ modules.

## Obligation statuses

TLA-swift has no per-obligation result API. `tla tlapm` prints the text and exit code that TLAPS's `tlapm` produces; `proved`, `failed` and `unsupported` obligations are not exposed as Swift values.

## Backends

The backends are whatever TLAPS's `tlapm` provides. `tla tlapm --config` lists the installed ones; on the TLAPS build used for this page, the entries were Z3, Zenon, Isabelle/TLA+, LS4 and SMT. Options such as `--threads` are parsed by the front end and passed to tlapm.

## Next step

[Compatibility with TLC and tlapm](/tlc-compatibility) describes how far the checker and the proof front end follow the reference tools. [Limits](/limits) lists what is not supported yet.
