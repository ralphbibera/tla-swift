# Proving

`tla tlapm` proves that an `@always` rule in Swift holds for every value, not only for the values that the model checker tries. It also checks the proofs in a TLA+ module.

A Swift proof covers calls that finish, whether they return or throw. It does not prove that calls never crash. A successful proof can coexist with an overflow or an invalid index.

## Prove a rule about global state

The proof shows that the rule holds for the initial values, and that every function that can change the state keeps it. Save the code as `Deposit.swift`.

```swift
var balance = 0
func deposit(_ amount: Int) {
  if amount > 0 { balance += amount }
}
```

Save the rule as `Rules.swift`.

```swift
/// @always
func solvent() -> Bool { balance >= 0 }
```

Run the proof with the provers installed.

```shell
tla tlapm Deposit.swift Rules.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
NOT COVERED by this result: code outside that sets balance directly
[INFO]: All 4 obligations proved.
```

The guard prevents negative deposits. Adding a large positive amount can still overflow. The proof covers the balance after a completed deposit.

The `NOT COVERED` line says that `balance` is a variable that other code can set to anything. Declare it `private(set) var` and the line goes away.

## Prove a rule about a struct

A rule that takes a struct holds for every value that its inits make and its members change. This account checks the balance too late. Save it as `Account.swift`.

```swift
struct Refusal: Error {}

struct Account {
  private(set) var balance: Int

  init(opening amount: Int) { balance = amount < 0 ? 0 : amount }

  mutating func deposit(_ amount: Int) {
    if amount > 0 { balance += amount }
  }

  mutating func withdraw(_ amount: Int) throws {
    balance -= amount
    if balance < 0 { throw Refusal() }
  }
}

/// @always
func solvent(_ account: Account) -> Bool { account.balance >= 0 }
```

```shell
tla tlapm Account.swift
```

A call that throws keeps what it wrote, so the proof fails. These are the main lines of the output:

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
[ERROR]: Could not prove or check:
[ERROR]: 1/6 obligations failed.
```

The output also shows the formula that failed, with one part for each path through `withdraw`. `arg0` is the amount and `arg1_balance` the balance before the call. Test the amount first:

```swift
    guard amount > 0, amount <= balance else { throw Refusal() }
    balance -= amount
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
[INFO]: All 6 obligations proved.
```

Swift gives a struct without an init of its own one that takes every stored property. Any balance can be passed to it, so write an init that keeps the rule. A property that other code can set must keep the rule for any value, and a note names it. An observer such as `didSet` is no protection: when a function that has the property as `inout` throws, Swift keeps the value and skips the observer.

## Prove a rule about a class

The class must be `final` and hold only values. Save this as `Counter.swift`.

```swift
final class Counter {
  private(set) var count = 0
  func add(_ amount: Int) { if amount > 0 { count += amount } }
}

/// @always
func counts(_ counter: Counter) -> Bool { counter.count >= 0 }
```

```shell
tla tlapm Counter.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
[INFO]: All 4 obligations proved.
```

A method that takes a second object of the class is refused, because the two could be the same object. So is a class with a `deinit` of its own. The proof assumes that calls on one object do not overlap in different threads.

## Prove a rule about a function

A rule with parameters that are not the state holds for every argument. Save this as `Clamp.swift`.

```swift
func clamp(_ x: Int, _ low: Int, _ high: Int) -> Int {
  x < low ? low : x > high ? high : x
}

/// @always
func inside(_ x: Int, _ low: Int, _ high: Int) -> Bool {
  low > high || (clamp(x, low, high) >= low && clamp(x, low, high) <= high)
}
```

```shell
tla tlapm Clamp.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
[INFO]: All 2 obligations proved.
```

Arguments for which the rule crashes are not covered.

## Prove a rule about each step

A rule that takes a struct twice compares the value before and after each call that the checker compares: members that can change it, functions that take it `inout`, and functions that take one value and return another. A call that changes nothing always passes. Save this as `Meter.swift`.

```swift
struct Meter {
  private(set) var reading: Int
  init() { reading = 0 }
  mutating func measure(_ amount: Int) { if amount > 0 { reading += amount } }
}

