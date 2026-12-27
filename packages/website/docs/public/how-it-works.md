# How TLA-swift works

TLA-swift translates Swift to a TLA+ module, then checks that module with its own Swift port of TLC. This page follows one counter through each stage and shows the generated TLA+.

## The pipeline

1. `tla counter.swift` reads the Swift file with the translator in `SwiftSourceCompiler`.
2. The translator writes a TLA+ module and a TLC configuration for it in memory.
3. The checker parses the module, computes the initial states and searches every state the actions reach.
4. The checker prints the result in TLC's format and sets the exit code.

`tla Spec.tla` starts at step 3 with your own module and configuration. `tla tlapm Module.tla` runs the proof checker on a TLA+ module in process, as described at the end of this page.

## From Swift to TLA+

This is the counter without a guard:

```swift
var count: Int = 0

func increment() {
  count += 1
}

func small() -> Bool { return count < 3 }
```

The top-level `var` is the variable. The function that changes it is the action, and the Boolean function is the invariant. `SwiftSourceCompiler.translate` returns this TLA+ module:

```tla
---- MODULE Counter ----
EXTENDS Integers, Sequences, FiniteSets, TLC
CONSTANTS Null

VARIABLES count

Init == count = 0

TlaSwiftDiv(TlaSwiftArgA, TlaSwiftArgB) ==
  IF TlaSwiftArgB = 0 THEN TlaSwiftArgA \div TlaSwiftArgB
  ELSE IF ((TlaSwiftArgA < 0) /= (TlaSwiftArgB < 0)) /\ ((TlaSwiftArgA \div TlaSwiftArgB) * TlaSwiftArgB /= TlaSwiftArgA) THEN (TlaSwiftArgA \div TlaSwiftArgB) + 1
  ELSE TlaSwiftArgA \div TlaSwiftArgB

TlaSwiftMod(TlaSwiftArgA, TlaSwiftArgB) == TlaSwiftArgA - TlaSwiftDiv(TlaSwiftArgA, TlaSwiftArgB) * TlaSwiftArgB

RECURSIVE TlaSwiftBitAnd(_, _)
TlaSwiftBitAnd(TlaSwiftArgA, TlaSwiftArgB) ==
  IF TlaSwiftArgA = 0 \/ TlaSwiftArgB = 0 THEN 0
  ELSE IF TlaSwiftArgA = -1 THEN TlaSwiftArgB
  ELSE IF TlaSwiftArgB = -1 THEN TlaSwiftArgA
  ELSE LET TlaSwiftArgQA == TlaSwiftArgA \div 2  TlaSwiftArgRA == TlaSwiftArgA - 2 * TlaSwiftArgQA  TlaSwiftArgQB == TlaSwiftArgB \div 2  TlaSwiftArgRB == TlaSwiftArgB - 2 * TlaSwiftArgQB
       IN 2 * TlaSwiftBitAnd(TlaSwiftArgQA, TlaSwiftArgQB) + IF TlaSwiftArgRA = 1 /\ TlaSwiftArgRB = 1 THEN 1 ELSE 0
RECURSIVE TlaSwiftBitOr(_, _)
TlaSwiftBitOr(TlaSwiftArgA, TlaSwiftArgB) ==
  IF TlaSwiftArgA = -1 \/ TlaSwiftArgB = -1 THEN -1
  ELSE IF TlaSwiftArgA = 0 THEN TlaSwiftArgB
  ELSE IF TlaSwiftArgB = 0 THEN TlaSwiftArgA
  ELSE LET TlaSwiftArgQA == TlaSwiftArgA \div 2  TlaSwiftArgRA == TlaSwiftArgA - 2 * TlaSwiftArgQA  TlaSwiftArgQB == TlaSwiftArgB \div 2  TlaSwiftArgRB == TlaSwiftArgB - 2 * TlaSwiftArgQB
       IN 2 * TlaSwiftBitOr(TlaSwiftArgQA, TlaSwiftArgQB) + IF TlaSwiftArgRA = 1 \/ TlaSwiftArgRB = 1 THEN 1 ELSE 0
RECURSIVE TlaSwiftBitXor(_, _)
TlaSwiftBitXor(TlaSwiftArgA, TlaSwiftArgB) ==
  IF TlaSwiftArgA = -1 THEN (-TlaSwiftArgB) - 1
  ELSE IF TlaSwiftArgB = -1 THEN (-TlaSwiftArgA) - 1
  ELSE IF TlaSwiftArgA = 0 THEN TlaSwiftArgB
  ELSE IF TlaSwiftArgB = 0 THEN TlaSwiftArgA
  ELSE LET TlaSwiftArgQA == TlaSwiftArgA \div 2  TlaSwiftArgRA == TlaSwiftArgA - 2 * TlaSwiftArgQA  TlaSwiftArgQB == TlaSwiftArgB \div 2  TlaSwiftArgRB == TlaSwiftArgB - 2 * TlaSwiftArgQB
       IN 2 * TlaSwiftBitXor(TlaSwiftArgQA, TlaSwiftArgQB) + IF TlaSwiftArgRA /= TlaSwiftArgRB THEN 1 ELSE 0
TlaSwiftBitNot(TlaSwiftArgA) == (-TlaSwiftArgA) - 1
RECURSIVE TlaSwiftShiftLeft(_, _), TlaSwiftShiftRight(_, _)
TlaSwiftShiftLeft(TlaSwiftArgA, TlaSwiftArgN) == IF TlaSwiftArgN < 0 THEN TlaSwiftShiftRight(TlaSwiftArgA, -TlaSwiftArgN) ELSE TlaSwiftArgA * (2^TlaSwiftArgN)
TlaSwiftShiftRight(TlaSwiftArgA, TlaSwiftArgN) == IF TlaSwiftArgN < 0 THEN TlaSwiftShiftLeft(TlaSwiftArgA, -TlaSwiftArgN) ELSE TlaSwiftArgA \div (2^TlaSwiftArgN)
_TlaSwiftKeep(TlaSwiftArgA) == (TlaSwiftArgA = TlaSwiftArgA)

_TlaSwift_FoldSeq(_TlaSwiftOp(_, _), _TlaSwiftBase, _TlaSwiftSeq) ==
  LET _TlaSwiftIter[_TlaSwiftSubset \in SUBSET DOMAIN _TlaSwiftSeq] ==
        IF _TlaSwiftSubset = {} THEN _TlaSwiftBase
        ELSE LET _TlaSwiftX == CHOOSE _TlaSwiftX \in _TlaSwiftSubset : TRUE
             IN _TlaSwiftOp(
                  _TlaSwiftSeq[_TlaSwiftX],
                  _TlaSwiftIter[_TlaSwiftSubset \ {_TlaSwiftX}])
  IN _TlaSwiftIter[DOMAIN _TlaSwiftSeq]
_TlaSwift_FoldSet(_TlaSwiftOp(_, _), _TlaSwiftBase, _TlaSwiftSet) ==
  LET _TlaSwiftIter[_TlaSwiftSubset \in SUBSET _TlaSwiftSet] ==
        IF _TlaSwiftSubset = {} THEN _TlaSwiftBase
        ELSE LET _TlaSwiftX == CHOOSE _TlaSwiftX \in _TlaSwiftSubset : TRUE
             IN _TlaSwiftOp(_TlaSwiftX, _TlaSwiftIter[_TlaSwiftSubset \ {_TlaSwiftX}])
  IN _TlaSwiftIter[_TlaSwiftSet]
_TlaSwift_SetToSeq(_TlaSwiftSet) ==
  CHOOSE _TlaSwiftMap \in [1..Cardinality(_TlaSwiftSet) -> _TlaSwiftSet] :
    \A _TlaSwiftI, _TlaSwiftJ \in DOMAIN _TlaSwiftMap :
      _TlaSwiftMap[_TlaSwiftI] = _TlaSwiftMap[_TlaSwiftJ] => _TlaSwiftI = _TlaSwiftJ
_TlaSwift_SetToSortSeq(_TlaSwiftSet, _TlaSwiftOp(_, _)) ==
  SortSeq(_TlaSwift_SetToSeq(_TlaSwiftSet), _TlaSwiftOp)

increment == TRUE /\ count' = (count + 1)

Next == increment

small == (count < 3)

====
```

