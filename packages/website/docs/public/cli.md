# CLI reference

Run `tla Checkout.swift CheckoutRules.swift` to compile both files together and check the tagged rules. See the [quickstart](/quickstart) for the source files and output.

- Without a rule, `tla Checkout.swift` [looks for crashes](/invariants#a-crash-fails-the-check). `-dump` and `--trace` then need a file with one state to check.
- `-calls N` sets the call bound, normally six. For a program with async calls it sets how many calls of each async function run at once, normally two, and the checker starts up to `3 * N` calls. [Limits](/limits) explains when the checker uses it.
- `tla sil -out generated Checkout.swift CheckoutRules.swift` also saves the generated files. See [How it works](/how-it-works).
- `-github` adds a GitHub Actions error annotation on failure.
- `-frame` prints the variables, the actions with the values of each parameter, and the rules before the check.
- `tla same` [compares two functions](#compare-two-functions).
- `tla tlapm` runs [proofs](/proving) with installed provers.

## File arguments

| Argument | What is checked |
| --- | --- |
| `Counter.swift` | The Swift file is translated in memory to a TLA+ module and a configuration, then checked |
| `Lamp.tla` | The TLA+ module is checked with `Lamp.cfg` in the same directory, or with `-config` |
| `Lamp.cfg` | The same as `Lamp.tla`; a `.cfg` suffix is replaced with `.tla` |
| `Lamp` | The same as `Lamp.tla`; `.tla` is appended when there is no suffix |
| `Models/` | All `.swift` files inside the directory (recursively, skipping dotfiles and dot-directories) are compiled together as one module, in sorted order |
| `App.swift Rules.swift` | Files and directories that you name are compiled together as one program |
| `"models/*.swift"` | Each matching `.swift` file is a program of its own, checked in sorted order after a `Checking` line |
| `"models/*.tla"` | Each matching `.tla` file with a sibling `.cfg` is checked in sorted order |

Quote a pattern so that `tla` sees it, and not the shell. The files you name next to a pattern are compiled with each of its matches, so `tla App.swift "rules/*.swift"` checks `App.swift` once with each file in `rules`. A matching file without a rule is an error. The command exits with the first status that isn't 0.

For a TLA+ module, a configuration file is required. Without `-config`, the default is the sibling file with the same base name and a `.cfg` extension. A `.swift` file uses its generated configuration; passing `-config` with a `.swift` file is rejected.

## Options

These options change how the check runs:

| Option | Description |
| --- | --- |
| `-config <file>` | Use this configuration instead of the sibling `.cfg`. A `.cfg` suffix is added when missing |
| `-seed <n>` | Seed for the `Randomization` and `RandomElement` operators. Defaults to 0 |
| `-tool` | Emit TLC tool messages, framed with `@!@!@STARTMSG` and `@!@!@ENDMSG` |
| `-deadlock` | Disable deadlock checking. Overrides the configuration |
| `-checkDeadlock` | Report a state that no call can change in a Swift file. Without it, a Swift check doesn't look for one. Async calls are refused |
| `-strictThrows` | Fail when a call throws an error, with status 14, or 10 in a function without state. `/// @neverThrows` [does this for one function](/invariants#errors-that-a-function-throws) |
| `-continue` | Continue after an invariant violation instead of stopping. A Swift check of global variables that passes 10,000 states reports the violations within the call bound only |
| `-nowarning` | Suppress warnings |
| `-inv <expr>` | Check an extra runtime invariant expression (supported on both `.tla` and `.swift` inputs) |
| `-simulate` / `-generate` | Run random simulation / trace generation (supported on both `.tla` and `.swift` inputs). Random runs can miss reachable states |
| `-dfid <depth>` | Check depth first, up to the given maximum depth (supported on both `.tla` and `.swift` inputs) |
| `-dump <file>` | Write the reached states to a file |
| `-fp <n>` | Choose the fingerprint polynomial by index |

The default is one worker. Set `-workers` to a number or `auto`.

## Passing check

From the repository root, run the counter example.

```shell
tla examples/swift-source/Counter.swift
```

```text
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Model checking completed. No error has been found.
9 states generated, 4 distinct states found, 0 states left on queue.
```

### Depth-first example

The `Lamp.tla` model from [Checking TLA+ files](checking-tla.md) has two states and no failure. Running it with `-dfid 2` prints a depth-first summary:

```sh
.build/debug/tla -dfid 2 Lamp.tla
```

```text
Starting... (<time>)
Finished computing initial states: 1 states generated, with 1 of them distinct.
Starting level 2: 1 states generated, 1 distinct states found.
2 states generated, 2 distinct states found.
Finished in 00s at <time>
```

### Tool output

With `-tool`, each message is wrapped for TLC tooling. A failing invariant prints blocks such as:

```text
@!@!@STARTMSG 2110:1 @!@!@
Invariant LampOff is violated.
@!@!@ENDMSG 2110 @!@!@
```

### Dumping states

`-dump Lamp.dump Lamp.tla` runs the check and writes the visited states to `Lamp.dump`:

```text
State 1:
lamp = "off"

State 2:
lamp = "on"
```

## Check a recorded execution

`--trace <file>` checks whether the program allows a sequence of states that real code recorded. The checker follows the trace instead of searching every state. The file holds one step in JSON on each line, or a JSON array of steps.

Add this file to your app or test to record one. It writes a state as `JSONEncoder` does.

```swift
import Foundation

struct Step<State: Encodable>: Encodable {
  let action: String?
  let state: State
}

func record<State: Encodable>(_ state: State, after action: String? = nil) throws {
  let step = try JSONEncoder().encode(Step(action: action, state: state))
  FileHandle.standardOutput.write(step + Data("\n".utf8))
}
```

Call `try record(checkout)` at the start and `try record(checkout, after: "pay()")` after each call. Make the type `Encodable`. `examples/app-code/Checkout.ndjson` holds such a trace of two attempts to charge a customer:

```jsonl
{"state":{"charges":0,"step":"editing"}}
{"action":"pay()","state":{"charges":0,"step":"paying"}}
{"action":"finish()","state":{"charges":1,"step":"paid"}}
{"action":"pay()","state":{"charges":1,"step":"paying"}}
{"action":"finish()","state":{"charges":2,"step":"paid"}}
```

From the repository root, run the checkout with its rule and the recorded calls.

```shell
tla examples/app-code/Checkout.swift examples/app-code/CheckoutRules.swift --trace examples/app-code/Checkout.ndjson
```

The last call raises the charge count to two. The command exits with status 12 and reports this error.

```text
Error: Invariant chargesOnce is violated.
```

If the program doesn't allow the trace, the command names the first step that doesn't fit and exits with 15. Steps count from 0:

```text
Error: The action pay() doesn't lead from step 1 of the trace to step 2. The closest that the spec comes: pay keeps step = "paying".
```

A trace file that tla-swift can't read, or that names an unknown variable or action, exits with 255.

A step is a state, or `{ "action", "args", "state" }`, where each key is optional:

- **`action`** is the name of a function, with its arguments or without them: `acquire`, `acquire(_:)`, `acquire(.a)` or `acquire("a")`. A step without an action can also leave the state as it was.
- **`args`** lists the arguments as JSON. Write them in `args` or in `action`, because the checker otherwise tries only the values that a search would try.
- **`state`** holds the properties of the type that the rules take, or the global variables. A step constrains only what it holds. `JSONEncoder` leaves out a property that is `nil`, so an optional that some step holds counts as `nil` in the others.

An enum is its raw value or the name of its case, a case with values is `{ "card": { "number": 7 } }`, a set is a list in any order, and an object of a class is its properties. A `Double` must be the exact number that the program had, so record `0.30000000000000004` and not `0.3` for `0.1 + 0.2`, as `JSONEncoder` does. Record a state after every action, because the checker doesn't fill in steps.

### Trace a file with contracts

In a file with `@contract`, each step after the first is a call of a function that has one. The checker evaluates the contract on the recorded values and doesn't run the function. Save this as `Counter.swift`.

```swift
var count = 0
func increment(_ by: Int) -> Int { count += by; return count }

/// @contract increment modifies count
func incremented(_ by: Int, _ result: Int, _ before: (count: Int)) -> Bool {
  count == before.count + by && result == count
}
```

Save the trace as `counter.ndjson`.

```jsonl
{"count":0}
{"action":"increment","args":[4],"returns":4,"state":{"count":4}}
{"action":"increment","args":[2],"returns":6,"state":{"count":7}}
```

```shell
tla Counter.swift --trace counter.ndjson
```

```text
Error: The contract of increment doesn't allow the call from step 1 of the trace to step 2.
Step 2 of the trace:
increment(2) returns 6
count = 7
```

The command exits with status 15. When every call keeps to its contract, it prints `The contracts allow the trace: all of its 3 steps keep to them.` A call has these keys:

- **`action`** and **`args`**, with `null` for a closure.
- **`returns`** with the result, or **`throws`** with the name of the error's case. A contract that reads how the call ended needs one of them.
- **`calls`**: how the call used the closure it was given, as a list of `{ "args": [4], "returns": 7 }`.
- **`state`** with every variable after the call.

A state that breaks an `@always` rule exits with 12.

`--trace` takes one spec and a file about one state. It doesn't combine with `-simulate`, `-generate`, `-dfid` or `-dump`. A trace check looks at no deadlock. It also leaves out rules about plain values, about a step and about the future, and a `NOT COVERED` line names each of them. The checker doesn't stop when a call that the trace doesn't name crashes.

## Write the error trace

`-dumpTrace json <file>` needs a file about one state. It writes the behavior that breaks a rule about that state, with the calls, their arguments and the states as `JSONEncoder` writes them. A value that is `nil` is `null`. Rules about plain values are checked too, but not written. Other formats are for TLA+ modules.

```shell
tla examples/app-code/Checkout.swift examples/app-code/CheckoutRules.swift -dumpTrace json trace.json
```

```text
"CounterExample written: trace.json"
```

## Print the actions and values

`-frame` prints the variables, the actions with the values of each parameter, and the rules, before the notes. To see the whole TLA+ module, [write it to a folder](/how-it-works).

```shell
tla -frame examples/swift-source/BankTransfer.swift
```

```text
---- MODULE Frame ----
VARIABLES checking, savings
Next ==
  \/ \E amount \in -3..3 : transferToSavings(amount)
  \/ \E amount \in -3..3 : transferToChecking(amount)
====
RULES
  keepsTotal
  noOverdraft
```

This example breaks its rule, so the command exits with status 12.

## Compare two functions

`tla same` looks for an input where two functions differ. If it finds none, it proves with Z3 that they do the same for every input. Name each one as `<file>:<function>`. Save this as `Clamp.swift`.

```swift
func clamp(_ x: Int) -> Int { x < 0 ? 0 : x }
func clampWithMax(_ x: Int) -> Int { max(0, x) }
func clampToOne(_ x: Int) -> Int { x <= 0 ? 1 : x }
func either(_ a: Bool, _ b: Bool) -> Bool { a || b }
func neitherNot(_ a: Bool, _ b: Bool) -> Bool { !(!a && !b) }
```

```shell
tla same Clamp.swift:clamp Clamp.swift:clampToOne
```

```text
different: clamp and clampToOne differ for (0)
  clamp returns 0
  clampToOne returns 1
```

The command exits with status 12. It tries −3 through 3, the numbers next to those in the code and, for up to three parameters, numbers near the limits of `Int`.

```shell
tla same Clamp.swift:clamp Clamp.swift:clampWithMax
```

```text
same: clamp and clampWithMax do the same for every input
  Assumed: Int has 64 bits.
```

This run exits with status 0. Two functions are the same if, for every input, they return equal values, throw equal errors, or both crash. An `Assumed:` line says what the answer takes for granted.

For parameters made only of `Bool` and enum cases, it tries every input and needs no prover.

```shell
tla same Clamp.swift:either Clamp.swift:neitherNot
```

```text
same: either and neitherNot do the same for every input
```

This run exits with status 0. A loop, or a function such as `map` that calls a closure for each element, is compared turn by turn. Save this as `Prices.swift`.

```swift
func total(_ prices: [Int]) -> Int { prices.filter { $0 > 0 }.reduce(0, +) }
func totalInOneLoop(_ prices: [Int]) -> Int {
  var sum = 0
  for price in prices where price > 0 { sum += price }
  return sum
}
func totalWithLimit(_ prices: [Int]) -> Int {
  var sum = 0
  for price in prices where price > 0 && sum < 5000 { sum += price }
  return sum
}
```

```shell
tla same Prices.swift:total Prices.swift:totalInOneLoop
```

```text
same: total and totalInOneLoop do the same for every input
  Assumed: Int has 64 bits, and two crashes are the same.
```

If it finds no proof, it asks Z3 for an input where the functions differ, and runs both functions on it before it says so.

```shell
tla same Prices.swift:total Prices.swift:totalWithLimit
```

```text
different: total and totalWithLimit differ for ([5000, 1])
  total returns 5001
  totalWithLimit returns 5000
```

This run exits with status 12.

When the command can't tell, it exits with status 75. That happens when Z3 is not installed or finds no proof, and when it doesn't see everything that a function does. It pairs the loops of one function with those of the other in order, and both must take the same number of turns. It refuses functions with recursion, generic or `inout` parameters, global variables, classes, sets, dictionaries or floating-point numbers, functions that print, that call `exit`, or that use `assert`, and loops that may never end. A bad file or function name gives status 255.

## Exit status

| Status | Meaning | Example |
| --- | --- | --- |
| 0 | The check completed with no error | A passing Swift file or TLA+ module |
| 1 | A command-line usage error | Missing input file, unknown option, `-dfid x`, `-h` |
| 10 | Assumption, postcondition, or periodic violation | A failing `ASSUME` or `POSTCONDITION` |
| 11 | Deadlock reached | A state with no outgoing action |
| 12 | Invariant or safety property violated | A Swift `@always` function or a `.cfg` `INVARIANT` returns false |
| 13 | Liveness (temporal) property violated | A Swift `@eventually` function or a `.cfg` `PROPERTY` fails |
| 14 | Assertion violated | `Assert(FALSE, "msg")` in a spec |
| 15 | No matching execution | A recorded step is impossible from every matching predecessor |
| 75 | Spec evaluation failure | Missing next-state action |
| 76 | Safety evaluation failure | Error evaluating an invariant or safety property |
| 77 | Liveness evaluation failure | Error evaluating a temporal property |
| 150 | The module could not be read or had semantic errors | Missing `.tla` file, unknown operator |
| 151 | The configuration could not be read | Missing `.cfg` file |
| 255 | A Swift source error, code that the checker can't follow, or an unsupported option combination | `unknown tag @fiar`, `tla-swift can't model ...` |

Model-checking output and usage errors are printed to standard output; some read failures are written to standard error.

`tla tlapm` uses exit status `0` when all obligations are proved, `1` for an unsupported option or missing input file, `2` for a usage error, and `3` for unproved obligations or prover failure. With `--strict`, it uses `10` for failed obligations, `11` for incomplete proofs, and `12` for an empty target.
