# API reference

The `TLA` library exports six functions: `compile`, `check`, `prove`, `parseModule`, `parseConfig` and `formatValue`. This page lists their options and result types, with a runnable program for each.

## A script that compiles and checks

Add the package to a project as [Installation](/installation) shows, and make this an executable target that imports `TLA`:

```swift
import Foundation
import TLA

let source = """
---- MODULE Counter ----
EXTENDS Naturals
VARIABLE count
Init == count = 0
Next == count' = count + 1
Small == count < 3
====
"""

let config = """
INIT Init
NEXT Next
INVARIANT Small
CHECK_DEADLOCK FALSE
"""

let spec = try TLA.compile(source: source, fileName: "Counter.tla", config: config)
let result = TLA.check(spec)

print(result.status.rawValue)
print(result.violation?.name ?? "")
for step in result.violation?.trace ?? [] {
  print(step.action ?? "nil", step.state["count"].map(TLA.formatValue) ?? "")
}
print(result.generatedStates, result.distinctStates, result.depth)
```

The program prints:

```text
invariant-violation
Small
nil 0
Next 1
Next 2
Next 3
4 4 4
```

The first step of a trace is the initial state, so its `action` is `nil`.

The same module as `Counter.tla` and configuration as `Counter.cfg` make the `tla` command print TLC's own output:

```tla
---- MODULE Counter ----
EXTENDS Naturals
VARIABLE count
Init == count = 0
Next == count' = count + 1
Small == count < 3
====
```

`Counter.cfg`:

```properties
INIT Init
NEXT Next
INVARIANT Small
CHECK_DEADLOCK FALSE
```

```shell
.build/debug/tla Counter.tla
```

```text
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant Small is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0

State 2: <Next line 5, col 9 to line 5, col 26 of module Counter>
count = 1

State 3: <Next line 5, col 9 to line 5, col 26 of module Counter>
count = 2

State 4: <Next line 5, col 9 to line 5, col 26 of module Counter>
count = 3

4 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
Finished in 00s at <time>
```

## `compile`

`TLA.compile(source:fileName:config:)` compiles a TLA+ module and its configuration, or a `.swift` file, and returns a `CompiledSpec`. Pass the result to `check` or `prove`.

| Parameter | Description |
| --- | --- |
| `source` | The text of the TLA+ module or Swift file |
| `fileName` | The path of the file. A `.swift` suffix compiles it as Swift; JavaScript and TypeScript suffixes are rejected; any other suffix is TLA+ |
| `config` | The TLC configuration for a TLA+ module or an override for a Swift file |
| `modules` | The source of each module that a TLA+ source imports, by name |

`TLA.compile(files:)` takes the paths of Swift files and compiles them together, like `tla Checkout.swift CheckoutRules.swift`. A file in a Swift package is compiled with its module.

```swift
import Foundation
import TLA

let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let app = folder.appendingPathComponent("Counter.swift")
let rules = folder.appendingPathComponent("CounterRules.swift")
try Data("struct Counter { private(set) var n = 0; mutating func up() { n += 1 } }".utf8).write(to: app)
try Data("/// @always\nfunc low(_ counter: Counter) -> Bool { counter.n < 3 }".utf8).write(to: rules)
let result = TLA.check(try TLA.compile(files: [app.path, rules.path]))
print(result.status.rawValue, result.violation?.name ?? "", result.violation?.trace.count ?? 0)
for note in result.notes { print(note) }
try FileManager.default.removeItem(at: folder)
```

```text
invariant-violation low 4
not called, because no rule is about what they use: default argument 0 of Counter.init(n:)
NOT COVERED by this result: code in the module that calls Counter.init(n:)
tla-swift calls 2 of the 3 functions that can make or change Counter: the lines above say why it calls none of the others
search: every order of up to 6 calls
```

`compile` throws `TLA.ApiError`: `.syntax` (with optional `line` and `column`) for a malformed TLA+ module, `.config` for a malformed configuration, `.unsupported` for a TypeScript or JavaScript source file, and `.general` for Swift compilation or translation failures and other engine errors. It does not throw for semantic errors the checker finds later.

| `CompiledSpec` field | Description |
| --- | --- |
| `name` | The name of the TLA+ module |
| `source` | The TLA+ module |
| `config` | The TLC configuration |
| `fileName` | The path the source was compiled from |

