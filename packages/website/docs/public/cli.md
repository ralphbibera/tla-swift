# CLI reference

Run `tla Checkout.swift CheckoutRules.swift` to compile both files together and check the tagged rules. See the [quickstart](/quickstart) for the source files and output.

- `-calls N` sets the call bound, normally six. For a program with async calls it sets how many calls of each async function run at once, normally two, and the checker starts up to `3 * N` calls. [Limits](/limits) explains when the checker uses it.
- `tla sil -out generated Checkout.swift CheckoutRules.swift` also saves the generated files. See [How it works](/how-it-works).
- `-github` adds a GitHub Actions error annotation on failure.
- `-frame` prints the generated TLA+ module and its configuration before the check.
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

Use `--trace` with a JSON array of steps or one JSON object per line. For example, `examples/app-code/Checkout.ndjson` records two attempts to charge a customer.

```jsonl
{}
{"action":"pay"}
{"action":"finish"}
{"action":"pay"}
{"action":"finish"}
```

The first object describes an initial state. Later objects can name an action, supply observed variables, or both. Omitted variables stay unconstrained. The checker keeps every matching path. A step without an action may leave the state unchanged.

From the repository root, run the checkout with its rule and the recorded calls.

```shell
tla examples/app-code/Checkout.swift examples/app-code/CheckoutRules.swift --trace examples/app-code/Checkout.ndjson
```

The last call raises the charge count to two. The command exits with status 12 and reports this error.

```text
Error: Invariant chargesOnce is violated.
```

A successful replay establishes that the model allows the observations and that the checked states satisfied the invariants. It does not check all executions or establish liveness. For Swift, use the generated action names and model variables. The checker does not record calls automatically or decode arbitrary Swift objects. Numeric observations must be integers.

## Print the generated module

`-frame` prints the TLA+ module and its configuration before the notes. The `Next` definition shows the values that each parameter takes.

```shell
tla -frame examples/swift-source/BankTransfer.swift
```

```text
Next ==
  \/ \E p1 \in -3..3 : transferToSavings(p1)
  \/ \E p1 \in -3..3 : transferToChecking(p1)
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
| 255 | A Swift source error or unsupported option combination | `unknown tag @fiar` |

Model-checking output and usage errors are printed to standard output; some read failures are written to standard error.

`tla tlapm` uses exit status `0` when all obligations are proved, `1` for an unsupported option or missing input file, `2` for a usage error, and `3` for unproved obligations or prover failure. With `--strict`, it uses `10` for failed obligations, `11` for incomplete proofs, and `12` for an empty target.
