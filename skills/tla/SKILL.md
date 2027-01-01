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

## Look for crashes first

`tla Checkout.swift` needs no rule. It calls every nonprivate function, method, computed property and subscript in every state it reaches, and fails if one reads an index out of range, unwraps `nil`, overflows, divides by zero or reaches `fatalError`. The message names the call, such as `Swift traps: Index out of range in Stack.item(3)`.

- A crash counts even if no caller passes that value today. If callers must not pass it, put a `precondition` at the start of the function, or `/// @range` above it. Don't do this only to make a run pass.
- `rules: none` in the output means that a pass says only that nothing crashed. Write a rule next.
- A file with rules also reports crashes in functions that only read the state.

## Write the rule

Leave the code under test unchanged and put the rules in a separate file. A rule is a top-level function that returns `Bool`, with a tag in a `///` comment above it. A tag in a `//` comment above such a function is refused.

```swift
/// @always
func chargesOnce(_ checkout: Checkout) -> Bool { checkout.charges <= 1 }
```

```sh
tla Checkout.swift CheckoutRules.swift
```

- A rule with one parameter checks that struct, enum, class or actor. With two parameters of the same type it compares the states before and after a call. With none it reads global variables. A file can mix rules about several states. Each state is checked on its own, after a `Checking the rules about` line. A rule about an actor can be `async` and read it with `await shop.sold`, in the same moment as the other reads. What it awaits must not wait or change state.
- For a type, `tla` starts from its inits and from functions that return it. It calls its mutating methods, functions that take it `inout`, and methods that change an object it holds. For global variables, it calls every nonprivate top-level function. Make a helper `private` if callers can't call it.
- A rule whose parameters are plain values, such as `func doubles(_ n: Int) -> Bool { double(n) == 2 * n }`, is tried with every combination of the values below. It needs no state.
- For a race, check the `actor`, the `@MainActor` class or the global variables that the async code uses. Two calls of each async function run at the same time, and synchronous calls run between their steps. They switch at an `await` that moves to another actor, runs code outside every actor, or calls the library: `MainActor.run`, a stream, a task's value, `async let`, a task group, `Task.yield` or `Task.sleep`, also when nothing has to wait and also on the main actor. An `await` of your own function on the same actor doesn't let another call in until that function reaches such an `await`.
- Library code that waits, such as `URLSession`, is refused. Call it through a protocol, and check the program with a fake that conforms to it.

| Tag | Meaning |
| --- | --- |
| `@always` | True in every state, or for every call when it takes two states |
| `@contract withdraw` | Checked for each call of `withdraw`. See below |
| `@eventually`, `@alwaysEventually`, `@eventuallyAlways`, `@leadsTo other` | Rules about the future. They need global variables or a type with at most 10,000 states |
| `@fair`, `@strongFair` | On an action: it runs if it stays, or keeps becoming, possible |
| `@range(0...9)`, `@values(1, 5)`, `@maxLength(3)` | On an action: the arguments to try. `@range(x: 0...9)` names one parameter |
| `@constraint` | Stop the search where this is false. It can hide a violation |
| `@view` | States with the same result count as one while no call runs. It can hide a violation when it leaves out a property that a rule or a later step reads |
| `@symmetric` | On an enum whose cases are interchangeable. It can hide a violation if code singles one out |
| `@refines Abstract.swift` | The function returns the state of a simpler program, and each call must be one of its steps or change nothing there. Pass only the detailed file. A `.tla` file works too |
| `@linearizable` | Above an actor or a class: overlapping calls must give the results and the final state of some order without overlap. Correct code can fail it, such as a `load` that returns early while another one runs |
| `@public` | Call only public functions |
| `@neverThrows` | On a function or an init: an error that it throws fails the check. `-strictThrows` does this for all |
| `@skipsCrashes` | Ignore calls that crash |

## Say what one call does

Name the function after `@contract`. The rule takes its arguments, then what it returned (a `Result` if it can throw), then the state before and after. Leave out the outcome or the states if you don't need them. `modifies` lists the only properties the call may change.

