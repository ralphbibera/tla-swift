# State and actions

This page shows which parts of a Swift file TLA-swift treats as state and which as actions. It also shows how a guard limits when an action runs.

## The model

Save this as `Bank.swift`:

```swift
var alice: Int = 1
var bob: Int = 1

func transfer(toAlice: Bool) {
  if toAlice && bob == 0 { return }
  if !toAlice && alice == 0 { return }
  if toAlice {
    bob -= 1
    alice += 1
  } else {
    alice -= 1
    bob += 1
  }
}

/// @always
func noOverdraft() -> Bool { return alice >= 0 && bob >= 0 }
```

The file has two state variables, one action and one invariant. The sections below take them in turn.

## A top-level let is state

A state is one assignment of values to every state variable. Each top-level `var` or `let` is a state variable. Here a state is one pair of balances, such as `alice = 2, bob = 0`.

Only a top-level `var` or `let` is state. A `let` or `var` inside a function is a local variable; mutable locals are supported; `for` loops with constant bounds are unrolled, while runtime ranges, `stride`, `for x in array`, `reversed()`, `indices` and `where` loops compile to a recursive operator that keeps the step atomic.

A `var` or `let` with a value starts at that value. The model above has one initial state.

A `var` without a value starts at every value of its type. This declaration gives 7 initial states, one for each integer from -3 to 3:

```swift
var slot: Int
```

Use this form when the code must work from any starting point. The type's value list is used only to choose the initial value; once the action runs, a state variable can take any value its code computes.

A top-level `let` is state that cannot be assigned. Saved as `Let2.swift`:

```swift
let base: Int = 1
var count: Int = 0
func bump() { if count < base { count += 1 } base = 2 }
```

Running `.build/debug/tla Let2.swift` rejects the assignment with a position:

```text
Error: Let2.swift:3:46: cannot assign to immutable state variable 'base'
```

## An exported function that changes state is an action

An action is a top-level function that changes state and returns nothing. `transfer` is an action because it assigns to `alice` and `bob`. Every top-level function in the file is visible to the checker; Swift has no export keyword for this. A function that changes no state and returns nothing is still compiled as an action that makes no step.

TLA-swift calls every action from every state it reaches. Each call that changes the state is a step. The step leads to a new state, and TLA-swift calls every action again from there.

## Parameters take every value of their type

TLA-swift calls an action with every value of its parameters' types. `transfer` has one `Bool` parameter with 2 values. That is 2 argument lists per state, shown in traces as `transfer(TRUE)` and `transfer(FALSE)`.

You choose what the callers can do by choosing the types. `toAlice: Bool` says a caller moves one coin in one of two directions. [Types and bounds](/types-and-bounds) lists the values each type gets.

Invariant functions may take parameters. TLA-swift checks the invariant for every argument value in the type's bounds, so it must hold for all of them. Save this as `InBounds.swift`:

```swift
var count: Int = 0
func increment() { if count < 2 { count += 1 } }
func inBounds(value: Int) -> Bool { return value - count <= 3 }
```

Running `.build/debug/tla InBounds.swift` passes with 3 distinct states:

```text
Model checking completed. No error has been found.
4 states generated, 3 distinct states found, 0 states left on queue.
```

Temporal functions and `@always` action properties still reject ordinary parameters; an `@always` action property takes the state before the step, as [Temporal properties](/temporal-properties) describes.

## Structs, enums, and collections are state too

State variables can be structs, enums, tuples, optionals, arrays, sets, and dictionaries. Enum cases can carry associated values, and `switch`, `if case let`, and `guard case let` bind those values. This file writes a field, switches on an enum, updates an optional with `if let`, and writes a tuple element:

```swift
enum Mode {
  case off, on
}
struct Point {
  var x: Int
  var y: Bool
}
var mode: Mode = .off
var point: Point = Point(x: 0, y: false)
var pair: (Int, Bool) = (0, false)
var maybe: Int?
var count: Int = 0

func advance() {
  switch mode {
  case .off:
    mode = .on
    point.x = 1
    pair.0 = 1
  case .on:
    mode = .off
    point.y = true
    pair.1 = true
  default:
    mode = .off
  }
}

func fill() {
  if let value = maybe {
    count = value
  } else {
    maybe = 1
    point.y = true
  }
}
```

The run starts from every `maybe` value, including `Null`, and finishes with `128 states generated, 60 distinct states found, 0 states left on queue`.

## Generics

A generic function or struct is checked for the concrete types it is used with. Generic parameters are inferred at helper calls or written explicitly. Save this as `Generic.swift`:

```swift
struct Box<T> {
  var value: T
}

var box: Box<Int> = Box<Int>(value: 1)

func increment() {
  if box.value < 2 { box.value += 1 }
}

func atMostTwo() -> Bool { return box.value <= 2 }
```

