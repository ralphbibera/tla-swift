# Errors

The public `TLA` API throws `TLA.ApiError`, and the CLI reports failures with exit codes and formatted messages. This page describes each error case and exit code.

## `TLA.ApiError`

`TLA.compile`, `TLA.parseModule`, `TLA.parseConfig`, and `TLA.prove` throw `TLA.ApiError`, which conforms to `Error`, `Equatable`, `CustomStringConvertible`, and `LocalizedError`. Both `description` and `errorDescription` return the message string.

| Case | Thrown when |
| --- | --- |
| `.syntax(String, line: Int?, column: Int?)` | The TLA+ module does not parse |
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

`TLA.compile` throws `TLA.ApiError.unsupported` for a source file it cannot compile, such as a `.ts` or `.js` file. `TLA.compile` throws `TLA.ApiError.general` for a Swift compilation, translation or other engine error, and `TLA.prove` throws `TLA.ApiError.general` when proving fails.

## Internal engine error classes

Inside the package, `src/Errors.swift` defines `internal` classes inheriting from `TlaError`: `TlaSyntaxError`, `TlaConfigError`, `TlaEvaluationError`, and `TlaUnsupportedError`. They are not `public`; `TLA.compile`, `TLA.parseModule`, `TLA.parseConfig`, and `TLA.prove` translate them into `TLA.ApiError`, and `TLA.check` turns them into `CheckResult` failures. Unlike `TLA.ApiError.description`, `TlaError.message` is a throwing property (`get throws`), and only `TlaSanyFatalError` carries `location: String?` (while `TlaSyntaxError` carries `failure: SyntaxFailure?` and `sany: SanyReport?`).

## Swift errors

If `swiftc` rejects the source, resolve the compiler error first. If the checker cannot translate the compiled code, it names the unsupported operation. See [Limits](/limits) for real refusals and [CLI exit statuses](/cli#exit-status) for automation.