## `check`

`TLA.check(_:options:)` model checks a `CompiledSpec` and returns a `CheckResult`. It does not throw; invalid modules, configuration errors, and evaluation failures are returned with status `.error` and a `failure` value. Independent checks can run at the same time in one process.

| Option | Description |
| --- | --- |
| `trace` | JSON array or newline-delimited JSON text to validate against the compiled model (`String?`) |
| `seed` | Seed for the randomization operators (`Int64?`) |
| `workers` | Number of worker threads (`Int?`) |
| `livenessCheck` | TLC's `-lncheck`: `.default`, `.final`, or `.off` |
| `fingerprintPolynomial` | TLC's `-fp`: polynomial index for fingerprints |
| `isLazyValueExpanded` | False for TLC's `-terse`, printing lazy values without enumerating them |
| `isViewPrinted` | TLC's `-view`: print each state as the configuration's `VIEW` |
| `isDiffTrace` | TLC's `-difftrace`: print only changed variables in traces |
| `maxSetSize` | TLC's `-maxSetSize`: maximum elements enumerated into a set |
| `isTool` | TLC's `-tool`: format error messages for TLC tooling |
| `isContinued` | TLC's `-continue`: keep checking after a violation |
| `coverage` | TLC's `-coverage`, in minutes |
| `onPrint` | `@Sendable` callback receiving each line the check prints |
| `onProgress` | `@Sendable` callback receiving a `CheckProgress` event as the check runs |

The internal engine `CheckOptions` in `packages/tla-swift/src/CheckOptions.swift` holds additional fields used by the CLI, including `dump: StateDump?` for TLC's `-dump`. Deadlock checking is configured with `CHECK_DEADLOCK` in the `.cfg` file.

| `CheckResult` field | Description |
| --- | --- |
| `status` | A `CheckStatus`, listed below |
| `mismatch` | The first unmatched observation and the matching prefix, or `nil` |
| `violation` | The `Violation`, or `nil` |
| `failure` | An `EvaluationFailure` when checking or evaluation failed, or `nil` |
| `generatedStates` | The number of states generated |
| `distinctStates` | The number of distinct states found |
| `queuedStates` | The number of states left on the queue |
| `depth` | The depth of the search |
| `initialStates` | An `InitialStates?` value (`generated` and `distinct`), when computed |
| `notes` | For Swift code, each line that `tla` prints about what the result leaves out or takes for granted (`[String]`) |

`CheckStatus` is one of these strings:

- `success`
- `trace-mismatch`
- `assumption-violation`
- `invariant-violation`
- `property-violation`
- `liveness-violation`
- `postcondition-violation`
- `periodic-violation`
- `deadlock`
- `error`

Show `notes` with the result, because `success` holds only with them. They name code that the check didn't cover (`NOT COVERED`), the values that it tried, limits such as `search: every order of up to 6 calls`, and searches that started again with fewer functions or values. They come in the order of the command. If a file has rules about several states, `check` checks each of them and returns the first failure, with the notes of all. An empty list means that `tla` prints no such line. It is always empty for a TLA+ module.

A Swift file without a rule compiles too. `check` then looks only for crashes, and a note that starts with `rules: none` says so. If the file also has no function that code outside can call, `compile` throws `.general`, and the message starts with `no rule to check, and no crash to look for`.

If you pass your own `config` for a Swift file, the notes still describe the configuration that `compile` generates.

