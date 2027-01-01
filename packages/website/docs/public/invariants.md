# Invariants and checks

Put `/// @always` above a top-level function that returns `Bool`. A rule may only [read the state](#avoid-side-effects).

- With one state parameter, check the initial state and every reached state.
- With two parameters of the same state type, compare the state before and after a call.
- With no parameters, read global state.
- With one parameter named `before`, compare [global variables before and after a call](#compare-global-variables).
- Mark a rule `async` to read an actor from outside it: `func onceAtMost(_ shop: Shop) async -> Bool { await shop.sold <= 1 }`. It can await several actors. All reads see the same state, because a rule looks at one moment.
- With parameters of other types, check [every combination of sample values](#rules-about-plain-values).

To say what one call may change and return, write a [contract](#contracts).

A false invariant produces a [trace](/reading-a-failure) and exit status 12. A rule tag in a plain `//` comment above a function that returns `Bool` stops the check.

## A crash fails the check

You don't need a rule to find a crash. Besides the functions that change the state, the checker calls the functions, methods, computed properties and subscripts that only read it. It calls them in every state it reaches, with every combination of [sample values](/types-and-bounds). The check fails when a call reads an index out of range, unwraps `nil`, overflows, divides by zero or reaches `fatalError`.

Save this as `Newest.swift`.

```swift
var items = [1, 2]
func drop() { if !items.isEmpty { items.removeLast() } }
func newest() -> Int { items[items.count - 1] }
```

```shell
tla Newest.swift
```

```text
state: items
actions: drop()
rules: none, so only a crash fails this check. To add one, put /// @always above a function that returns Bool
called in every state to find a crash: newest()
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Error: The first argument of Assert evaluated to FALSE; the second argument was:
"Swift traps: Index out of range in newest()"
Error: The behavior up to this point is:
State 1: <Initial predicate>
items = <<1, 2>>

State 2: <drop>
items = <<1>>

State 3: <drop>
items = <<>>
```

The second line of the error names the call and its arguments, and the trace says how to get there. Two calls of `drop` empty the list, and `newest` then reads index −1. The command exits with status 14. Return 0 for an empty list and the check passes.

A function that uses no state is called once with each combination of values, and there is no trace.

Save this as `FirstTwo.swift`.

```swift
func firstTwo(_ xs: [Int]) -> Int { xs[0] + xs[1] }
```

```shell
tla FirstTwo.swift
```

```text
state: none
actions: none
rules: none, so only a crash fails this check. To add one, put /// @always above a function that returns Bool
called with each value tried to find a crash: firstTwo(_:)
search: only the values tried
Error: Evaluating assumption line 46, col 8 to line 46, col 16 of module Program failed.
The first argument of Assert evaluated to FALSE; the second argument was:
"Swift traps: Index out of range in firstTwo(<<>>)"
```

`<<>>` is the empty array. The command exits with status 10. The check stops at the first crash, so run it again after a fix.

### What is called

Without a rule, the checker looks at each of these on its own, and prints `Checking` with the name when there are several:

- the global variables that nonprivate functions use
- each nonprivate class and actor, and each struct or enum that a function changes, from its inits. A generic one is checked with `Int`, and a class together with its subclasses
- all other functions, methods, computed properties and inits, with sample values for everything they take, and the values of default arguments

The exit status is the first one that isn't 0. In a package, the result is about the files you name. If only some of their functions can be called, a line in front of the result says how many:

```text
tla-swift checks 2 of the 4 functions in Till.swift that code outside can call: the lines above say why it checks none of the others
```

If none of them can be called, the check ends with status 75 and not with a pass.

With a rule, the checker looks at the state of the rule only. It also calls the functions that read this state, so a crash in one of them fails the check even if every rule holds. With rules about plain values, it calls the functions that no rule uses. The others run only with the values of the rules, and the output names them.

In a file with rules about several states, each function without state belongs to one check: that of the global variables calls every top-level function, and that of the plain values calls the rest. A line that starts with `not called, because no rule is about what they use` names what no check calls. Run `tla` on the file without the rules to look for crashes there.

Private functions are not called on their own. The output lists what was called and what can't crash. A `NOT COVERED` line names each other part:

- setters and property observers of values that code outside can set
- closures that a variable or property holds, and first values that no function reads
- `hash(into:)` and `hashValue` that you wrote
- functions that are async without state, or that take an `inout` parameter, a generic type with other arguments than `Int`, or a value that the checker can't make
- types that can't be a state, such as a subclass of a generic class

If no function can be called at all, the command exits with status 255. If a call reaches code that the checker can't follow, the search starts again without that function and names it.

### Say what a function needs

An index that is out of range counts as a crash even if no caller passes it. If the caller must take care of that, say so with a `precondition` at the start of the function. The checker then leaves out the calls that it forbids, and names the function in a line that starts with `not called when a precondition forbids it`. A function of yours that breaks the precondition of another one still crashes. You can also choose the values with `@range`, `@values` or `@maxLength`, or make the function private.

### Errors that a function throws

An error that a function throws is not a crash. The output names the functions that can throw, in a line that starts with `an error that these throw`.

Put `/// @neverThrows` above a function or an `init` that must not throw for any value and in any state.

Save this as `Parse.swift`.

```swift
enum ParseError: Error { case empty }

/// @neverThrows
func parse(_ text: String) throws -> Int {
  if text.isEmpty { throw ParseError.empty }
  return 10 / text.count
}
```

```shell
tla Parse.swift
```

```text
rules: none, so only a crash or a forbidden error fails this check. To add one, put /// @always above a function that returns Bool
an error that these throw fails the check: parse(_:)
called with each value tried to find a crash: parse(_:)
Error: Evaluating assumption line 70, col 8 to line 70, col 16 of module Program failed.
The first argument of Assert evaluated to FALSE; the second argument was:
"Swift throws ParseError.empty in parse("")"
```

The command exits with status 10, or 14 when the function belongs to a state. An `async` function that belongs to a state is checked too, and an error that it throws after an `await` counts. `-strictThrows` holds every function that the check calls to this rule.

- An error that the function catches itself, or turns into `nil` with `try?`, isn't thrown. `try!` crashes.
- A contract that allows the error doesn't allow it here.
- A `rethrows` function throws only what the closure of its caller makes it throw. `-strictThrows` leaves it out and names it, and the tag on it is refused.
- When a function that is only `throws` passes on the error of a closure, that counts, because the check also tries closures that throw.
- Swift drops the error of a `Task { }` when nothing reads the value of the task. The check doesn't find that, and a `NOT COVERED` line says so.
- The check refuses the tag on a function that it doesn't call, that can't throw, or that shares its name with another one that throws.
- A [proof](/proving) doesn't cover the tag, and says so.

### Add a rule

A Boolean return type alone doesn't make a function a rule. This check passes, but only because nothing crashes.

Save this as `NoTag.swift`.

```swift
var n = 0
func step() { if n < 5 { n += 1 } }
func ok() -> Bool { n < 3 }
```

```shell
tla NoTag.swift
```

```text
state: n
actions: step()
rules: none, so only a crash fails this check. To add one, put /// @always above a function that returns Bool
not called because nothing in them can crash: ok()
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Model checking completed. No error has been found.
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

State 2: <atLeastB(-3, -2)>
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

A rule can make objects of its own, as in `let cell = Cell(); cell.set(n); return cell.n == n`.

A rule about global variables can take plain values too. It is checked for each of them in every state, and a failure names the first one that breaks it:

Save this as `Room.swift`.

```swift
private(set) var guests = 0
func enter() { if guests < 3 { guests += 1 } }
/// @always
func hasRoom(_ more: Int) -> Bool { guests + more < 6 }
```

```shell
tla Room.swift
```

```text
state: guests
actions: enter()
rules: hasRoom
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Error: Invariant hasRoom is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
guests = 0

State 2: <enter>
guests = 1

State 3: <enter>
guests = 2

State 4: <enter>
guests = 3

hasRoom(3) is false

4 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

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
balance = 2

State 2: <withdraw(2) breaks withdrawn>
/\ balance = 1
/\ tried = [ withdrawn |->
      [ call |-> "withdraw",
        arguments |-> [amount |-> 2],
        alsoModified |-> {},
        returned |-> 1 ] ]

9 states generated, 3 distinct states found, 1 states left on queue.
```

The last step names the broken contract. `tried` holds the call with its arguments and what it returned, and a call that threw has `threw` instead. The `balance` lines show the state before and after. Here the withdrawal of 2 took 1.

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
/\ total = 0
/\ count = 0

State 2: <record(-3)>
/\ total = -3
/\ count = 1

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
- `modifies` for a function without state or for state that holds objects
- a check with async calls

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
