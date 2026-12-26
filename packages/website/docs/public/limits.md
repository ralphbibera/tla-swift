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

The 7 states are the levels from -3 to 3. If the model actually produces a value outside the bounds, the generated `ModuleTypes` invariant fails and the run exits with status 12, so an out-of-range value is reported rather than silently ignored. There is no literal-union type and no flag to widen the range for a parameter yet: an `Int` parameter always takes -3 to 3.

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

A model needs a finite number of states. In TLA-swift the state domains already bound every variable, so an unguarded counter does not run forever; it fails when it leaves the bounds:

```swift
var count: Int = 0

func increment() {
  count += 1
}
```

Run:

```shell
.build/debug/tla endless.swift
```

```text
Starting... (2026-12-26 21:35:03)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 21:35:03.
Error: Invariant ModuleTypes is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0

State 2: <increment line 15, col 14 to line 15, col 41 of module endless>
count = 1

State 3: <increment line 15, col 14 to line 15, col 41 of module endless>
count = 2

State 4: <increment line 15, col 14 to line 15, col 41 of module endless>
count = 3

State 5: <increment line 15, col 14 to line 15, col 41 of module endless>
count = 4

5 states generated, 5 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 5.
```

Give every action that grows the state a guard, or keep the values within -3..3.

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

A call to a function that does not exist still fails when the file is compiled. Other unsupported constructs are rejected the same way when the translator reads them: a parameter on an invariant (`function parameters are not supported for properties yet`), `throws` (`expected '{', found 'throws'`), and an unknown doc tag one typo away from a known one, such as `@eventualy` (`Unknown tag: @eventualy`).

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
Error: Invariant keepsTotal is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ alice = 2
/\ bob = 2

State 2: <transfer line 15, col 13 to line 15, col 67 of module bank2>
/\ alice = 1
/\ bob = 2

2 states generated, 2 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
```

The same holds for a separate model. A pass covers the model you ran and nothing beyond it.

Next, read [Finding a race](/finding-a-race) for a worked model from start to finish.
