# Types and bounds

This page lists the values TLA-swift tries for each Swift type and shows how to see them for your file. It also shows how to narrow a type with a guard.

## The values each type gets

TLA-swift needs a finite list of values for every action parameter and every state variable without a value. It takes the list from the type:

| Swift type | Values | Count |
| --- | --- | --- |
| `Int` | The integers from -3 to 3 | 7 |
| `Bool` | `true` and `false` | 2 |
| `String` | The string literals in the file, or `""`, `"a"` and `"b"` when the file has none | 3 |
| `[T]` | Every array of `T` values up to 3 long | 15 for `[Bool]` |
| `(A, B)` tuple | Every combination of its elements' values | The product of the elements' counts |
| `T?` | The values of `T` plus `Null` | 8 for `Int?` |
| `Set<T>` | Every set of `T` values | 4 for `Set<Bool>` |
| `[K: V]` dictionary | Every map from some of the `K` values to `V` values | 27 for `[String: Bool]` |
| A struct | Every combination of its fields' values | The product of the fields' counts |
| An enum | Each case, with every combination of its associated values | The sum of the cases' combinations |

A bound is the limit TLA-swift puts on a type that has no end, such as -3 to 3 for `Int`. The list is used where TLA-swift has to choose a value: for every action parameter, and for a state variable declared without an initial value. A state variable with an initial value is not held to the list; actions can assign it any `Int32` value.

## Collection state uses the same bounds

Arrays, sets, and dictionaries are state too. This model pushes and pops a `Bool` queue, toggles a `Set<Bool>`, and flips a `[Bool: Bool]` dictionary:

```swift
var xs: [Bool] = [true]
var s: Set<Bool> = [true]
var d: [Bool: Bool] = [true: false]
var n: Int = 0
func arrStep() {
  if xs.isEmpty {
    xs.append(true)
  } else if xs.count < 3 {
    xs.append(false)
    xs[0] = true
    if xs.contains(false) { n = xs.count }
  } else {
    xs.removeFirst()
  }
}
func setStep() {
  if s.contains(true) { s.remove(true) } else { s.insert(true) }
  if s.isEmpty { n = 0 } else { n = s.count }
}
func dictStep() {
  let value = d[true]
  d[true] = !value
  if d.isEmpty { n = 2 } else { n = d.count }
}
```

The run finishes with `112 states generated, 37 distinct states found, 0 states left on queue`. Array subscripts are 0-based in Swift and translated to 1-based TLA+ sequence indices; an out-of-range array write fails the check instead of silently ignoring the update. Structs, enums, tuples, and optionals use the same finite domains, shown in [State and actions](/state-and-actions).

## Print the values for your file

Pass `-frame` to print the generated TLA+ module and its configuration before the check. The `Next` definition shows the set each action parameter ranges over:

```swift
var seen: Int = 0

func takeBoolean(value: Bool) {
  seen = 1
}

func takeInt(value: Int) {
  seen = 2
}
```

Running `.build/debug/tla DomainsFrame.swift -frame` prints:

```text
---- MODULE DomainsFrame ----
EXTENDS Integers, Sequences, FiniteSets, TLC
CONSTANTS Null

VARIABLES seen

Init == seen = 0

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

takeBoolean(value) == TRUE /\ seen' = 1

takeBooleanStep == \E value \in BOOLEAN : takeBoolean(value)

takeInt(value) == TRUE /\ seen' = 2

takeIntStep == \E value \in -3..3 : takeInt(value)

Next == (\E value \in BOOLEAN : takeBoolean(value)) \/ (\E value_2 \in -3..3 : takeInt(value_2))

====

CONSTANT Null = Null
INIT Init
NEXT Next
CHECK_DEADLOCK FALSE
Parsing file /DomainsFrame.swift
Parsing file Integers.tla
Parsing file Naturals.tla
Parsing file Sequences.tla
Parsing file FiniteSets.tla
Parsing file TLC.tla
Semantic processing of module Naturals
Semantic processing of module Integers
Semantic processing of module Sequences
Semantic processing of module FiniteSets
Semantic processing of module TLC
Semantic processing of module DomainsFrame
Linting of module DomainsFrame
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 4.1E-18
28 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 2 and the 95th percentile is 2).
Finished in 00s at <time>
```

