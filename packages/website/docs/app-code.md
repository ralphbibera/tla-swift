# Check your app code

You check a struct from an app without changing it. You write one rule in a second file, and TLA-swift looks for an order of calls that breaks it.

## The code

`Checkout.swift` is ordinary Swift. It has no tags and doesn't import TLA-swift:

```swift
// Checkout.swift
struct Checkout {
  enum Step { case editing, paying, paid }

  private(set) var step = Step.editing
  private(set) var charges = 0
  private(set) var error: String?

  mutating func pay() {
    guard step != .paying else { return }
    step = .paying
    error = nil
  }

  mutating func finish() {
    guard step == .paying else { return }
    charges += 1
    step = .paid
  }

  mutating func fail(_ message: String) {
    guard step == .paying else { return }
    error = message
    step = .editing
  }
}
```

## The rule

A rule is a top-level function that takes the state and returns a `Bool`. Put `/// @always` above it. The type of its parameter tells TLA-swift what to check. Save this as `CheckoutRules.swift`:

```swift
// CheckoutRules.swift
/// @always
func chargesOnce(_ checkout: Checkout) -> Bool {
  checkout.charges <= 1
}
```

A rule with two parameters of the same type compares the state before and after each call:

```swift
/// @always
func neverUncharges(_ before: Checkout, _ after: Checkout) -> Bool {
  after.charges >= before.charges
}
```

Code in the same module can also call functions that aren't public. For a library, add `/// @public` to the rule file and only the public functions are called.

## Run it

Pass both files:

```shell
tla Checkout.swift CheckoutRules.swift
```

```text
state: Checkout
actions: Checkout.pay(), Checkout.finish(), Checkout.fail(_:)
rules: chargesOnce
NOT COVERED by this result: code in the module that calls Checkout.init(step:charges:error:)
search: every order of up to 6 calls
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant chargesOnce is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
state = [step |-> [t |-> "editing"], error |-> [t |-> "none"], charges |-> 0]

State 2: <pay line 157, col 3 to line 158, col 21 of module Program>
state = [step |-> [t |-> "paying"], error |-> [t |-> "none"], charges |-> 0]

State 3: <finish line 162, col 3 to line 163, col 21 of module Program>
state = [step |-> [t |-> "paid"], error |-> [t |-> "none"], charges |-> 1]

State 4: <pay line 157, col 3 to line 158, col 21 of module Program>
state = [step |-> [t |-> "paying"], error |-> [t |-> "none"], charges |-> 1]

State 5: <finish line 162, col 3 to line 163, col 21 of module Program>
state = [step |-> [t |-> "paid"], error |-> [t |-> "none"], charges |-> 2]
```

The command exits with status 12. The second `pay` runs after the first payment finished, so the customer is charged twice. Change the guard in `pay` to `step == .editing` and no order of calls breaks the rule.

In a trace, an enum value or an optional is written as `[t |-> "case", v |-> payload]`.

## Files in a Swift package

Pass the path of a file inside a package and TLA-swift builds the package first, with the package's own compiler flags. It also follows calls into other modules of the same package. Build products go to your cache folder and not to the package. The rule file can stay outside the package.

## How it reads your code

TLA-swift asks the Swift compiler for its intermediate form (SIL) and translates that to TLA+. The compiler has already resolved types, overloads, `guard`, `defer`, copies of values and overflow checks, so the model follows what the compiler produced.

- **State:** the type of the rule's parameter. TLA-swift starts from every `init` that other code can call. Swift also makes an init that sets every stored property, which only the same module can call. It's left out when the type has another init, and the `NOT COVERED` line above says so.
- **Actions:** the mutating functions that aren't private. TLA-swift calls them with sample values for each parameter.
- **Values that only your code can make:** if a function returns a token whose `init` is private, TLA-swift passes only tokens that earlier calls returned.
- **Traps:** a failed `precondition` that comes before any change skips the call. An index out of range or an overflow in the middle of a call fails the run.

## What a pass means

A pass means that no order of up to 6 calls breaks the rule, with the sample values that were tried. Raise the number with `-calls`:

```shell
tla -calls 8 Checkout.swift CheckoutRules.swift
```

Read the lines that start with `NOT COVERED by this result:`. They name each function that TLA-swift left out and the reason. A bug in one of them isn't found. When nothing can be checked, the run stops with `tla-swift can't check this:` and a status that isn't 0.

These are not covered:

- Tasks, actors and code that runs at the same time.
- Integers outside 32 bits, and decimals that aren't a multiple of 1/1024 below about 2 million. The run stops instead of rounding.
- Bugs that need a mix of values that wasn't tried. A parameter with many fields gets only a few sample values.
- Sets, dictionaries and array comparisons of a type that defines its own `==`.
- Iterating over a `Set` or a `Dictionary`, whose order Swift doesn't define.
- Code in other packages and in system frameworks, apart from the common parts of the standard library and Foundation.

## Next step

[Invariants and checks](/invariants) helps you decide which rules to write. To model several processes that interleave, continue with [Finding a race](/finding-a-race).
