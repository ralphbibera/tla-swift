# Finding a race

Two callers can both read zero, add one and write one. The repository example `examples/swift-source/Race.swift` models each read and write as a separate action. It checks that two completed writes leave the value at two.

Run it from the repository root. This excerpt shows the calls and the final state.

```shell
tla examples/swift-source/Race.swift
```

```text
Error: Invariant writesReflectValue is violated.
State 1: <Initial predicate>
State 2: <beginLeft line 192, col 3 to line 193, col 16 of module Program>
State 3: <beginRight line 197, col 3 to line 198, col 16 of module Program>
State 4: <commitLeft line 202, col 3 to line 203, col 16 of module Program>
State 5: <commitRight line 207, col 3 to line 208, col 16 of module Program>
G = [ leftBegan |-> TRUE,
  value |-> 1,
  leftRead |-> 0,
  leftPending |-> FALSE,
  rightBegan |-> TRUE,
  rightRead |-> 0,
  rightPending |-> FALSE,
  writes |-> 2 ]

29 states generated, 11 distinct states found, 3 states left on queue.
```

The command exits with status 12. Both reads happen before either write. Each commit uses its saved zero, so the second write loses the first increment.

The model explicitly allows a switch between the read and the write. To assess a real implementation, check whether another caller can run there.

## A race in async code

An actor runs one piece of code at a time, but it lets other calls in while a call waits. Here `buy` checks the stock, waits for the payment and then takes a ticket. Save this as `Tickets.swift`.

```swift
actor Tickets {
  private var left = 1
  private var sold = 0

  private func charge() async { await Task.yield() }

  func buy() async {
    if left == 0 { return }
    await charge()
    left -= 1
    sold += 1
  }

  /// @always
  func neverOversold() -> Bool { sold <= 1 }
}
```

```shell
tla Tickets.swift
```

This excerpt leaves out the variables that hold the waiting calls.

```text
actions: Tickets.buy()
search: every order of up to 6 calls
up to 2 calls of each async function at once, interleaved where an await can let other code run
Error: Invariant neverOversold is violated.
State 1: <Initial predicate>
/\ H = <<[left |-> 1, sold |-> 0, cls |-> "Tickets"]>>
State 2: <buy (call 1) starts>
/\ H = <<[left |-> 1, sold |-> 0, cls |-> "Tickets"]>>
State 3: <buy (call 2) starts>
/\ H = <<[left |-> 1, sold |-> 0, cls |-> "Tickets"]>>
State 4: <buy (call 1) resumes>
/\ H = <<[left |-> 0, sold |-> 1, cls |-> "Tickets"]>>
State 5: <buy (call 2) resumes>
/\ H = <<[left |-> -1, sold |-> 2, cls |-> "Tickets"]>>
```

The command exits with status 12. Both calls pass the check before either takes the ticket. Take it before the `await` instead, and save the result as `TicketsFixed.swift`.

```swift
actor Tickets {
  private var left = 1
  private var sold = 0

  private func charge() async { await Task.yield() }

  func buy() async {
    if left == 0 { return }
    left -= 1
    await charge()
    sold += 1
  }

  /// @always
  func neverOversold() -> Bool { sold <= 1 }
}
```

```shell
tla TicketsFixed.swift
```

```text
Model checking completed. No error has been found.
18 states generated, 13 distinct states found, 0 states left on queue.
```

`Task.yield()` stands for the wait. If `charge` had an empty body, the call would stay on the actor and nothing could run in between. The checker follows the Swift runtime here and reports no race.

## Calls that no order explains

A race can also show in what calls return. Put `@linearizable` above an actor or a class, and the checker runs overlapping calls again, one at a time, in every order. The check fails when no order gives the same results and the same final state. It needs no rule. Save this as `Ids.swift`.

```swift
/// @linearizable
actor Ids {
  private var count = 0

  func next() async -> Int {
    let id = count
    await Task.yield()
    count = (id + 1) % 3
    return id
  }
}
```

```shell
tla Ids.swift
```

```text
rules: Linearizable
Linearizable: some order of the calls, run one at a time, must give the results and the final state
Error: Invariant Linearizable is violated.
State 5: <next (call 2) resumes>
  returned |-> {<<<<"next", 2, <<>>>>, <<"ret", 0>>>>},
  orders |-> {} ]
```

The command exits with status 12. Both calls return 0, which no order allows. `returned` has the call that just ended with its result, and `orders` is empty once no order is left.

The check is off unless you ask for it, because correct code can fail it. A `load` that returns `false` while another `load` runs never does so when calls run one at a time. Objects are compared by what they hold, not by which object it is. The checker refuses a state that keeps objects in a set, a dictionary or an enum.

## Code outside an actor

An async function that belongs to no actor can run on two threads at once. The checker runs its code between two `await`s as one step, so it can't find a race there. It says so. Save this as `Stock.swift`.

```swift
final class Stock: @unchecked Sendable {
  private var left = 1
  private var sold = 0

  init() {}

  func buy() async {
    if left == 0 { return }
    left -= 1
    sold += 1
  }

  /// @always
  func neverOversold() -> Bool { sold <= 1 }
}
```

```shell
tla Stock.swift
```

```text
actions: Stock.buy()
NOT COVERED by this result: code between awaits is treated as one step, although it can run in parallel in Stock.buy()
Model checking completed. No error has been found.
```

Two threads can both read `left` as one here, so this pass doesn't show that the class is safe. Make it an actor, or protect the check and the update together.