The `BOOLEAN` and `-3..3` bounds are the values listed in the table above. A `var flags: [Bool]` without a value gives 15 initial states, one for each `Bool` array up to length 3, and a `var slot: Int` without a value gives 7.

## A wide type finds cases you didn't plan for

Take the transfer from [State and actions](/state-and-actions) and give it an `Int` amount. Save this as `Wide.swift`:

```swift
var alice: Int = 1
var bob: Int = 1

func transfer(amount: Int) {
  if alice < amount { return }
  alice -= amount
  bob += amount
}

/// @always
func noOverdraft() -> Bool { return alice >= 0 && bob >= 0 }
```

Running `.build/debug/tla Wide.swift`, the run now fails in one step:

```text
Parsing file /Wide.swift
Parsing file Integers.tla
Parsing file Naturals.tla
Parsing file Sequences.tla
Parsing file FiniteSets.tla
Parsing file TLC.tla
Semantic processing of module Naturals
Semantic processing of module Integers
Semantic processing of module Sequences
Semantic processing of module FiniteSets
Semantic processing of module TLC
Semantic processing of module Wide
Linting of module Wide
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant noOverdraft is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ alice = 1
/\ bob = 1

State 2: <transfer(-3) line 65, col 21 to line 65, col 93 of module Wide>
/\ alice = 4
/\ bob = -2

2 states generated, 2 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
Finished in 00s at <time>
```

A transfer of -3 takes 3 from bob instead of giving to him. The guard doesn't stop it, because 1 is not less than -3. The run exits with status 12 because `noOverdraft` is false, not because of the `Int` list: the state variable itself is allowed to hold 4 and -2. A `Bool` parameter never allows this case.

## Narrow a type with a union of literals

Swift has no literal-union parameter type like tla-ts's `1 | 2`. An enum takes one value per case, so an enum with two cases is the narrow type today, and a `Bool` choice or a guard narrows a wider one. The guard below is what fixes the example.

If a caller can pass any number, keep `Int` and fix the guard. Save this as `WideFix.swift`:

```swift
var alice: Int = 1
var bob: Int = 1

func transfer(amount: Int) {
  if amount <= 0 || alice < amount { return }
  alice -= amount
  bob += amount
}

/// @always
func noOverdraft() -> Bool { return alice >= 0 && bob >= 0 }
```

The run with `.build/debug/tla WideFix.swift` passes with 2 distinct states:

```text
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 0.0
2 states generated, 2 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

## Types TLA-ts can't list

When an exported action takes a parameter whose type has no finite list of values, TLA-swift skips that action and checks the rest of the file:

```swift
var count: Int = 0
func good() { if count < 3 { count += 1 } }
func bad(value: Double) { count = 0 }
```

```text
TLA-swift calls no bad: its parameter 'value' takes values TLA-swift can't list: unsupported type 'Double'
TLA-swift checks 1 of the 2 functions that Skip.swift exports: the lines above say why it calls none of the others
```

The run still checks `good` and exits with status 0. A file where every function is skipped exits with status 75.

## Narrower bounds

Some parameters make TLA-swift narrow the bounds instead of skipping the function. The run prints a note when it does. A passing run then covers only the narrower values:

- A `struct` with more than 1,000,000 values gets the numbers from -1 to 1 in its fields.
- A function whose parameters make more than 1,000,000 argument lists is skipped, and the note says how many lists it would need.

Three `[Int]` parameters make 64,000,000 argument lists. Swift has no function types, callbacks or type parameters in this subset, so the narrower array and table rules from tla-ts do not arise. Class instances use the heap ids described below.

## Class instances and their bounds

A class instance value is an id. A shared instance keeps one hidden heap record per class, so two names for the same instance update one record. Instances created inside an action take the next free id, up to 3 instances per class in one state; unreachable instances are dropped and reachable ids are renumbered after each step. `===` and `!==` compare those ids, and `==` is only allowed when the class defines its own equality function.

Here `alias` and `counter` share one instance, and both see the same value:

```swift
final class Counter { var value: Int = 0 }
var counter = Counter()
var alias = counter
var steps: Int = 0

