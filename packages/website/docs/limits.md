# Limits

A passing run leaves four things unsaid. This page covers bugs outside the bounds, models too large to search, code TLA-swift doesn't translate, and rules you never wrote down.

## A bug outside the bounds isn't found

TLA-swift tries a finite list of values for each Swift type. An `Int` takes the integers from -3 to 3, and a `String` takes `""`, `"a"` and `"b"`. A bug that needs another value stays hidden. Save this as `Bound.swift`:

```swift
var level: Int = 0

func setLevel(next: Int) {
  level = next
}

/// @always
func belowFive() -> Bool { return level < 5 }
```

`setLevel(5)` breaks `belowFive` if a caller passes 5, and `setLevel(next: 5)` is impossible here because the parameter domain stops at 3. Running `.build/debug/tla Bound.swift` passes anyway:

```text
50 states generated, 7 distinct states found, 0 states left on queue.
```

The 7 states are the levels from -3 to 3 because the parameter and initial value are chosen from the `Int` list. A state variable with an initial value is not limited to that list: if an action computes a value outside it, the state holds that value and the run continues. There is no literal-union type and no flag to widen the range for a parameter yet: an `Int` parameter always takes -3 to 3.

A pass means no violation exists within the values TLA-swift tried. [Types and bounds](/types-and-bounds) lists those values. Keep the boundary values of your code inside the range you model.

A proof has no such range. `tla tlapm` forwards TLA+ modules to an installed TLAPS `tlapm`; it does not translate or prove Swift files, and there is no Swift proof translator. [Proving TLA+](/proving) covers what exists.

## The state count grows with every type you widen

TLA-swift visits every reachable state, so the run time follows the number of states. This queue holds up to 3 items:

```swift
enum Item {
  case zero, one, two, three
}

var queue: [Item] = []

func push(item: Item) {
  if queue.count >= 3 { return }
  queue.append(item)
}

func pop() {
  if queue.isEmpty { return }
  queue.removeFirst()
}

func bounded() -> Bool { return queue.count <= 3 }
```

The distinct state count for three versions of the file:

| Values of `item` | Longest queue | Distinct states |
| --- | --- | --- |
| `Bool`, 2 values | 3 | 15 |
| `Item`, 4 cases | 3 | 85 |
| `Int`, 7 values | 3 | 400 |

Each extra item value and each extra slot multiplies the count. Keep each type as narrow as the bug you are looking for allows.

## State that never stops growing

A model needs a finite number of states. Since a state variable with an initial value is not limited to the `-3..3` list, this counter has no finite bound:

```swift
var count: Int = 0

func increment() {
  count += 1
}
```

Running `.build/debug/tla endless.swift` computes `count = 0`, then `1`, `2`, `3`, and keeps going; it does not finish on its own. Stop it and give every action that grows the state a guard:

```swift
var count: Int = 0

func increment() {
  if count >= 3 { return }
  count += 1
}
```

The guarded model passes with 4 distinct states (`0`, `1`, `2`, `3`).

## Each class holds at most 3 instances

A shared class instance is stored in a hidden heap. TLA-swift allows at most 3 instances of each class in one state, and stops creating new ones when the bound is full. Instances that are no longer reachable from the state variables are dropped and the remaining ids are renumbered after every step, so temporary objects do not grow the state space. A weak property is cleared to `nil` when its target is no longer reachable.

Save this as `BoundNodes.swift` and run `.build/debug/tla BoundNodes.swift`. The chain reaches 3 nodes and then stops at the bound:

```swift
final class Node {
  var value: Int = 0
  var next: Node? = nil
}
var head = Node()
var count: Int = 0

func add() {
  if count < 5 {
    let node = Node()
    node.next = head
    head = node
    count += 1
  }
}

func small() -> Bool { return count <= 5 }
```

```text
TLA-swift allows at most 3 instances of each class; a check that reaches the bound stops creating new ones
Model checking completed. No error has been found.
7 states generated, 6 distinct states found, 0 states left on queue.
```

`deinit`, class inheritance and overrides, and closures that capture `self` are refused with the file, line and reason. They are not modeled.

## Code TLA-swift doesn't call

TLA-swift skips an exported action whose parameter type it cannot list and still checks the rest. Save this as `Skip.swift`:

```swift
var count: Int = 0
func good() { if count < 3 { count += 1 } }
func bad(value: Double) { count = 0 }
```

Running `.build/debug/tla Skip.swift` prints:

```text
TLA-swift calls no bad: its parameter 'value' takes values TLA-swift can't list: unsupported type 'Double'
TLA-swift checks 1 of the 2 functions that Skip.swift exports: the lines above say why it calls none of the others
```

The run still checks `good` and exits with status 0. A file where every function is skipped exits with status 75.

A call to a function that does not exist still fails when the file is compiled. Other unsupported constructs are rejected the same way when the translator reads them, such as an unknown doc tag one typo away from a known one, `@eventualy` (`Unknown tag: @eventualy`). Invariant parameters are supported and quantify over the parameter bounds.

A file with no action at all is also rejected. Saved as `Empty.swift`:

```swift
var mode: Bool = false
```

Running `.build/debug/tla Empty.swift` gives:

```text
Error: Empty.swift:1:1: the Swift source declares no action functions
```

## Integer overflow and truncating division

Swift's `Int` is 32 bits wide, so an expression that leaves the `Int32` range fails the check instead of wrapping:

```swift
var count: Int = 0
func overflow() {
  count = 2147483647 + 1
}
```

Running `.build/debug/tla Overflow.swift` reports `Error: Overflow when computing 2147483647+1` and exits with status 255.

Division truncates toward zero as in Swift. The generated helpers make `-3 / 2` equal to `-1` and `-3 % 2` equal to `-1`, rather than using TLA+'s floor division. Division by zero fails the check.

## The run is only as good as your invariants

TLA-swift checks the actions and invariants you wrote and nothing else. This transfer loses money, because it never credits `bob`:

Save this as `bank.swift`:

```swift
var alice: Int = 2
var bob: Int = 2

func transfer() {
  if alice < 1 { return }
  alice -= 1
}

/// @always
func noOverdraft() -> Bool { return alice >= 0 && bob >= 0 }
```

The run with `.build/debug/tla bank.swift` passes with 3 distinct states. No balance goes below zero, and that is all `noOverdraft` asks. Add the rule that was missing. Save this as `bank2.swift`:

```swift
var alice: Int = 2
var bob: Int = 2

func transfer() {
  if alice < 1 { return }
  alice -= 1
}

/// @always
func noOverdraft() -> Bool { return alice >= 0 && bob >= 0 }

/// @always
func keepsTotal() -> Bool { return alice + bob == 4 }
```

Running `.build/debug/tla bank2.swift` gives:

```text
Parsing file /bank2.swift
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
Semantic processing of module bank2
Linting of module Folds
Linting of module Functions
Linting of module FiniteSetsExt
Linting of module SequencesExt
Linting of module bank2
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant keepsTotal is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ bob = 2
/\ alice = 2

State 2: <transfer line 16, col 13 to line 16, col 67 of module bank2>
/\ bob = 2
/\ alice = 1

2 states generated, 2 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
Finished in 00s at <time>
```

The same holds for a separate model. A pass covers the model you ran and nothing beyond it.

Next, read [Finding a race](/finding-a-race) for a worked model from start to finish.