/// @always
func onlyGrows(_ before: Meter, _ after: Meter) -> Bool { before.reading <= after.reading }
```

```shell
tla tlapm Meter.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
Note: onlyGrows(_:_:) compares Meter before and after each call that changes it, and not any two values
[INFO]: All 4 obligations proved.
```

Assigning a new value from outside, as in `meter = Meter()`, is not a call and is not checked.

A rule about global variables compares them through a [`before` parameter](/invariants), in the same way.

## Prove a contract

A [contract](/invariants#contracts) holds for every call of a function, with any arguments and any state for which the `@always` rules of the file hold. Save this as `Till.swift`.

```swift
enum Refusal: Error { case funds }

struct Till {
  private(set) var coins: Int
  private(set) var sales = 0

  init() { coins = 0 }

  mutating func pay(_ amount: Int) throws {
    guard amount > 0, amount <= coins else { throw Refusal.funds }
    coins -= amount
  }
}

/// @contract pay modifies coins
func pays(
  _ amount: Int, _ outcome: Result<Void, any Error>, _ before: Till, _ after: Till
) -> Bool {
  switch outcome {
  case .success: after.coins == before.coins - amount
  case .failure: after.coins == before.coins
  }
}
```

```shell
tla tlapm Till.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
[INFO]: All 2 obligations proved.
```

A contract is refused if it says nothing about any of the values that the proof tries, because it returns `true` early for all of them.

A method of a final class can have a contract too. `before` and `after` are copies of the object, so the rule can compare their properties but not ask whether they are the same object. Save this as `Meter.swift`.

```swift
final class Meter {
  private(set) var total = 0
  init() {}
  func add(_ amount: Int) -> Int {
    total += amount
    return total
  }
}

/// @contract add modifies total
func adds(_ amount: Int, _ result: Int, _ before: Meter, _ after: Meter) -> Bool {
  after.total == before.total + amount && result == after.total
}
```

```shell
tla tlapm Meter.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
[INFO]: All 2 obligations proved.
```

A method that returns an object, or that takes another object of its class, is refused. The checker refuses every contract of a class.

### Use a contract in place of a call

A proof normally follows the code of every function that is called. It can't follow a function that calls itself, so there a contract stands for the call. The proof then knows only what the contract says, and it proves the contract once, from the code. Save this as `Triangle.swift`.

```swift
func triangle(_ size: Int) -> Int {
  size <= 0 ? 0 : size + triangle(size - 1)
}
func twice(_ size: Int) -> Int { triangle(size) + triangle(size) }

/// @contract triangle
func triangleIsPositive(_ size: Int, _ result: Int) -> Bool { result >= 0 }
/// @contract twice
func twiceIsPositive(_ size: Int, _ result: Int) -> Bool { result >= 0 }
```

```shell
tla tlapm Triangle.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
Note: contracts that are proved here stand for calls of triangle(_:)
[INFO]: All 4 obligations proved.
```

The proof does the same for code with too many paths to follow. A contract promises nothing for a call that starts while an `@always` rule is broken, or that an `@assume` leaves out. A function that always calls itself is refused.

## Prove a loop

A proof follows a loop with few turns, such as `for i in 0..<3`, turn by turn. For any other loop it shows that each turn keeps the rules about the state. Save this as `Open.swift`.

```swift
private(set) var total = 0
func add(_ times: Int) {
  var i = 0
  while i < times { total += 1; i += 1 }
}
/// @always
func counted() -> Bool { total >= 0 }
```

```shell
tla tlapm Open.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
Note: without a @loopInvariant, each turn of a loop in add(_:) must keep the rules, and the proof knows nothing else about its variables
assumed: each loop in add(_:) ends
[INFO]: All 4 obligations proved.
```

It also knows what a loop appends to an array, if each turn appends one element. If the proof needs to know more about a loop, say what holds at the start of each turn in a function with `@loopInvariant` and the name of the function that has the loop. Save this as `Loop.swift`.

```swift
private(set) var total = 0
func sum(_ count: Int) {
  for i in 0..<count { total += i }
}

/// @loopInvariant sum
func turn(i: Int) -> Bool { total >= 0 && i >= 0 }