Running `.build/debug/tla Generic.swift` reports no error and finds 2 distinct states. A generic function used with a concrete type is checked the same way:

```swift
private func identity<T>(_ value: T) -> T {
  return value
}

var count: Int = 0

func step() {
  if count < 2 { count = identity(count) + 1 }
}

func belowTwo() -> Bool { return count < 2 }
```

Running `.build/debug/tla GenericFail.swift` fails with exit status 12 at `count = 2`. Generic parameters can carry constraints inline (`struct Box<T: Equatable>`) or in a `where` clause (`func same<T>(_ a: T, _ b: T) -> Bool where T: Equatable`); a concrete type that does not satisfy a constraint is refused. A generic function or struct that is never used with a concrete type is skipped with a note, such as `generic struct 'Unused' is skipped: it is never used with a concrete type`.

## Protocols

A protocol declaration and conformance list are accepted so long as calls go through a concrete type. Save this as `Protocol.swift`:

```swift
protocol Counted {
  func bump()
}

final class Counter: Counted {
  var count: Int = 0

  func bump() {
    if self.count < 2 { self.count += 1 }
  }
}

var counter = Counter()

func advance() {
  counter.bump()
}

func atMostTwo() -> Bool { return counter.count <= 2 }
```

Running `.build/debug/tla Protocol.swift` reports no error and finds 3 distinct states. With `if self.count < 3` and `atMostTwo` changed to `counter.count <= 1`, the run fails at `counter = [count |-> 2]` with exit status 12.

A protocol used as a type, such as `item: any Counted`, is represented as a tagged record whose `tag` names the concrete conforming class and whose other fields are that class's fields. Assigning a conforming class value packs the tag, and calling a protocol method dispatches on the tag. Assigning a type that does not conform is refused with `type 'Bad' does not conform to protocol 'P'`.

An `extension` can supply a default method for a protocol, and a conforming class that does not define the method itself inherits the extension implementation. For example, `extension Runner { func tick() { if progress < 1 { progress += 1 } } }` makes `tick()` available on any class conforming to `Runner`.

## Non-escaping closures

Closures passed inline to `map`, `filter`, `reduce`, `contains(where:)`, `allSatisfy`, `first(where:)`, `firstIndex(where:)`, `count(where:)`, `min(by:)`, `max(by:)`, `sorted(by:)` and `forEach` on arrays, sets and dictionaries compile inline. A closure can also be passed to a helper whose parameter has a function type such as `(Int) -> Int`, and a named helper can be used as a closure argument to collection methods. `Set(...)` converts a mapped array or set back to a set. Save this as `Closures.swift`:

```swift
private func double(_ value: Int) -> Int { return value * 2 }
private func apply(_ value: Int, _ transform: (Int) -> Int) -> Int {
  return transform(value)
}

var values: [Int] = [1, 2, 3]
var numbers: Set<Int> = [2, 4]
var map: [Int: Int] = [1: 2, 2: 4]
var flag: Bool = false

func toggle() {
  flag = !flag
}

func checks() -> Bool {
  return values.first { $0 > 1 } == 2
    && values.map { $0 * 2 }.reduce(0) { $0 + $1 } == 12
    && apply(2) { $0 + 3 } == 5
    && values.map(double).count == 3
    && values.firstIndex(where: { $0 > 1 }) == 1
    && values.count(where: { $0 > 1 }) == 2
    && values.min(by: { $0 < $1 }) == 1
    && numbers.filter { $0 > 2 }.count == 1
    && Set(values.map { $0 * 2 }).contains(6)
    && map.contains { key, value in key == 2 }
}
```

Running `.build/debug/tla Closures.swift` reports no error and finds 2 distinct states. Change the sum to 10 and the run fails at the initial state because the closure result no longer matches. `forEach` accepts a body with one assignment to a state variable and folds it over the collection. An escaping closure, such as one stored in a local and passed later, is refused:

```text
Error: Escape.swift:4:7: escaping closures are not supported; pass a closure directly to map, filter, reduce, contains(where:), allSatisfy, first(where:), sorted(by:) or a function type parameter
```

## Members, aliases, defaults, and inout

A top-level `typealias` names another Swift type, helper parameters can have default values, and an `inout` parameter updates the caller's mutable variable; `&value` passes it. Structs and classes can declare computed properties and `static` members (`Type.method(...)` and `Type.property`), and nested types use dotted names such as `Outer.Inner`. For example:

```swift
typealias Count = Int

struct Box {
  var value: Count
  var doubled: Count { return self.value * 2 }
  static let offset: Count = 1
  static func add(_ value: Count = 2) -> Count { return value + Box.offset }
}

var box: Box = Box(value: 2)
var flag: Bool = false

func toggle() { flag = !flag }

func check() -> Bool { return box.doubled == 4 && Box.add() == 3 }
```

