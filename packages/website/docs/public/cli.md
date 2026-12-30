# CLI reference

The command is `tla`. It checks a TLA+ module or a Swift source file. Everything in this page was run against the current `main` build.

## Usage

```text
tla <file.tla|file.swift>... [options]
```

Options may appear before or after the file arguments. To print help, use `-h` or `-help`; both print the TLC-style usage text and exit with status 1. `--help` is not accepted and fails as an unrecognized option. An unknown option prints `Error: Error: unrecognized option: <option>` followed by the TLC usage line and exits with status 1.

`tla translate <file.swift>...` is a separate subcommand that writes the generated TLA+ module and configuration. It takes one or more Swift source files and writes `<module>.tla` and `<module>.cfg` beside each source. Each generated file starts with `\* Written by tla translate`, and the command prints `Wrote <module>.tla`. It refuses to overwrite an existing file that lacks that marker, so a hand-written module is safe.

The check command takes one or more input files. A quoted glob expands to every match in sorted order. When every input is a `.swift` file, they are compiled as one module and checked together; the first `[name].tla.swift` input, or the first input when none has that suffix, supplies the module name. With multiple TLA+ inputs or mixed inputs, it prints `Checking <file>` before each Swift file and `Checking <file> with <stem>.cfg` before each TLA+ module, checks every file, and exits with the first status that is not 0. A Swift source file is translated to a TLA+ module and a configuration in memory, then checked. A TLA+ module is read from disk and paired with a configuration file.

When every input is a `.swift` file, an `/// @always` function takes a parameter, and no input declares a top-level `var`, the files are read through the Swift compiler as [Check your app code](/app-code) describes. `-calls <n>` sets the longest order of calls to try, 6 by default. `tla sil <file.swift>...` always reads files this way, including rules that read top-level variables, and `-out <dir>` keeps the generated module and configuration.

## Comparing two functions

```sh
tla same <file>:<function> <file>:<function>
```

`tla same` compares two top-level Swift functions. It prints `same: ...` only when it has a proof (from a complete domain such as `Bool`, enums, or finite structs, or from an SMT solver for integer, Bool, String, array, struct, tuple, dictionary, and optional expressions with `if`, `guard`, `switch`, local `let`, mutable locals, helper calls, thrown outcomes, and collection closures). A finite sample can prove `different` by finding a counterexample, but never proves `same` by itself; without a proof it prints a `TlaComparisonError` saying no difference was found for `Int from -3 to 3` and exits 75. When Z3 is missing, an input that needs it is also answered `cannot tell` with exit status 75 and a message naming the missing Z3. Every integer literal in the functions and one below and above it are also tried. Inputs are streamed without allocating the full Cartesian product in memory. Overflow and division traps are compared, so two functions are the same only if they trap on the same inputs; wrapping arithmetic (`&+`, `&-`, `&*`) and `inout` parameters are refused. Counted `for` loops with literal bounds unroll up to 64 iterations; loops over arrays are compared only up to 3 elements and refuse to claim an unconditional `same` for longer arrays; `while` loops are refused. Filter and reduce closures are compared over concrete literal arrays; map, contains(where:), and allSatisfy also have array proofs.

Exit statuses are 0 for a proof of equality, 12 for a counterexample, 75 for a refusal (`cannot tell`), and 255 for a malformed reference or a missing function.

## File arguments

| Argument | What is checked |
| --- | --- |
| `Counter.swift` | The Swift file is translated in memory to a TLA+ module and a configuration, then checked |
| `Lamp.tla` | The TLA+ module is checked with `Lamp.cfg` in the same directory, or with `-config` |
| `Lamp.cfg` | The same as `Lamp.tla`; a `.cfg` suffix is replaced with `.tla` |
| `Lamp` | The same as `Lamp.tla`; `.tla` is appended when there is no suffix |
| `Models/` | All `.swift` files inside the directory (recursively, skipping dotfiles and dot-directories) are compiled together as one module, in sorted order |
| `"models/*.swift"` | Each matching `.swift` file is compiled together as one module, in sorted order |
| `"models/*.tla"` | Each matching `.tla` file with a sibling `.cfg` is checked in sorted order |

For a TLA+ module, a configuration file is required. Without `-config`, the default is the sibling file with the same base name and a `.cfg` extension. A `.swift` file uses its generated configuration; passing `-config` with a `.swift` file is rejected.

## Options

These options change how the check runs:

| Option | Description |
| --- | --- |
| `-config <file>` | Use this configuration instead of the sibling `.cfg`. A `.cfg` suffix is added when missing |
| `-seed <n>` | Seed for the `Randomization` and `RandomElement` operators. Defaults to 0 |
| `-tool` | Emit TLC tool messages, framed with `@!@!@STARTMSG` and `@!@!@ENDMSG` |
| `-deadlock` | Disable deadlock checking. Overrides the configuration |
| `-continue` | Continue after an invariant violation instead of stopping |
| `-nowarning` | Suppress warnings |
| `-inv <expr>` | Check an extra runtime invariant expression (supported on both `.tla` and `.swift` inputs) |
| `-simulate` / `-generate` | Run random simulation / trace generation (supported on both `.tla` and `.swift` inputs) |
| `-dfid <depth>` | Check depth first, up to the given maximum depth (supported on both `.tla` and `.swift` inputs) |
| `-dump <file>` | Write the reached states to a file |
| `-fp <n>` | Choose the fingerprint polynomial by index |
| `-checkTypes` | Accepted for compatibility; Swift's static types are checked when a Swift file is translated |

The parser also accepts a number of other TLC option spellings for compatibility, including `-workers`, `-lncheck`, `-difftrace`, `-checkpoint`, `-coverage`, `-postCondition`, `-suppressMessages` and `-messagesAsErrors`, and validates their arguments. Some of these do not change how the check runs yet; `-checkTypes` checks Swift's declared return and parameter types when the file is translated. `-checkpoint` with a positive interval and `-recover` with an existing checkpoint are rejected as tla-ts rejects them. `-workers <n|auto>` sets the number of worker threads, with a default of 1.

## Examples

### Passing check

```sh
.build/debug/tla examples/swift-source/Counter.swift
```

```text
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 6.5E-19
7 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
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
| 75 | Spec evaluation failure | No next-state action, every exported Swift function skipped, or `tla same` refusal |
| 76 | Safety evaluation failure | Error evaluating an invariant or safety property |
| 77 | Liveness evaluation failure | Error evaluating a temporal property |
| 150 | The module could not be read or had semantic errors | Missing `.tla` file, unknown operator |
| 151 | The configuration could not be read | Missing `.cfg` file |
| 255 | A Swift source error or unsupported option combination | `Param.swift:3:16: function parameters are not supported for properties yet` |

Model-checking output and usage errors are printed to standard output; some read failures are written to standard error.

`tla tlapm` uses exit status `0` when all obligations are proved, `1` for an unsupported option or missing input file, `2` for a usage error, and `3` for unproved obligations or prover failure. With `--strict`, it uses `10` for failed obligations, `11` for incomplete proofs, and `12` for an empty target.


## Translating Swift to TLA+

`tla translate Counter.swift` writes `Counter.tla` and `Counter.cfg` beside the Swift source and prints the generated module name:

```swift
// Counter.swift
var count: Int = 0
func increment() {
  if count >= 2 { return }
  count += 1
}
```

```sh
tla translate Counter.swift
```

```text
Wrote Counter.tla
```
