# Invariants and checks

TLA-swift evaluates an invariant in every state. An invariant must return `true`, and a function that changes state cannot be an invariant.

## An invariant must return true in every state

An invariant is a function that takes no parameters and returns a `Bool`. TLA-swift calls it in every state it reaches. The run fails in the first state where the function returns `false`.

This is the counter from [Check your first file](/quickstart) without its guard. Save it as `counter.swift`:

```swift
var count: Int = 0

func increment() {
  count += 1
}

/// @always
func small() -> Bool { return count < 3 }
```

`small` is the invariant. It reads state and changes nothing. A function that returns a `Bool` and assigns to a state variable, even one it sets back before it returns, could be an action or an invariant. TLA-swift stops at it and says so. Save this as `mut.swift`:

```swift
var count: Int = 0
func increment() { if count < 2 { count += 1 } }
/// @always
func small() -> Bool { count = 0; return true }
```

Running `.build/debug/tla mut.swift` gives:

```text
Error: mut.swift:4:6: function 'small' returns Bool and changes state; use a Void action or an invariant that changes no state
```

The run exits with status 255.

Check the counter with `.build/debug/tla counter.swift`. The run fails. The output from the first `Error:` line is:

```text
Error: Invariant small is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0

State 2: <increment line 37, col 14 to line 37, col 41 of module counter>
count = 1

State 3: <increment line 37, col 14 to line 37, col 41 of module counter>
count = 2

State 4: <increment line 37, col 14 to line 37, col 41 of module counter>
count = 3

4 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

The first line names the invariant. State 4 is the state where it returned `false`. The command exits with status 12.

## The passing run

Put the guard back as the first line of `increment`. Save this as `counter.swift`:

```swift
var count: Int = 0

func increment() {
  if count >= 2 { return }
  count += 1
}

/// @always
func small() -> Bool { return count < 3 }
```

Run the file again with `.build/debug/tla counter.swift`:

```text
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 0.0
3 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

`small` returned `true` in all 3 states. The command exits with status 0.

## A check must not throw

A check is an exported function that returns any value other than `Bool`. TLA-swift calls it in every reachable state, with every value of its parameters' types. A trap, such as an out-of-range array index or division by zero, fails the run with the trace that reached it instead of being ignored. A function that both changes state and returns a value stays an action; its result is ignored.

Save this as `Check.swift`:

```swift
var count: Int = 0
func increment() { if count < 2 { count += 1 } }
func sample() -> Int { return count }
```

Running `.build/debug/tla Check.swift` passes with 3 distinct states:

```text
Model checking completed. No error has been found.
4 states generated, 3 distinct states found, 0 states left on queue.
```

This check reads one item past the end of an array:

```swift
// CheckFail.swift
var items: [Int] = [1, 2]
var count: Int = 0
func increment() { if count < 2 { count += 1 } }
func sample() -> Int { return items[count] }
```

Running `.build/debug/tla CheckFail.swift` fails with exit status 12:

```text
Error: Invariant sample is violated.
Error: The behavior up to this point is:
3 states generated, 3 distinct states found, 0 states left on queue.
```

## Errors you throw yourself

The translator accepts `throws`, `throw`, `try` and `do`/`catch` in actions and private helpers. A throw ends the action. State changes made before the throw stay, as they do in Swift. An uncaught throw does not fail the run by itself; an invariant can reject the state it leaves behind.

Save this as `bank.swift`:

```swift
var balance: Int = 2

func withdraw(amount: Int) throws {
  if amount < 1 || amount > 2 { return }
  balance -= amount
  if balance < 0 { throw Error.insufficient }
}

func noOverdraft() -> Bool { return balance >= 0 }
```

Running `.build/debug/tla bank.swift` fails with status 12 because the second withdrawal throws after subtracting 2:

```text
Error: Invariant noOverdraft is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
balance = 2

State 2: <withdraw(1) line 37, col 21 to line 37, col 86 of module bank>
balance = 1

State 3: <withdraw(2) line 37, col 21 to line 37, col 86 of module bank>
balance = -1
```

An `if condition { throw ... }` before any state change acts as a precondition: it disables that action instead of creating a state. Wrap a throwing call in `do`/`catch` to run a handler after it throws. This version catches the helper's throw, sets `caught`, and passes:

```swift
var balance: Int = 2
var caught: Bool = false

private func take() throws {
  throw Error.insufficient
}

func step() {
  if !caught {
    do {
      try take()
    } catch {
      caught = true
      balance -= 1
    }
  }
}

func safe() -> Bool { return balance >= 0 }
```

Running `.build/debug/tla catch.swift` reports no error and finds 2 distinct states, including the state where `caught` is `true` and `balance` is 1. Change the invariant to `balance >= 2` and the run fails with that state in the trace.

When an `if` has a throw in one branch, statements after the `if` compile only for the branch that did not throw. Save this as `branch.swift`:

```swift
var count: Int = 0

func step() {
  if count > 0 { return }
  if count == 0 {
    count = 1
    throw Error.zero
  }
  count += 1
}

func atMostOne() -> Bool { return count <= 1 }
```

Running `.build/debug/tla branch.swift` passes: the throw leaves `count = 1` and skips the `count += 1`. Change the invariant to `count == 0` and it fails with `count = 1` in the trace.

## Write the invariant first

A passing run only says that the invariants you wrote held. It says nothing about a rule you didn't write down. State the rule your code must keep as a function before you trust a pass.

An invariant looks at one state at a time. To state a rule about a step or about the future, read [Temporal properties](/temporal-properties).