```swift
/// @contract withdraw modifies balance
func withdraws(_ n: Int, _ ok: Bool, _ before: Account, _ after: Account) -> Bool {
  after.balance == before.balance - (ok ? n : 0)
}
```

A static, generic or async function, and one that takes an `inout` parameter or an object can't have a contract. A method of a final class can have one only in a proof.

## Read the result

Read every line above `Starting...` before you trust a pass:

- `actions:` lists what was called, and `starts:` lists the first states when there are several. Check that they include the code you care about.
- `NOT COVERED by this result:` names a function that was not called, or values that were not tried. Report each one.
- `tla-swift calls 2 of the 3 functions` counts what was skipped.
- `not called when a precondition forbids it:` names actions whose `precondition` was taken as a promise of the caller.
- `called in every state to find a crash:` lists the functions that only read, and `not called because nothing in them can crash:` lists the others.
- `tried:` lists the values that a plain rule or a contract was tried with.
- `search:` gives the bound. A type is checked for every order of up to 6 calls. Change it with `-calls 8`. With async calls, `-calls 3` runs 3 calls of each async function at once and up to 9 in all.
- `code between awaits is treated as one step` names async functions outside an actor, and functions on different actors that use the same object or global variable. Two threads can run them at once, and the check doesn't find such races.

Without a tag, an `Int` is tried from -3 to 3, a `UInt` from 0 to 3, a `String` as `""`, `"a"` and the literals of the code, a floating-point number as -1, 0, 0.5 and 1, and an array with up to 3 elements. `Int8`, `Int16`, `UInt8` and `UInt16` also take their limits. Structs take every combination of their fields, from each init. When that is too many, a `NOT COVERED` line says what was tried.

Other arguments are made for the call:

- A closure is a table of its first argument that changes nothing, and it also throws if it can. A trace shows it as `[constant |-> 3]` or `[callback |-> ...]`. The check doesn't try a closure that calls back into the code.
- A final class is a new object from one of its inits, `[made |-> "Account.init()", of |-> <<>>]`, an object of an earlier call, `[known |-> 1]`, or the same object as another argument, `[argument |-> 1]`.
- `any P`, `some P` and `T: P` take each conforming type of the program. The action is then named after the type, such as `add(_:) with Square`.
- Setters with code of their own and subscript setters are called too.
- An `async` closure waits once before it returns or throws.

An `@Observable` class or `ObservableObject` is checked as a plain class. A view sets its properties and services directly, and the checker doesn't, so add a method such as `extension Model { func connect() { client = FakeClient() } }` to the rule file. A rule for a `@MainActor` class needs `@MainActor`. Combine pipelines, `withObservationTracking`, `UserDefaults` and `@AppStorage` are refused by name.

A function whose argument can't be made is named in a `NOT COVERED` line, such as one that takes an array of closures or an actor. Objects can't be passed in a program with async calls. There, a function that is itself async stops the check instead.

| Exit status | Meaning |
| --- | --- |
| 0 | No violation within the bounds above |
| 11 | With `-checkDeadlock`: no call can change some state |
| 12 | A rule is false. The trace lists the calls in order |
| 13 | A rule about the future, or about two states, is false |
| 10 | A function without state crashes. The message names the arguments |
| 14 | A call crashes: an index out of range, a division by zero, an overflow |
| 75 | The check stopped before the first call, for example because a first value crashes. `tla same` also uses it when it can't tell. This is not a pass |
| 76 | A rule itself crashed, for example on an index out of range. This is not a pass |
| 255 | The code or a tag can't be checked. The message says why. This is not a pass |

For a failure, map each step of the trace to the app's code, and decide whether the code or the rule is wrong. If you fix the code, add a regression test and run `tla` again.

## Prove a rule for every value

A check tries a few values. `tla tlapm Account.swift AccountRules.swift` proves `@always` and `@contract` rules for all of them, with Z3 on `PATH`. Check first: a trace says more than a failed proof.

