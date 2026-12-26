# Errors

The `TLA` library throws `SwiftSourceError` and `ContractError`. The `tla` command prints an error and exits with a status. This page says when each one appears, with a real message for each.

## The error types

The library has no class hierarchy. Each error is a Swift type you catch by name.

| Error | Thrown when |
| --- | --- |
| `SwiftSourceError` | The Swift source has a syntax or type error |
| `ContractError` | The contract cannot be translated to a module |
| A TLA+ checker status | The module, configuration or evaluation fails; the status is an exit code, not a Swift error |

Catch `SwiftSourceError` to handle a bad Swift input:

```swift
import TLA

let bad = """
var count: Int = 0
func step() {
  count = "oops"
}
"""

do {
  _ = try SwiftSourceCompiler.compile(source: bad, moduleName: "BadAssign")
} catch let error as SwiftSourceError {
  print("SwiftSourceError \(error)")
} catch let error as ContractError {
  print("ContractError \(error)")
}
```

```text
SwiftSourceError 3:3: cannot assign String to state variable 'count' of type Int
```

`SwiftSourceError` carries `message`, `line` and `column`. Its description is `line:column: message`.

## Swift source errors

`SwiftSourceCompiler.compile` and `translate` throw `SwiftSourceError` for Swift the translator does not accept. The `tla` command reports the same message with the file path and exits with status 255. A wrong assignment:

```swift
var count: Int = 0
func step() {
  count = "oops"
}
```

```text
Error: BadAssign.swift:3:3: cannot assign String to state variable 'count' of type Int
```

An operator that is rejected because Swift and TLA+ disagree:

```swift
var x: Int = 1
func step() {
  x = x / 2
}
```

```text
Error: Div.swift:3:9: operator '/' is not supported: Swift and TLA+ division differ
```

A file with state and no action functions fails translation the same way:

```text
Error: NoActions.swift:1:1: the Swift source declares no action functions
```

`ContractError` is thrown when a contract assembled through the library has no variables, no actions, a duplicate or invalid name, an unknown variable or action, or an initial value that is not constant.

## Syntax and semantic errors in TLA+

A module that does not parse reports SANY's message and exits with status 150. This `Bad.tla` has a definition without a body:

```tla
---- MODULE Bad ----
VARIABLE count
Init == count =
Next == count' = count + 1
====
```

```text
***Parse Error***
Was expecting "Expression or Instance"
Encountered "Beginning of definition" at line 3, column 9 and token "==" 

Residual stack trace follows:
Definition starting at line 3, column 1.
Module body starting at line 2, column 1.
Module definition starting at line 1, column 1.

Fatal errors while parsing TLA+ spec in file Bad
In module Bad
Could not parse module Bad from file Bad.tla
*** Errors: 1
In module Bad
Could not parse module Bad from file Bad.tla
Error: Parsing or semantic analysis failed.
```

A module that parses but names something it does not declare exits with status 150 too:

```text
Semantic errors:
*** Errors: 1
line 3, col 13 to line 3, col 13 of module ParseSem
Unknown operator: `y'.
Error: Parsing or semantic analysis failed.
```

A module that extends a module the checker cannot find gives:

```text
Fatal errors while parsing TLA+ spec in file ExtendsNope
In module ExtendsNope
Cannot find source file for module Nope imported in module ExtendsNope.
*** Errors: 1
In module ExtendsNope
Cannot find source file for module Nope imported in module ExtendsNope.
Error: Parsing or semantic analysis failed.
```

## Configuration errors

A line the configuration reader cannot parse exits with status 151:

```text
Error: TLC found an error in the configuration file at line 1
It was expecting TRUE or FALSE, but did not find it.
```

A configuration that names a definition the module does not have also exits with status 151:

```text
Starting... (2026-12-26 22:10:42)
Error: The invariant Bad specified in the configuration file
is not defined in the specification.
```

## Evaluation errors

A configuration with `INIT Init` and no `NEXT` exits with status 75:

```text
Starting... (2026-12-26 22:10:25)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 22:10:25.
Error: No next state actions defined to generate successor states from.
```

An expression that fails during the search prints the error, the states reached and the expression positions, and exits with status 255. Dividing by zero in `Next`:

```text
Starting... (2026-12-26 22:10:25)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 22:10:25.
Error: The second argument of \div is 0.
Error: The behavior up to this point is:
State 1: <Initial predicate>
x = 0

Error: The error occurred when TLC was evaluating the nested
expressions at the following positions:
0. Line 5, column 9 to line 5, column 30 in EvalFail
1. Line 5, column 9 to line 5, column 20 in EvalFail
2. Line 5, column 13 to line 5, column 20 in EvalFail


1 states generated, 1 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 1.
```

The library returns the same exit status from `Contract.check` and `ModelChecker.run`.

## Unsupported features

There is no `TlaUnsupportedError` equivalent. Unsupported Swift syntax throws `SwiftSourceError` (shown above), and an unsupported TLA+ construct fails as a parse or semantic error. Some TLC command-line options are accepted for compatibility and then ignored; [CLI reference](/cli) lists the ones that change how the check runs.

## Exit codes in the CLI

The `tla` command reports every error as an exit status:

| Error | Exit code |
| --- | ---: |
| Usage error, such as an unknown option | 1 |
| Deadlock reached | 11 |
| Invariant violated | 12 |
| Temporal property violated | 13 |
| No next-state action | 75 |
| TLA+ parse or semantic error, or unreadable module | 150 |
| TLA+ configuration could not be read | 151 |
| A Swift source error, or an evaluation error during the search | 255 |

The [CLI reference](/cli) lists every exit code, including the ones for violations.
