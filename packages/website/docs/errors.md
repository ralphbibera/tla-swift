# Errors

The public `TLA` API throws `TLA.ApiError`, and the CLI reports failures with exit codes and formatted messages. This page describes each error case and exit code.

## `TLA.ApiError`

`TLA.compile`, `TLA.parseModule`, `TLA.parseConfig`, and `TLA.prove` throw `TLA.ApiError`, which conforms to `Error`, `Equatable`, `CustomStringConvertible`, and `LocalizedError`. Both `description` and `errorDescription` return the message string.

| Case | Thrown when |
| --- | --- |
| `.syntax(String, line: Int?, column: Int?)` | The TLA+ module or Swift source does not parse |
| `.config(String)` | The configuration is invalid |
| `.unsupported(String)` | The source file uses an unsupported language (such as JS or TS) |
| `.general(String)` | A contract error, prover failure, or other engine error occurs |

Handle cases with a `switch` or pattern match:

```swift
import TLA

do {
  let spec = try TLA.compile(source: source, fileName: "Counter.tla", config: config)
  let result = TLA.check(spec)
  if result.status == .error, let failure = result.failure {
    print(failure.message)
  }
} catch TLA.ApiError.config(let message) {
  print("Fix the configuration:", message)
} catch let error as TLA.ApiError {
  print(error.description)
} catch {
  throw error
}
```

## `.syntax`

`TLA.parseModule` and `TLA.compile` throw `TLA.ApiError.syntax` for a module that does not parse. A definition without a body gives:

```tla
---- MODULE Bad ----
VARIABLE count
Init == count =
Next == count' = count + 1
====
```

```text
Was expecting "Expression or Instance"
Encountered "Beginning of definition" at line 3, column 9 and token "=="
```

A `.swift` file with invalid syntax also throws `TLA.ApiError.syntax` carrying the `line` and `column` the translator rejected. A module that parses but fails semantic analysis is reported by `TLA.check` as a `CheckResult` with `status == .error`.

## `.config`

`TLA.parseConfig` and `TLA.compile` throw `TLA.ApiError.config` for text that is not a TLC configuration. A line the configuration reader cannot parse gives:

```text
TLC found an error in the configuration file at line 1
It was expecting TRUE or FALSE, but did not find it.
```

A configuration that names a definition the module does not have is a semantic check result rather than a configuration parse error; `TLA.check` reports it with `status == .error`.

## Check and evaluation failures

`TLA.check` does not throw. When evaluation cannot start or fails during the search, it returns a `CheckResult` with `status == .error`, and `result.failure?.message` holds the text. A configuration with `INIT Init` and no `NEXT` gives:

```text
No next state actions defined to generate successor states from.
```

Dividing by zero in `Next` gives a failure whose message is:

```text
The second argument of \div is 0.
```

## `.unsupported` and `.general`

`TLA.compile` throws `TLA.ApiError.unsupported` for a source file it cannot compile, such as a `.ts` or `.js` file. `TLA.compile` throws `TLA.ApiError.general` for a `ContractError` or other engine error, and `TLA.prove` throws `TLA.ApiError.general` when proving fails.

## Internal engine error classes

Inside the package, `src/Errors.swift` defines `internal` classes inheriting from `TlaError`: `TlaSyntaxError`, `TlaConfigError`, `TlaEvaluationError`, and `TlaUnsupportedError`. They are not `public`; `TLA.compile`, `TLA.parseModule`, `TLA.parseConfig`, and `TLA.prove` translate them into `TLA.ApiError`, and `TLA.check` turns them into `CheckResult` failures. Unlike `TLA.ApiError.description`, `TlaError.message` is a throwing property (`get throws`), and only `TlaSanyFatalError` carries `location: String?` (while `TlaSyntaxError` carries `failure: SyntaxFailure?` and `sany: SanyReport?`).

## Errors with other names

The lower-level public entry points throw their own errors. `SwiftSourceCompiler.compile` throws `SwiftSourceError` with `message`, `line` and `column`, `SwiftMultiFileCompiler.compile` throws `SwiftSourceFileError` or `SwiftSourceError`, and `Contract.translate()` throws `ContractError`. The `tla` command reports those errors with the file path and exits with status 255.

## Swift source mistakes

When a `.swift` file cannot be translated, the CLI prints one line with the file, line, column, the reason, and what to change:

```text
Error: Counter.swift:12:9: unknown variable 'countt'; declare it with var or let, or fix the spelling
```

The translator reports these groups of mistakes:

| Mistake | What the message says |
| --- | --- |
| Misspelled name | `unknown variable`, `unknown function`, `unknown type`, or `struct 'S' has no field 'b'`, with the declaration or spelling to fix |
| Wrong type | The expected and found type, such as `cannot assign String to state variable 'x' of type Int` or `function 'f' returns Bool, not declared Int` |
| Missing or extra return | `must contain a single return expression` and where to add or remove the `return` |
| Missing, extra, or mislabeled argument | The expected argument label and count, such as `function 'f' takes 1 argument(s), found 0` |
| Duplicate names | `duplicate state variable`, `duplicate function`, or `duplicate type`, naming the collision |
| Unsupported Swift construct | A sentence that names the construct and the replacement: `variadic parameters are not supported; pass an array parameter instead`, `closures cannot assign values; move the assignment into an action function`, `computed properties are not supported; define a function that returns the value`, `operator declarations are not supported; define a named function instead`, `switch over non-enum values is not supported; use if/else comparisons` |
| Empty file, or no state or actions | `the Swift source declares no state variables` or `the Swift source declares no action functions`; declare a `var` state variable or an action function |
| Ambiguous or unbounded parameter | Give the parameter a finite type, and keep its tested range inside the type's bounds |
| Invariant that is never true | The check fails with the invariant name and the state that violates it; fix the invariant or the action it describes |

Swift-valid syntax the translator does not know is reported as an unsupported construct rather than as a generic parse failure. A missing brace or parenthesis in invalid Swift still reports the token it expected and the line where it stopped.

## Exit codes in the CLI

The `tla` command reports every error as an exit status:

| Error | Exit code |
| --- | ---: |
| Usage error, such as an unknown option or missing input file | 1 |
| Assumption, postcondition, or periodic violation | 10 |
| Deadlock reached | 11 |
| Invariant or safety property violated | 12 |
| Liveness (temporal) property violated | 13 |
| Assertion (`Assert`) violated | 14 |
| Spec evaluation failure (for example, no next-state action) | 75 |
| Safety evaluation failure (error evaluating an invariant or safety property) | 76 |
| Liveness evaluation failure (error evaluating a temporal property) | 77 |
| TLA+ parse or semantic error, or unreadable module | 150 |
| TLA+ configuration could not be read | 151 |
| A Swift source error, or an evaluation error during the search | 255 |

The [CLI reference](/cli) lists every exit code, including the ones for violations.