- It proves rules about global variables, about a struct or a final class, about a struct or global variables before and after a call, about plain values, and about each call of a function with a contract.
- Values can be `Int`, `Bool`, `String`, and optionals, arrays, sets, dictionaries, enums, tuples and structs of these. Say something about every element with `allSatisfy` or `contains(where:)`, not with a loop. Anything else is refused by name with exit status 255.
- Exit status 0 with `All N obligations proved` is a proof. Status 3 means that a theorem was not proved: the rule can be false, too weak for induction, or too hard for Z3 in 5 seconds.
- The proof is about calls that finish. It doesn't show that no call crashes, or that a loop ends.
- Report each `NOT COVERED` and `assumed:` line. The proof holds only with them.
- A struct needs an init of its own that keeps the rule, and `private(set)` on the properties, because Swift's memberwise init and code outside can set any value.
- A function that calls itself needs a `@contract`, which then stands for its calls. Callers know only what it says.
- Each turn of a loop must keep the `@always` rules. If the proof fails because it needs more, put `/// @loopInvariant total` above a top-level function that returns `Bool` and says what holds at the start of each turn. Its parameters take the variables of the function `total` by name. `/// @assume add` says what is true at each call of `add` from outside. The checker tests `@loopInvariant` too, at the start of each turn and when there is no turn left, but not where a `break` or `return` leaves the loop. It stops with status 14 where the condition is false. It doesn't use `@assume`. A proof prints `not proved:` for each temporal rule: report it. Don't add an assumption to make a proof pass.

## Limits

- These are refused or left out with a reason: loops over a `Set` or `Dictionary` that isn't sorted first, arguments of type `any P` when no type of the program conforms, streams that drop values, and locks other than `NSLock` in a program with async calls.
- A `weak` reference never becomes `nil`, because objects aren't freed.
- `deinit` doesn't run, and a `NOT COVERED` line names each one with code in it.
- The state of an async check must be a class, an actor or global variables.

## Keep the check honest

- Never weaken a rule or add a guard to make a run pass.
- Add `@fair` only when the system guarantees that the action runs.
- Say which files, rules, bounds and `NOT COVERED` lines a pass depends on.

## Other commands

```sh
tla Sources/MyCore                   # every Swift file in a folder, as one program
tla App.swift "rules/*.swift"        # App.swift with each rule file in turn
tla -checkDeadlock Counter.swift     # also find a state that no call can change
tla -frame Counter.swift             # print the TLA+ module first
tla sil -out generated Counter.swift # save the TLA+ module
tla same old.swift:clamp new.swift:clamp # find a difference, or prove there is none
tla tlapm Ledger.swift               # prove @always and @contract rules for every value with Z3
tla Lamp.tla -config Lamp.cfg        # check a TLA+ module
```

`tla same` exits with 0 only when it tried every input or Z3 proved it, with 12 and an example when the functions differ, and with 75 when it can't tell. Two functions are the same if they return equal values, throw equal errors, or both crash. Report the `Assumed:` line. TLC options take one dash, such as `-help`.

## Draw a state chart

`statechart.ts` in this skill's folder runs `tla` and draws the states it reached, with the path to each broken rule in red. It needs `tla` on `PATH` and Node 24 or later.

```sh
node statechart.ts Checkout.swift CheckoutRules.swift --view view.ts --out chart
```

It prints a report and writes `chart.html`, `chart.svg`, `chart.mmd` and `report.md` in `chart`. Open `chart.html` to move around the chart and click a state. Without `--view` it shows every variable. A view file names the states in the words of the app:

```ts
export const title = "Checkout";
// One name, or a list that puts states inside a parent.
export const state = (v) => [v.step, `${v.charges} charged`];
// null hides the step.
export const step = (action, before, after) => (action === "fail" ? null : action);
export const group = (v) => v.step;
export const colors = { paying: "orange", paid: "teal" };
```

States with the same name are drawn as one. Colors are blue, orange, purple, yellow, teal, tan and pink.

## Docs

`https://ralphbibera.github.io/tla-swift/llms.txt` links every page as Markdown. Start with [Types and bounds](https://ralphbibera.github.io/tla-swift/types-and-bounds.md), [Limits](https://ralphbibera.github.io/tla-swift/limits.md) and the [CLI reference](https://ralphbibera.github.io/tla-swift/cli.md). If the docs and the installed command disagree, trust the command.
