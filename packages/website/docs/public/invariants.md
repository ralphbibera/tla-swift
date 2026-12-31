# Invariants and checks

Put `/// @always` above a top-level function that returns `Bool`. A rule may only [read the state](#avoid-side-effects).

- With one state parameter, check the initial state and every reached state.
- With two parameters of the same state type, compare the state before and after a call.
- With no parameters, read global state.
- With one parameter named `before`, compare [global variables before and after a call](#compare-global-variables).
- Mark a rule `async` to read an actor from outside it: `func onceAtMost(_ shop: Shop) async -> Bool { await shop.sold <= 1 }`. It can await several actors. All reads see the same state, because a rule looks at one moment.
- With parameters of other types, check [every combination of sample values](#rules-about-plain-values).

To say what one call may change and return, write a [contract](#contracts).

A false invariant produces a [trace](/reading-a-failure) and exit status 12. A Boolean return type alone does not declare a rule. A rule tag in a plain `//` comment above a function that returns `Bool` stops the check.

Save this as `NoTag.swift`.

```swift
var n = 0
func step() { n += 1 }
func ok() -> Bool { n >= 0 }
```

```shell
tla NoTag.swift
```

```text
TlaError: tla-swift can't check this: no rule to check: put /// @always above a function that returns Bool
```

## Rules about plain values

A rule can take plain values and call your functions. The file needs no state. The checker tries every combination of the [sample values](/types-and-bounds) for the parameters, and `@range`, `@values` and `@maxLength` above the rule replace them.

Save this as `Biggest.swift`.

```swift
func biggest(_ a: Int, _ b: Int) -> Int { a > b ? a : a }
/// @always
func atLeastB(_ a: Int, _ b: Int) -> Bool { biggest(a, b) >= b }
```

```shell
tla Biggest.swift
```

```text
state: none, because no rule reads any
actions: none
rules: atLeastB
tried: atLeastB with a: -3...3; b: -3...3
search: only the values tried
Error: Invariant atLeastB is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
tried = <<>>

State 2: <atLeastB>
tried = [atLeastB |-> [a |-> -3, b |-> -2]]

9 states generated, 9 distinct states found, 7 states left on queue.
```

`tried` in the last state names the arguments that break the rule. The function returns `a` in both cases. A crash in the rule or in a function it calls also fails the check, and shows the arguments in the same way.

Return `b` in the second case and the rule passes. The `tried:` line lists the values, and the pass covers no others:

Save this as `BiggestFixed.swift`.

```swift
func biggest(_ a: Int, _ b: Int) -> Int { a > b ? a : b }
/// @always
func atLeastB(_ a: Int, _ b: Int) -> Bool { biggest(a, b) >= b }
```

```shell
tla BiggestFixed.swift
```

```text
state: none, because no rule reads any
actions: none
rules: atLeastB
tried: atLeastB with a: -3...3; b: -3...3
search: only the values tried
Model checking completed. No error has been found.
50 states generated, 50 distinct states found, 0 states left on queue.
```

The first state holds no arguments, so 50 states are 49 combinations. The `tried:` line lists every value that each parameter took. When there are more than 2,500 combinations, a `NOT COVERED` line says which ones were tried. Another such line names the functions that make a value of a parameter's type in a way that its inits can't.

A value that a rule returns `true` for right away is not checked. The checker refuses a rule that does this for every value it tries:

Save this as `Silent.swift`.

```swift
func half(_ n: Int) -> Int { n / 2 }
/// @always
func smaller(_ n: Int) -> Bool {
  guard n > 100 else { return true }
  return half(n) < n
}
```

```shell
tla Silent.swift
```

```text
state: none, because no rule reads any
actions: none
rules: smaller
tried: smaller with n: -3...3
search: only the values tried
TlaError: tla-swift can't check this: smaller says nothing about the values it was tried with, because it returns true early or no call finishes. Give it other values with @range or @values
```

A type with functions that change it, a class or an actor is state, so a rule that takes one is not a rule about plain values.

## Contracts

Put `/// @contract withdraw` above a top-level function that returns `Bool` to say what one call of `withdraw` does. The checker tests it for each call, in every state it reaches. The function takes these parameters, in this order:

1. The arguments of the call.
2. The outcome: the returned value, or a `Result` if the function can throw. Leave it out for a function that returns nothing.
3. The state before and after the call.

You can leave out the outcome or the states. The names are up to you. Bounds such as `@range` go above `withdraw`. The code is ordinary Swift and needs no import.

Save this as `Bank.swift`.

```swift
enum BankError: Error { case low(Int) }

struct Bank {
  private(set) var balance = 2
  init() {}
  mutating func withdraw(_ amount: Int) throws -> Int {
    if amount > balance { throw BankError.low(amount) }
    if amount > 0 { balance -= 1 }
    return balance
  }
}

/// @contract withdraw modifies balance
func withdrawn(
  _ amount: Int, _ result: Result<Int, Error>, _ before: Bank, _ after: Bank
) -> Bool {
  guard amount > 0 else { return true }
  switch result {
  case .success(let left):
    return left == after.balance && after.balance == before.balance - amount
  case .failure:
    return amount > before.balance && after.balance == before.balance
  }
}
```

```shell
tla Bank.swift
```

```text
state: Bank
actions: Bank.withdraw(_:)
rules: withdrawn
tried: withdrawn with amount: -3...3
search: every order of up to 6 calls
Error: Invariant withdrawn is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ tried = <<>>
/\ state = [balance |-> 2]

State 2: <withdraw_breaks_withdrawn(2) line 157, col 3 to line 164, col 255 of module Program>
/\ tried = [ withdrawn |->
      [ call |-> "withdraw",
        arguments |-> [amount |-> 2],
        alsoModified |-> {},
        returned |-> 1 ] ]
/\ state = [balance |-> 1]

9 states generated, 3 distinct states found, 1 states left on queue.
```

The last step names the broken contract. `tried` holds the call with its arguments and what it returned, and a call that threw has `threw` instead. The `state` lines show the state before and after. Here the withdrawal of 2 took 1.

Add `modifies` and the names of the properties or global variables that the call may change, separated by commas. Write `modifies nothing` for a call that changes none. If the call changes another one, the contract fails and `alsoModified` lists it. To say that a value stays the same in some cases only, compare it before and after, as the `.failure` case does.

A guard such as `amount > 0` states what the contract assumes. The checker refuses a contract if no call gets past its guards, as it does for `Silent.swift`. It doesn't check a call that a `precondition` in the function forbids.

A contract can also describe a function without state, a method that is not `mutating`, and a function that uses global variables. The rule reads the global variables as they are after the call, and `before` holds the earlier values.

### Compare global variables

Name a parameter `before` and give it a tuple with the names and types of the global variables you compare. This works in an `@always` rule, in a `@constraint` and in a contract.

Save this as `Meter.swift`.

```swift
var total = 0
var count = 0
func record(_ value: Int) {
  guard count < 2 else { return }
  total += value
  count += 1
}
/// @always
func onlyGrows(before: (total: Int, count: Int)) -> Bool {
  total >= before.total && count == before.count + 1
}
/// @contract record
func recorded(_ value: Int, before: (total: Int, count: Int)) -> Bool {
  total == (before.count < 2 ? before.total + value : before.total)
}
```

```shell
tla Meter.swift
```

```text
state: total, count
actions: record(_:)
rules: onlyGrows, recorded
tried: recorded with value: -3...3
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Error: Action property onlyGrows is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ G = [count |-> 0, total |-> 0]
/\ tried = <<>>

State 2: <record(-3) line 132, col 3 to line 134, col 18 of module Program>
/\ G = [count |-> 1, total |-> -3]
/\ tried = <<>>

2 states generated, 2 distinct states found, 0 states left on queue.
```

The first call records −3, one of the samples, so the total shrinks. Put `/// @range(0...3)` above `record` if no caller passes a negative value.

An `@always` rule with `before` checks the calls that change a global variable. A contract also checks the calls that change none.

Swift has no tuple with one label, so the checker rewrites `before: (total: Int)` before it compiles the file. If the Swift compiler must accept the file as it is, declare a struct such as `struct Before { let total: Int }` and take `before: Before`.

### What a contract can't describe

The checker refuses these and says why:

- async, generic and static functions, initializers, and functions with an `inout` parameter
- private functions, and names that several functions share
- methods of a class or an actor, and rules that read objects of a class, because the state before the call keeps only values
- methods of a struct in a file whose rules read global variables, and functions that use global variables in a file whose rules take a struct
- `modifies` for a function without state or for state that holds objects
- a check with async calls, and `-checkDeadlock` in a file that also has state and rules about plain values

A [proof](/proving) covers contracts and rules with `before` too, and also contracts for the methods of a final class. A random run with `-simulate` doesn't refuse a rule that never gets past its guards.

## Avoid side effects

A rule that changes the state would hide what it should find, so the checker refuses it. This rule overwrites the value that it should inspect.

Save this as `mut.swift`.

```swift
var count: Int = 0
func increment() { if count < 2 { count += 1 } }
/// @always
func small() -> Bool { count = 0; return true }
```

```shell
tla mut.swift
```

```text
TlaError: tla-swift can't check this: a rule may only read the state, and small() changes count
```

The same holds for `@constraint`, `@view`, `@refines`, contracts and loop invariants, and for a change inside a function, closure, setter or method that the rule calls. A rule may fill its own variables, a copy of a struct, and an object that it makes. When a rule makes an object of the same class as the state, the checker compares the state before and after the rule in every state it reaches.