/// @always
func positive() -> Bool { total >= 0 }
```

```shell
tla tlapm Loop.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
assumed: each loop that has a @loopInvariant ends
[INFO]: All 4 obligations proved.
```

The proof shows that the condition holds when the loop starts, and that each turn keeps it. After the loop it knows the condition, and that the loop has ended. It knows nothing else about variables that the loop changes, so a condition that is too weak makes the proof fail.

A parameter takes the variable of the same name. In a `for` loop over a range, `i` is the next number. A parameter of the struct or class that a method belongs to is its `self`, and `@loopInvariant Account.fill` names a method. Give a function with several loops one condition for each, in the order of the loops.

`tla Loop.swift` tests the condition too, at the start of each turn and when there is no turn left. It doesn't test it where a `break`, a `return` or an error leaves the loop. It stops with status 14 where the condition is false.

## Prove a rule about each element

Use `allSatisfy` or `contains(where:)` to say something about every element of an array. A loop in a rule is refused. Save this as `Cart.swift`.

```swift
struct Cart {
  private(set) var prices: [Int]
  private(set) var total = 0

  init() { prices = [] }

  mutating func add(_ price: Int) { if price >= 0 { prices.append(price) } }

  mutating func remove(at index: Int) { prices.remove(at: index) }

  mutating func sum() {
    var sum = 0
    for price in prices { sum += price }
    total = sum
  }
}

/// @loopInvariant Cart.sum
func turn(sum: Int, cart: Cart) -> Bool { sum >= 0 && cart.prices.allSatisfy { $0 >= 0 } }

/// @always
func fair(_ cart: Cart) -> Bool { cart.total >= 0 && cart.prices.allSatisfy { $0 >= 0 } }
```

```shell
tla tlapm Cart.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
assumed: each loop that has a @loopInvariant ends
[INFO]: All 8 obligations proved.
```

The loop needs both facts at the start of each turn: that the sum so far is not negative, and that no price is.

## Prove a rule about a set or dictionary

`contains`, `isEmpty`, `==`, `allSatisfy` and `contains(where:)` say something about a set, a dictionary, its keys or its values. Save this as `Stock.swift`.

```swift
private(set) var counts: [String: Int] = [:]
private(set) var closed: Set<String> = []

func add(_ name: String) {
  if !closed.contains(name) { counts[name, default: 0] += 1 }
}
func close(_ name: String) {
  closed.insert(name)
  counts[name] = nil
}

/// @always
func positive() -> Bool { counts.values.allSatisfy { $0 > 0 } }
/// @always
func closedIsEmpty() -> Bool { counts.allSatisfy { !closed.contains($0.key) } }
```

```shell
tla tlapm Stock.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
[INFO]: All 6 obligations proved.
```

A proof doesn't relate `count` to the elements, and it refuses a loop over a set or dictionary, because Swift gives its elements no order.

## State an assumption

`@assume` and the name of a function say what is true at each call from outside. Without a name, the condition is about the state before each call. Save this as `Till.swift`.

```swift
private(set) var cash = 0
func add(_ amount: Int) { cash += amount }

/// @assume add
func isPositive(amount: Int) -> Bool { amount > 0 }