When `trace` is set, a successful check establishes that at least one behavior matches the observed steps. It makes no claim about unobserved behavior. For Swift models, use the generated state variables or record action names. A trace follows a Swift file as [`--trace`](/cli#check-a-recorded-execution) does: `notes` names the rules that it leaves out, and a file without a state, or with rules about several, returns `.error`. A `TraceMismatch` includes the zero-based `step`, the `reason` (`initial-state`, `transition` or `action`), the observed `state` as display strings, optional `action`, diagnostic `message` and matching `trace` prefix. Malformed input returns `.error`. An invariant failure on a matching path returns `.invariantViolation`.

A `Violation` has a `name`, a `trace`, a `loopStart`, and an optional `message`. Each `TraceStep` of the trace has these fields:

| `TraceStep` field | Description |
| --- | --- |
| `action` | The name of the action that took the step, or `nil` for the initial state |
| `label` | TLC's name, parameters and location for the action |
| `state` | The value of each variable after the step |

A state value is a `TlaValue`; `TLA.formatValue(_:)` turns it into TLA+ text.

## `prove`

`TLA.prove(_:options:)` is an `async throws` function that checks the proofs of a `CompiledSpec` and returns a `ProveResult`. It runs the provers installed on your machine, and [Proving TLA+](/proving) shows how to install them.

```swift
let result = try await TLA.prove(spec)
print(result.missingProofCount, result.omittedProofCount)
for obligation in result.obligations {
  print(obligation.status.rawValue, obligation.text)
}
```

| `ProveOptions` field | Description |
| --- | --- |
| `backends` | What a step that names no backend runs: `.list([.zenon, .z3], timeLimits: [.z3: 20])` tries these in order, with limits in seconds, and `.tlapm` hands the module to an installed tlapm. Defaults to SMT, Zenon, then Isabelle. A missing backend throws before the proof starts |
| `workers` | How many provers run at once. Defaults to the number of cores |
| `cacheDirectory` | Directory that keeps results for the next run. When `nil` and `isCacheDisabled` is `false`, `TLA.prove` defaults to `.tla-proofs`; the `tla tlapm` CLI defaults to `.tlacache` (overridable via `--cache-dir` or `TLAPM_CACHE_DIR`) |
| `isCacheDisabled` | Set to `true` to skip reading and writing the proof cache. Defaults to `false` |
| `onObligation` | `@Sendable` callback receiving each `ProofObligation` as soon as it is decided |

A `ProveResult` has four fields: `obligations`, `missingProofCount`, `omittedProofCount` and `notes`. For Swift code, `notes` holds the lines that `tla tlapm` prints about what the proof leaves out (`NOT COVERED`) and takes for granted (`assumed:`). Show them with the result, because the proof holds only with them. Each `ProofObligation` has `id`, `location`, `text`, `status`, `prover: String?`, and `reason: String?`.

| `status` | Populated optional field |
| --- | --- |
| `proved` | `prover`, the backend that proved it |
| `trivial` | None |
| `failed` | `reason` |
| `unsupported` | `reason` |

Cancelling the task that awaits `prove` stops the provers and throws `CancellationError`.

[Proving TLA+](/proving) shows each status on a real module.

## `parseModule` and `parseConfig`

`TLA.parseModule(source)` parses a TLA+ module and returns a `TlaModule`. `TLA.parseConfig(source)` parses a TLC configuration and returns a `TlaConfig`.

```swift
let module = try TLA.parseModule(source)
print(module.name)
let config = try TLA.parseConfig(config)
print(config.invariants)
```

```text
Counter
["Small"]
```

`TlaConfig` holds the configuration as data. Its fields include `initial`, `next`, `specification`, `view`, `invariants`, `properties`, `constraints`, `actionConstraints`, `constants` and `checksDeadlock`. It is for reading: it leaves out what has no field here, such as `SYMMETRY`, `ALIAS` and constants with arguments, so `compile` doesn't take one back. To check with another configuration, change its text and pass that as `config`.

## `formatValue`

`TLA.formatValue(value)` prints a `TlaValue` from a trace as TLA+ text. The program at the top of this page prints each `count` with it.

## Errors

The `TLA` facade throws `TLA.ApiError`, an enum with four cases:

- `.syntax(String, line: Int? = nil, column: Int? = nil)` — malformed TLA+ source
- `.config(String)` — invalid TLC configuration
- `.unsupported(String)` — unsupported source file (such as JavaScript or TypeScript)
- `.general(String)` — other engine, contract, or prover errors

`TLA.ApiError` conforms to `Error`, `Equatable`, `CustomStringConvertible`, and `LocalizedError`; both `description` and `errorDescription` return the error message. `TLA.check` does not throw: invalid modules, configuration errors, and evaluation failures return a `CheckResult` with `status: .error` and an `EvaluationFailure`.

The internal engine error classes (`TlaError`, `TlaSyntaxError`, `TlaConfigError`, `TlaEvaluationError`, and `TlaUnsupportedError` in `src/Errors.swift`) are not `public`.
