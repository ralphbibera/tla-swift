# Check your first file

Run `tla Checkout.swift CheckoutRules.swift` to check the original Swift code against a rule in a separate file. You need a Swift 6 toolchain with `swiftc` on your PATH.

You don't need a rule to look for crashes: `tla Checkout.swift` on its own calls every nonprivate function and reports an index out of range, a `nil` that is unwrapped or an overflow. [A crash fails the check](/invariants#a-crash-fails-the-check) shows an example. The rule below finds a bug that doesn't crash.

Save the app code as `Checkout.swift`.

```swift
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

Save the rule as `CheckoutRules.swift`. The `/// @always` tag asks the checker to test the rule in the initial state and after each call. A function that returns `Bool` without a rule tag is not a rule.

```swift
/// @always
func chargesOnce(_ checkout: Checkout) -> Bool {
  checkout.charges <= 1
}
```

## Reproduce the double charge

```shell
tla Checkout.swift CheckoutRules.swift
```

```text
state: Checkout
actions: Checkout.pay(), Checkout.finish(), Checkout.fail(_:)
rules: chargesOnce
NOT COVERED by this result: code in the module that calls Checkout.init(step:charges:error:)
tla-swift calls 4 of the 5 functions that can make or change Checkout: the lines above say why it calls none of the others
search: every order of up to 6 calls
Error: Invariant chargesOnce is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ step = "editing"
/\ charges = 0
/\ error = nil

State 2: <pay>
/\ step = "paying"
/\ charges = 0
/\ error = nil

State 3: <finish>
/\ step = "paid"
/\ charges = 1
/\ error = nil

State 4: <pay>
/\ step = "paying"
/\ charges = 1
/\ error = nil

State 5: <finish>
/\ step = "paid"
/\ charges = 2
/\ error = nil
```

The command exits with status 12. After the first `finish`, the step is `paid`. The guard in `pay` rejects only `paying`, so a second payment can start.

## Check the fix

Copy `Checkout.swift` to `Fixed.swift` and replace the guard in `pay` with `guard step == .editing else { return }`. Keep the rule unchanged.

```shell
sed 's/step != .paying/step == .editing/' Checkout.swift > Fixed.swift
```

```shell
tla Fixed.swift CheckoutRules.swift
```

```text
search: every order of up to 6 calls
Model checking completed. No error has been found.
21 states generated, 5 distinct states found, 0 states left on queue.
```

This run exits with status 0. It checked the listed actions with sampled arguments for up to six calls. It omitted the initializer that takes all three fields. See [Check your app code](/app-code) for how to read these limits.