Pass `-frame` to print this module and its configuration before the check. You can also call `SwiftSourceCompiler.translate` from the [API](/api), or read the file the translator accepts in [State and actions](/state-and-actions).

The matching configuration is:

```text
CONSTANT Null = Null
INIT Init
NEXT Next
INVARIANT small
CHECK_DEADLOCK FALSE
```

The range list is used only where TLA-swift has to choose a value: action parameters and state variables declared without an initial value. `Int` choices come from `-3..3`, `Bool` from `BOOLEAN`, and `String` from `{"", "a", "b"}`. A state variable with an initial value is not limited to that list; `count` can grow to any `Int32` value, and overflow fails the check.

## The generated module

The translator has no JavaScript runtime. Every state variable is an ordinary TLA+ variable, and every Swift action becomes one TLA+ action. `increment` assigns `count + 1` directly; there is no interpreter operator to look up. Shared class instances use a hidden heap state variable described on [Separate models](/separate-models).

The module has one operator per Swift function, a generated `Init` with the initial values, and a `Next` that calls every action. For the counter the generated module contains one operator per Swift function and the shared division and collection helpers.

## Checking the module

The checker is a port of TLC and of SANY, the TLA+ parser. A Swift run prints each stage as it starts:

| Output line | Stage |
| --- | --- |
| `Starting... (<time>)` | Names the time the search starts |
| `Computing initial states...` | Evaluates the initial-state formula |
| `Finished computing initial states: 1 distinct state generated at ...` | Reports the initial states found |
| `Error: Invariant small is violated.` | Names the first invariant that returned `false` |
| `4 states generated, 4 distinct states found, 0 states left on queue.` | Reports the counts when the search ends |
| `The depth of the complete state graph search is 4.` | Reports the search depth |
| `Model checking completed. No error has been found.` | A passing run |

The checker checks each invariant on each new state. At the first failure it stops and prints the trace from the initial state:

```text
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant small is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0

State 2: <increment line 65, col 14 to line 65, col 41 of module Counter>
count = 1

State 3: <increment line 65, col 14 to line 65, col 41 of module Counter>
count = 2

State 4: <increment line 65, col 14 to line 65, col 41 of module Counter>
count = 3

4 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

The exit code for this run is 12. The line and column in the `State` headers point into the generated TLA+ module, not into the Swift file.

The checker runs one search in one process. `-workers <n|auto>` sets the number of worker threads, with a default of 1.

## Proving a module

`tla tlapm Module.tla` checks the proofs in a TLA+ module with the provers it finds on your `PATH`. It runs TLA-swift's in-process port of the tlapm proof manager rather than an installed `tlapm`. `tla tlapm File.swift` translates the Swift file and proves its invariants; the proof treats `Int` as unbounded, so it does not show that no integer operation overflows. `tla tlapm --config` prints which provers it finds on your machine.

[Proving](/proving) covers the command and its limits. No stage of a check or a proof starts a JVM.

## Next step

[Compatibility with TLC and tlapm](/tlc-compatibility) covers how closely the ports follow the reference tools. [Benchmarks](/benchmarks) has the measured timings.
