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
| Unsupported Swift construct | A sentence that names the construct and the replacement: `async functions are not supported; remove async and await from this function`, `variadic parameters are not supported; pass an array parameter instead`, `optional chaining is not supported; check for nil before reading the member`, `closures cannot assign values; move the assignment into an action function`, `computed properties are not supported; define a function that returns the value`, `operator declarations are not supported; define a named function instead`, `switch over non-enum values is not supported; use if/else comparisons`, and `methods and properties in enums are not supported; use a helper function outside the enum` |
| Empty file, or no state or actions | `the Swift source declares no state variables` or `the Swift source declares no action functions`; declare a `var` state variable or an action function |
| Ambiguous or unbounded parameter | Give the parameter a finite type, and keep its tested range inside the type's bounds |
| Invariant that is never true | The check fails with the invariant name and the state that violates it; fix the invariant or the action it describes |

Swift-valid syntax the translator does not know is reported as an unsupported construct rather than as a generic parse failure. A missing brace or parenthesis in invalid Swift still reports the token it expected and the line where it stopped.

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
