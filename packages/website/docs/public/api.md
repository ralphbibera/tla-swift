# API reference

The `TLA` library exposes `SwiftSourceCompiler`, `Contract`, `ModelChecker`, `Reporter`, `CheckOptions` and `runTlapm`. This page shows each entry point with a program you can run.

## A script that compiles and checks

Add the package to a project as [Installation](/installation) shows, and make this an executable target that imports `TLA`:

```swift
import Foundation
import TLA

let source = """
var count: Int = 0

func increment() {
  count += 1
}

func small() -> Bool { return count < 3 }
"""

let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Counter")
let output = try contract.translate()
print(contract.name)
print(contract.invariants.keys.sorted())
print(output.config)
var lines: [String] = []
let status = try contract.check(reporter: Reporter { lines.append($0) })
print("status \(status)")
for line in lines where line.hasPrefix("Error: Invariant") { print(line) }
```

The program prints:

```text
Counter
["ModuleTypes", "small"]
INIT Init
NEXT Next
INVARIANT ModuleTypes
INVARIANT small
CHECK_DEADLOCK FALSE

status 12
Error: Invariant small is violated.
```

`status` is the TLC exit code: 12 means an invariant was violated.

## `SwiftSourceCompiler`

`SwiftSourceCompiler.compile(source:moduleName:)` compiles Swift source text and returns a `Contract`. `compile(file:)` reads a `.swift` file and takes the module name from its file name. Both throw `SwiftSourceError` for source the translator rejects.

`SwiftSourceCompiler.translate(source:moduleName:)` and `translate(file:)` compile and translate in one call, returning the generated module and configuration as `(module: String, config: String)`.

The module name must be supplied for source text. The Swift file is translated in one pass; there is no separate load step for imported files.

## `Contract`

`Contract.translate()` returns `(module: String, config: String)` without writing files. `Contract.check(reporter:options:)` checks the generated model in memory and returns the TLC exit code.

| `Contract` field | Description |
| --- | --- |
| `name` | The TLA+ module name |
| `initial`, `initialDomains` | The initial assignments and typed initial domains |
| `actions` | The action definitions, with their guards and updates |
| `invariants` | The invariants, including generated ones |
| `constraints`, `actionConstraints` | The state and action constraints |
| `properties` | Temporal properties |
| `fairness` | Weak and strong fairness entries |
| `view`, `symmetricSets`, `refinements` | The configuration extras for `VIEW`, `SYMMETRY` and refinements |
| `externalModules` | Source of extra modules the generated module needs |
| `skippedFunctions`, `exportedFunctionCount` | Functions the translator did not translate, and how many it saw |
| `checksDeadlock` | Whether the generated configuration checks deadlocks |

You can construct a `Contract` directly with its public initializer and the `ContractExpression`, `ContractAction` and related types, then call `translate()` or `check`.

## `check`

`Contract.check(reporter:options:)` returns an `Int32` exit code. For a TLA+ module held as text, call `ModelChecker.run`:

```swift
import Foundation
import TLA

let module = """
---- MODULE Lamp ----
VARIABLE lamp
Init == lamp = "off"
Next ==
  \\/ lamp = "off" /\\ lamp' = "on"
  \\/ lamp = "on" /\\ lamp' = "off"
====
"""

let config = """
INIT Init
NEXT Next
"""

var output = ""
let status = ModelChecker.run(
  module: "Lamp", config: config, options: CheckOptions(),
  reporter: Reporter { output += $0 }
) { name in name == "Lamp" ? module : nil }
print(status)
print(output.components(separatedBy: "\n").first { $0.hasPrefix("Model checking") } ?? "")
```

```text
0
Model checking completed. No error has been found.
```

`readModule` returns the source of any module the check asks for; return `nil` for a module that is not loaded. The built-in modules are available as usual.

| `CheckOptions` field | Description |
| --- | --- |
| `checksDeadlock` | Whether a state with no outgoing action is a failure. Defaults to `true` |
| `continuesAfterViolation` | TLC's `-continue`: keep checking after a violation |
| `seed` | Seed for the randomization operators |
| `depthFirstDepth` | TLC's `-dfid`: check depth first to this depth |
| `fingerprintPolynomial` | TLC's `-fp`: polynomial index for fingerprints |
| `coverage` | TLC's `-coverage`, in minutes |
| `isSimulation`, `simulationDepth`, `simulationTraceCount` | Simulation mode settings |
| `dumpPath`, `dumpIsDot` | TLC's `-dump` settings |
| `diffTrace` | Print only changed variables in traces |
| `lnCheck` | TLC's `-lncheck`: liveness check mode |

`Reporter` receives each output line through its closure. `isToolMode`, `showsWarnings`, `suppressedCodes` and `errorCodes` control its formatting.

## `prove`

The library has no Swift `prove` function and no per-obligation result type. `runTlapm(_:)` is the public entry point used by `tla tlapm`; it takes the command-line arguments as `[String]` and returns the exit code after running the installed TLAPS `tlapm`. It does not take a `Contract` or a Swift file.

## `parseModule` and `parseConfig`

There is no public `parseModule` or `parseConfig`. `ModelChecker.run` takes the TLA+ module source through its `readModule` closure and the configuration text directly. Configuration values are edited as text before a check; `Contract` exposes the configuration it generates through `translate().config`.

## `formatValue`

There is no public value-formatting function. Trace states and expression values are printed as TLA+ text by the checker through the `Reporter`.

## Errors

`SwiftSourceCompiler.compile` and `translate` throw `SwiftSourceError`; `Contract.translate()` throws `ContractError`. A failing check returns a nonzero exit status from `Contract.check` or `ModelChecker.run` and reports its message through the `Reporter`. [Errors](/errors) lists the messages and exit codes.