func step() {
  if steps < 2 {
    alias.value += 1
    steps += 1
  }
}

func bounded() -> Bool { return counter.value <= 2 }
```

Running `.build/debug/tla ClassBounds.swift` passes with 3 distinct states:

```text
Model checking completed. No error has been found.
4 states generated, 3 distinct states found, 0 states left on queue.
```

A class with one never-shared instance keeps the ordinary record form, so existing record traces and state counts do not change.


## Standard library support

These are the common Swift standard library members TLA-swift models. A refused member makes the function that uses it untranslatable; keep it out of checked actions or rewrite it with the supported form.

| Type | Supported | Refused |
| --- | --- | --- |
| `Array` | `append(_:)`, `append(contentsOf:)`, `insert(_:at:)`, `remove(at:)`, `removeFirst()`, `removeLast()`, `popLast()`, `removeAll()`, `removeAll(where:)`, `swapAt(_:_:)`, `first`, `last`, `count`, `isEmpty`, `contains`, `firstIndex(where:)`, `map`, `filter`, `reduce`, `allSatisfy`, `sorted`, `+` | `prefix`, `suffix`, `dropFirst`, `dropLast`, replacing slices |
| `Set` | `insert` as a statement or returning `(inserted, memberAfterInsert)`, `remove` as a statement or returning the removed value, `contains`, `union`, `intersection`, `subtracting`, `symmetricDifference`, `isSubset`, `isSuperset`, `count`, `isEmpty` | `formUnion`, `formIntersection`, `update(with:)` |
| `Dictionary` | subscript reads and writes, `dict[key, default: value]`, `keys`, `values`, `count`, `isEmpty`, `contains(where:)`, `allSatisfy`, `map`, `filter`, `reduce` | `updateValue(_:forKey:)`, `removeValue(forKey:)`, `mapValues`, `for (key, value) in dict` |
| `String` | `count`, `isEmpty`, `hasPrefix`, `hasSuffix`, `+`, `==`, `!=` | string interpolation, indexing, slicing, case conversion |
| `Int` | `min`, `max`, `abs`, `isMultiple(of:)`, `&+`, `&-`, `&*` (modeled as ordinary integer arithmetic) | `quotientAndRemainder`, `clamped(to:)` |
| `Optional` | `?.` member reads, `??`, `nil` comparisons, `if let`, `guard let` | `map`, `flatMap` |
| `Enum` | explicit pattern matching and `switch` | raw-value ordering, `CaseIterable.allCases` |

## Changing the bounds

The command has no flag that changes the range of `Int` or the array length. `Int` ranges from -3 to 3, and an array holds at most 3 elements. A `String` uses the string literals written in the file; a file with no string literals falls back to `""`, `"a"` and `"b"`. To reach other values, model them as separate flags, as a `Bool` for each case you care about.

## A result outside its declared type

Swift's static types are checked when the file is translated, so a function whose declared return type is `Int` cannot return a `String`: the translator rejects the mismatch with the file, line and column. `-checkTypes` is accepted for compatibility; there is no `any` or cast form in the model subset that can defeat the declared type at run time.

A function declared `-> Int` that returns an expression of another type is rejected, while the same expression in a function with the matching type compiles.

Next, read [Limits](/limits) to see what the bounds mean for a passing run.
