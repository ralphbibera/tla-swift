# Errors

The `TLA` library exports five error classes. This page says when the API throws each one, with an example for each.

## The classes

Every class extends `TlaError`, which conforms to Swift's `Error`. Each error has a `message` and an optional source `location`.

| Error | Thrown when |
| --- | --- |
| `TlaError` | Any of the errors below |
| `TlaSyntaxError` | The module does not parse |
| `TlaConfigError` | The configuration is invalid |
| `TlaEvaluationError` | Evaluating the spec fails |
| `TlaUnsupportedError` | The source or call uses something TLA-swift cannot do |

Catch `TlaError` to handle all of them:

```swift
import TLA

do {
  let spec = try TLA.compile(source: source, fileName: "Counter.tla", config: config)
  _ = TLA.check(spec)
} catch let error as TlaConfigError {
  print("Fix the configuration:", error.message)
} catch let error as TlaError {
  print(error.message)
} catch {
  throw error
}
```

## `TlaSyntaxError`

`TLA.parseModule` and `TLA.compile` throw a `TlaSyntaxError` for a module that does not parse. A definition without a body gives:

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

A `.swift` file with invalid syntax throws a `TlaSyntaxError` carrying the line and column the translator rejected. A module that parses but fails semantic analysis is reported by `TLA.check` as a result whose status is `.error`.

## `TlaConfigError`

`TLA.parseConfig` and `TLA.compile` throw a `TlaConfigError` for text that is not a TLC configuration. A line the configuration reader cannot parse gives:

```text
TLC found an error in the configuration file at line 1
It was expecting TRUE or FALSE, but did not find it.
```

A configuration that names a definition the module does not have is a semantic check result rather than a configuration parse error; the checker reports it with status `.error`.

## `TlaEvaluationError`

`TlaEvaluationError` represents an evaluation that cannot start the search. A configuration with `INIT Init` and no `NEXT` gives:

```text
No next state actions defined to generate successor states from.
```

An evaluation that fails during the search does not throw. `TLA.check` returns a result with the status `.error`, and `result.failure?.message` holds the text. Dividing by zero in `Next` gives a failure whose message is:

```text
The second argument of \div is 0.
```

## `TlaUnsupportedError`

`TLA.compile` throws a `TlaUnsupportedError` for a source it cannot compile, such as a `.ts` file today. `TLA.prove` also uses it when a proof backend is unsupported.

## Errors with other names

The lower-level entry points still throw their own errors. `SwiftSourceCompiler.compile` throws `SwiftSourceError` with `message`, `line` and `column`, and `Contract.translate()` throws `ContractError`. The `tla` command reports those errors with the file path and exits with status 255.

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
