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
Parsing file /Counter.tla
Parsing file Naturals.tla
Semantic processing of module Naturals
Semantic processing of module Counter
Linting of module Counter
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
| `fileName` | The path of the file. A `.swift` suffix compiles it as Swift; any other suffix is TLA+ |
| `config` | The TLC configuration for a TLA+ module or an override for a Swift file |

`compile` throws `TlaSyntaxError` for a malformed module, `TlaConfigError` for a malformed configuration, and `TlaUnsupportedError` for a source file that is neither Swift nor TLA+. It does not throw for semantic errors the checker finds later.

| `CompiledSpec` field | Description |
| --- | --- |
| `name` | The name of the TLA+ module |
| `source` | The TLA+ module |
| `config` | The TLC configuration |
| `fileName` | The path the source was compiled from |

## `check`

`TLA.check(_:options:)` model checks a `CompiledSpec` and returns a `CheckResult`. Each call runs in its own `CheckSession`, so independent checks can run at the same time in one process.

| Option | Description |
| --- | --- |
| `checksDeadlock` | Whether a state with no outgoing action is a failure. Defaults to `true` |
| `continuesAfterViolation` | TLC's `-continue`: keep checking after a violation |
| `seed` | Seed for the randomization operators |
| `depthFirstDepth` | TLC's `-dfid`: check depth first to this depth |
| `fingerprintPolynomial` | TLC's `-fp`: polynomial index for fingerprints |
| `coverage` | TLC's `-coverage`, in minutes |
| `lnCheck` | TLC's `-lncheck`: liveness check mode |
| `isSimulation`, `simulationDepth`, `simulationTraceCount` | Simulation mode settings |
| `dumpPath`, `dumpIsDot` | TLC's `-dump` settings |
| `diffTrace` | Print only changed variables in traces |
| `onPrint` | Receives each line the check prints. Defaults to not printing |
| `onProgress` | Receives a `CheckProgress` event as the check runs |

`CheckOptions` has more fields for TLC's other options. Each one carries a one-line comment in `Check.swift`.

| `CheckResult` field | Description |
| --- | --- |
| `status` | A `CheckStatus`, listed below |
| `violation` | The `Violation`, or `nil` |
| `failure` | An `EvaluationFailure` when evaluating the spec failed during the search, or `nil` |
| `generatedStates` | The number of states generated |
| `distinctStates` | The number of distinct states found |
| `queuedStates` | The number of states left on the queue |
| `depth` | The depth of the search |
| `initialStates` | The number of initial states computed, when the check computed them |
| `coverage` | The `CoverageReport` when `coverage` was requested, or `nil` |

`CheckStatus` is one of these strings:

- `success`
- `assumption-violation`
- `invariant-violation`
- `property-violation`
- `liveness-violation`
- `postcondition-violation`
- `periodic-violation`
- `deadlock`
- `error`

A `Violation` has a `name`, a `trace` and a `loopStart`. Each `TraceStep` of the trace has these fields:

| `TraceStep` field | Description |
| --- | --- |
| `action` | The name of the action that took the step, or `nil` for the initial state |
| `label` | TLC's name, parameters and location for the action |
| `location` | Where the action was written |
| `state` | The value of each variable after the step |

A state value is a `TlaValue`; `TLA.formatValue(_:)` turns it into TLA+ text.

## `prove`

`TLA.prove` checks the proofs of a TLA+ module and returns a `ProveResult`. It runs the provers installed on your machine, and [Proving TLA+](/proving) shows how to install them.

```swift
let result = try TLA.prove(spec)
print(result.missingProofCount, result.omittedProofCount)
for obligation in result.obligations {
  print(obligation.status.rawValue, obligation.text)
}
```

| Option | Description |
| --- | --- |
| `workers` | How many provers run at once. Defaults to the number of cores |
| `backends` | The provers for a step that names none, or `"tlapm"` to run an installed tlapm. Defaults to SMT, Zenon, then Isabelle |
| `cache` | The directory that keeps results for the next run. Defaults to `.tla-proofs` |
| `onObligation` | Receives each obligation as soon as it is decided |

A `ProveResult` has three fields: `obligations`, `missingProofCount` and `omittedProofCount`. Each obligation has an `id`, a `location`, a `text` and a `status`.

| `status` | Extra field |
| --- | --- |
| `proved` | `prover`, the backend that proved it |
| `trivial` | None |
| `failed` | `reason` |
| `unsupported` | `reason` |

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

`TlaConfig` holds the configuration as data. Its fields include `initial`, `next`, `specification`, `view`, `invariants`, `properties`, `constraints`, `actionConstraints`, `constants` and `checksDeadlock`. You can change them before building a configuration text:

```swift
var config = try TLA.parseConfig(configSource)
config.invariants.append("TypeOK")
```

## `formatValue`

`TLA.formatValue(value)` prints a `TlaValue` from a trace as TLA+ text. The program at the top of this page prints each `count` with it.

## Errors

The functions throw the classes `TlaError`, `TlaSyntaxError`, `TlaConfigError`, `TlaEvaluationError` and `TlaUnsupportedError`. Each has a `message` and an optional source location. `check` throws when the module or configuration is invalid. When evaluation fails during the search, it returns a result with the status `error` and an `EvaluationFailure`.

The lower-level `SwiftSourceCompiler`, `Contract`, `ModelChecker`, `Reporter` and `CheckOptions` entry points remain available for programs that need TLC's printed output or direct control of a translation.