/// @always
func solvent() -> Bool { cash >= 0 }
```

```shell
tla tlapm Till.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
assumed: isPositive(amount:) holds at each call of add(_:)
[INFO]: All 4 obligations proved.
```

Read the `assumed:` lines, because the proof holds only where they do. Calls inside the file are not trusted: a function that calls `add(-5)` makes the proof fail. An assumption that none of a few small values meets is refused, because the proof could say nothing.

The checker doesn't use `@assume`.

## What a Swift proof refuses

State, parameters and stored properties can be `Int`, `Bool`, `String`, and optionals, arrays, sets, dictionaries, enums, tuples and structs of these. The proof stops with an error that names the cause when it can't follow the code. It refuses:

- recursion without a contract, loops that never end, and loops over a set or dictionary
- array functions other than reading and writing elements, adding and removing them, `==`, `count`, `isEmpty`, `first`, `last`, `map`, `filter`, `reduce`, `forEach`, `allSatisfy` and `contains(where:)`
- what a `String` is made of, such as `count` or `hasPrefix`. A proof can compare and join strings.
- floating-point numbers, bitwise operators and unsigned comparisons
- `async` functions, generic functions, functions that do more than return a closure that they make, and closures as parameters of a function that other code can call
- unsafe pointers, classes with a superclass, and `_modify` accessors
- `assert` and `assertionFailure`, which do nothing in a release build
- an initial value that reads another variable, because Swift computes it when it is first used

Code that can change the state in a way that the proof can't follow is refused too, wherever it is in the files. The proof sees only the files that you pass.

This function is refused by name. Other code can run while an `async` function waits, and a proof that took the call as one step would miss that. Save it as `Later.swift`.

```swift
private(set) var sent = 0
func save() async {}
func send() async {
  sent += 1
  await save()
}
/// @always
func counted() -> Bool { sent >= 0 }
```

```shell
tla tlapm Later.swift
```

```text
TlaUnsupportedError: Later.swift: send() is async: other calls can run while it waits, which a proof doesn't cover. Check it with tla instead
```

A proof leaves out `@constraint`, `@view`, `@symmetric` and bounds such as `@range`, which only limit the search of the checker. It covers the states past them too. It also leaves out [temporal rules](/temporal-properties) and names each one. Save this as `Fair.swift`.

```swift
private(set) var stage = 0
/// @fair
func advance() { if stage < 3 { stage += 1 } }
/// @eventually
func finishes() -> Bool { stage == 3 }
/// @always
func ordered() -> Bool { stage >= 0 && stage <= 3 }
```

```shell
tla tlapm Fair.swift
```

```text
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
not proved: finishes, a property of behaviors, which tla checks
[INFO]: All 4 obligations proved.
```

A file with no `@always` or `@contract` rule is refused.

## Prover setup

The proof manager calls installed provers on your PATH. Use `tla tlapm --config` to inspect them. Z3 handles the arithmetic theorem below. Temporal reasoning can require LS4. See the [TLAPS releases](https://github.com/tlaplus/tlapm/releases) for backends.

## Prove a theorem

Save this module as `Sum.tla`. The theorem says that adding zero to a natural number changes nothing:

```tla
---- MODULE Sum ----
EXTENDS Integers, TLAPS

THEOREM \A n \in Nat : n + 0 = n
  BY Z3
====
```

Run the prover. `--threads 1` runs one prover at a time:

```shell
tla tlapm --threads 1 Sum.tla
```

```text
(* created new ".tlacache/Sum.tlaps/Sum.thy" *)
(* fingerprints written in ".tlacache/Sum.tlaps/fingerprints" *)
File "./Sum.tla", line 1, character 1 to line 6, character 4:
[INFO]: All 2 obligations proved.
```

The exit code is 0, and Z3 alone proves both obligations. The run stores its results in `.tlacache` in the current folder. The next run starts with `(* loading fingerprints in ".tlacache/Sum.tlaps/fingerprints" *)` and reuses them.

## Break the proof

Save this module as `Bad.tla`. Its theorem is false for every natural number:

```tla
---- MODULE Bad ----
EXTENDS Integers, TLAPS

THEOREM \A n \in Nat : n + 1 > n + 1
  BY Z3
====
```

```shell
tla tlapm --threads 1 Bad.tla
```

```text
File "./Bad.tla", line 5, characters 3-4:
[ERROR]: Could not prove or check:
           ASSUME Z3
           PROVE  \A n \in Nat : n + 1 > n + 1
File "./Bad.tla", line 1, character 1 to line 6, character 4:
[ERROR]: 1/2 obligations failed.
There were backend errors processing module `"Bad"`.
 tlapm ending abnormally with Failure("backend errors: there are unproved obligations")
```

The exit code is 3. The failed obligation is the `BY Z3` step on line 5. The output also includes the stack trace that tlapm prints when it stops.

## Obligation statuses

`TLA.prove` is an `async throws` function (`try await TLA.prove(spec)`) that returns a `ProveResult` with one `ProofObligation` for each obligation. Its `status` is `proved`, `trivial`, `failed` or `unsupported`, and the [API](/api) documents the fields. When `ProveOptions.cacheDirectory` is `nil` and `isCacheDisabled` is `false`, `TLA.prove` caches results in `.tla-proofs`, whereas the `tla tlapm` CLI defaults to `.tlacache` (overridable via `--cache-dir` or `TLAPM_CACHE_DIR`). The `tla tlapm` command prints the text and exit code of the run.

## Backends

The backends are the programs tlapm runs, found on your `PATH`. `tla tlapm --config` lists what it finds: Z3, cvc5, veriT, Yices, Zenon, Isabelle/TLA+, LS4, SPASS, E and Zipperposition. Options such as `--threads` are parsed by the front end.

## Next step

[Compatibility with TLC and tlapm](/tlc-compatibility) describes how far the checker and the proof front end follow the reference tools. [Limits](/limits) lists what is not supported yet.
