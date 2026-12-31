---
name: tla
description: Use tla-swift to model-check or prove Swift code and TLA+ specs. Use to verify invariants, find race conditions or actor reentrancy bugs, check liveness failures, compare functions, or explain a counterexample.
---

# TLA

`tla` compiles Swift with `swiftc`, translates the result to TLA+ and searches it for a sequence of calls that breaks a rule. It runs without the JVM. It needs `swiftc` on `PATH`.

## Install

If `tla` is not on `PATH`, install the release binary (macOS arm64, Linux x86_64, Linux arm64):

```sh
curl -fsSL https://ralphbibera.github.io/tla-swift/install.sh | sh
```

Or run `swift build -c release` in a clone of [the repository](https://github.com/ralphbibera/tla-swift) and use `.build/release/tla`.

## Write the rule

Leave the code under test unchanged and put the rules in a separate file. A rule is a top-level function that returns `Bool`, with a tag in a `///` comment above it. A tag in a `//` comment above such a function is refused.

```swift
/// @always
func chargesOnce(_ checkout: Checkout) -> Bool { checkout.charges <= 1 }
```

```sh
tla Checkout.swift CheckoutRules.swift
```

- A rule with one parameter checks that struct, enum, class or actor. With two parameters of the same type it compares the states before and after a call. With none it reads global variables. All rules of one run must take the same state.
- For a type, `tla` starts from its inits and from functions that return it. It calls its mutating methods, functions that take it `inout`, and methods that change an object it holds. For global variables, it calls every nonprivate top-level function. Make a helper `private` if callers can't call it.
- For a race, write each read and each write as its own function, or check an `actor`. Up to two async calls run at the same time and switch at each `await`.

| Tag | Meaning |
| --- | --- |
| `@always` | True in every state, or for every call when it takes two states |
| `@eventually`, `@alwaysEventually`, `@eventuallyAlways`, `@leadsTo other` | Rules about the future. They need global variables or a type with at most 10,000 states |
| `@fair`, `@strongFair` | On an action: it runs if it stays, or keeps becoming, possible |
| `@range(0...9)`, `@values(1, 5)`, `@maxLength(3)` | On an action: the arguments to try. `@range(x: 0...9)` names one parameter |
| `@constraint` | Stop the search where this is false. It can hide a violation |
| `@view` | States with the same result count as one. It can hide a violation |
| `@symmetric` | On an enum whose cases are interchangeable. It can hide a violation if code singles one out |
| `@refines Abstract.swift` | The function maps this state to a simpler program, whose steps it must follow. A `.tla` file works too |
| `@public` | Call only public functions |
| `@skipsCrashes` | Ignore calls that crash |

## Read the result

Read every line above `Starting...` before you trust a pass:

- `actions:` lists what was called, and `starts:` lists the first states when there are several. Check that they include the code you care about.
- `NOT COVERED by this result:` names a function that was not called, or values that were not tried. Report each one.
- `tla-swift calls 2 of the 3 functions` counts what was skipped.
- `not called when a precondition forbids it:` names actions whose `precondition` was taken as a promise of the caller.
- `search:` gives the bound. A type is checked for every order of up to 6 calls. Change it with `-calls 8`.

Without a tag, an `Int` is tried from -3 to 3, a `UInt` from 0 to 3, a `String` as `""`, `"a"` and the literals of the code, a floating-point number as -1, 0, 0.5 and 1, and an array with up to 3 elements. Structs take every combination of their fields. When that is too many, a `NOT COVERED` line says what was tried.

| Exit status | Meaning |
| --- | --- |
| 0 | No violation within the bounds above |
| 12 | A rule is false. The trace lists the calls in order |
| 13 | A rule about the future, or about two states, is false |
| 14 | A call crashes: an index out of range, a division by zero, an overflow |
| 255 | The code or a tag can't be checked. The message says why. This is not a pass |

For a failure, map each step of the trace to the app's code, and decide whether the code or the rule is wrong. If you fix the code, add a regression test and run `tla` again.

## Limits

- These are refused or left out with a reason: `for` loops over a `Set` or `Dictionary`, `sorted(by:)`, `weak` references, calls through `any P`, and string subscripts.
- `deinit` doesn't run.
- The state of an async check must be a class, an actor or global variables.

## Keep the check honest

- Never weaken a rule or add a guard to make a run pass.
- Add `@fair` only when the system guarantees that the action runs.
- Say which files, rules, bounds and `NOT COVERED` lines a pass depends on.

## Other commands

```sh
tla Sources/MyCore                   # every Swift file in a folder
tla -frame Counter.swift             # print the TLA+ module first
tla sil -out generated Counter.swift # save the TLA+ module
tla same old.swift:clamp new.swift:clamp # look for an input where two functions differ
tla tlapm Ledger.swift               # prove @always rules over global variables with Z3
tla Lamp.tla -config Lamp.cfg        # check a TLA+ module
```

`tla same` exits with 0 only when it tried every input. For an `Int` it can't, so it exits with 75 when it finds no difference. `tla tlapm` treats `Int` as unbounded and doesn't prove that calls never crash. TLC options take one dash, such as `-help`.

## Docs

`https://ralphbibera.github.io/tla-swift/llms.txt` links every page as Markdown. Start with [Types and bounds](https://ralphbibera.github.io/tla-swift/types-and-bounds.md), [Limits](https://ralphbibera.github.io/tla-swift/limits.md) and the [CLI reference](https://ralphbibera.github.io/tla-swift/cli.md). If the docs and the installed command disagree, trust the command.