## Local variables and bounded loops

Locals are not state. A `var` local can be reassigned. A `for` loop whose bounds are constant is unrolled into one step per iteration; loops over runtime ranges and arrays use a recursive operator that returns the updated locals and assigns state once at the end of the action:

```swift
var count: Int = 0

func sum() {
  var total = 0
  for i in 0...2 {
    total += i
  }
  count = total
}
```

The file has 2 distinct states: the initial `count = 0` and the state `count = 3` after `sum`.

## A guard says when an action can run

A guard is an early return at the top of an action:

```swift
if toAlice && bob == 0 { return }
```

The `guard` statement works too:

```swift
guard bob > 0 else { return }
```

A call that returns without changing state isn't a step. So the guard says when `transfer` can run. From `alice = 0, bob = 2`, every transfer to bob returns early and produces no new state. Guards must come before any other statement in the function. Saved as `GuardBad.swift`:

```swift
// GuardBad.swift
var count: Int = 0

func increment() {
  count += 1
  if count > 2 { return }
}
```

Running `.build/debug/tla GuardBad.swift` gives:

```text
Error: GuardBad.swift:6:3: guard must appear before any other statement at the start of a function
```

## Run it

```shell
.build/debug/tla Bank.swift
```

```text
Starting... (2026-12-26 21:36:44)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 21:36:44.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 3.3E-19
5 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 2 and the 95th percentile is 2).
```

The run finds 3 distinct states: `(1, 1)`, `(0, 2)` and `(2, 0)`. The two balances always add up to 2.

## Remove the guard

Delete the two `if ... { return }` lines. Save the result as `BankBad.swift`:

```swift
var alice: Int = 1
var bob: Int = 1

func transfer(toAlice: Bool) {
  if toAlice {
    bob -= 1
    alice += 1
  } else {
    alice -= 1
    bob += 1
  }
}

/// @always
func noOverdraft() -> Bool { return alice >= 0 && bob >= 0 }
```

Running `.build/debug/tla BankBad.swift`, the run fails:

```text
Parsing file /BankBad.swift
Parsing file Integers.tla
Parsing file Naturals.tla
Parsing file Sequences.tla
Parsing file FiniteSets.tla
Parsing file TLC.tla
Parsing file SequencesExt.tla
Parsing file FiniteSetsExt.tla
Parsing file Folds.tla
Parsing file Functions.tla
Parsing file Bags.tla
Semantic processing of module Naturals
Semantic processing of module Integers
Semantic processing of module Sequences
Semantic processing of module FiniteSets
Semantic processing of module TLC
Semantic processing of module Folds
Semantic processing of module Functions
Semantic processing of module FiniteSetsExt
Semantic processing of module Bags
Semantic processing of module SequencesExt
Semantic processing of module BankBad
Linting of module Folds
Linting of module Functions
Linting of module FiniteSetsExt
Linting of module SequencesExt
Linting of module BankBad
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant noOverdraft is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ bob = 1
/\ alice = 1

State 2: <transfer(FALSE) line 16, col 22 to line 16, col 137 of module BankBad>
/\ bob = 2
/\ alice = 0

State 3: <transfer(FALSE) line 16, col 22 to line 16, col 137 of module BankBad>
/\ bob = 3
/\ alice = -1

4 states generated, 4 distinct states found, 1 states left on queue.
The depth of the complete state graph search is 3.
Finished in 00s at <time>
```

Without the guard, alice sends the same coin twice from a balance of 1. Each state names the call that produced it, with its argument.

The line and column after each action name point into the generated TLA+ module, not your file. The action that returns early without changing state makes no step: a call whose branches do not fire is simply not a transition, exactly because the guard isolates it.

## A state where no action runs

A deadlock is a state where every action returns early. TLA-swift does not report deadlock for a Swift file by default, because generated configurations set `CHECK_DEADLOCK FALSE`. Pass `-checkDeadlock` to make one fail the run:

```swift
var count: Int = 0
func start() {
  if count >= 1 { return }
  count += 1
}
```

```shell
.build/debug/tla Deadlock2.swift -checkDeadlock
```

```text
Error: Deadlock reached.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0

State 2: <start line 16, col 10 to line 16, col 48 of module Deadlock2>
count = 1

2 states generated, 2 distinct states found, 0 states left on queue.
```

The command exits with status 11. Without `-checkDeadlock`, the same file passes with 2 distinct states. A `.tla` module reports deadlock by default; see [Checking TLA+ files](/checking-tla).

Next, read [Invariants](/invariants) to see how `noOverdraft` is checked in each of those 3 states.
