---
name: tla
description: Use tla-swift to model-check Swift code and TLA+ specs. Use to verify invariants, find race conditions, check workflows for liveness failures, or explain a counterexample.
---

# TLA

Use tla-swift to check app behavior with TLA+, without the JVM. Read the implementation, model the relevant behavior, run the checker, and explain each violation with its counterexample.

## Model the app

1. Read the code and tests behind the behavior you're checking. Identify the state, actions, initial conditions, and expected properties. Follow calls across files when they affect the model.
2. tla-swift checks one file. Put the state in top-level `var` or `let` declarations of a Swift model file and the steps in functions that change it. The translator has no imports, classes or calls to other functions yet, so write a standalone model that mirrors the code under test, or write a `.tla` spec with a `.cfg` file. Keep each modeled action traceable to the implementation.
3. Choose finite bounds for actors, requests, queues, retries, and values. The translator bounds each Swift type itself: an `Int` takes -3 to 3, a `String` takes `""`, `"a"` and `"b"`, and arrays hold up to 3 items. Pick `Int` values and `Bool` flags that fit inside those bounds, and state what the model leaves out.
4. Encode the expected properties as functions. A zero-argument function that returns `Bool` is an invariant; tag it `/// @always`. Tag a liveness property `/// @eventually`, `/// @alwaysEventually`, `/// @eventuallyAlways` or `/// @leadsTo other`. Tag an action `/// @fair` or `/// @strongFair` only when the system gives that scheduling guarantee.

An action is an atomic step in the model. Split operations into separate functions at boundaries where another actor can intervene. Keep an early `return` at the top of the action as its guard: guards after another statement are rejected. For example:

```swift
var stock: Int = 2
var reserved: Int = 0

func reserve() {
  if reserved == 3 { return }
  reserved += 1
}

func ship() {
  if reserved == 0 { return }
  reserved -= 1
  stock -= 1
}

/// @always
func stockIsNotNegative() -> Bool { return stock >= 0 }
```

Today the Swift translator supports top-level `var` and `let` state of `Int`, `Bool`, `String` and collection types, typed action parameters, early-return and `guard ... else { return }` guards, `if`/`else`, local `let`, the ternary operator, `+`, `-`, `*`, comparisons, `&&`, `||` and `!`. It rejects function calls, parameters on properties, classes, structs as state, enum literals, asynchronous code, loops, `switch`, division, `%`, and any function that returns something other than `Void` or `Bool`. A state value outside its type's bounds fails the generated `ModuleTypes` invariant; that is a model-bound problem, not an app bug.

Run `.build/debug/tla` from a checkout of the repository, built with `swift build -j 2`. The package is not on a registry.

## Read the docs

The rules for what tla-swift checks change between versions, so read them from the docs before you write or run a model. Don't rely on what you remember.

1. Fetch `https://ralphbibera.github.io/tla-swift/llms.txt`. It links every page of the docs as Markdown.
2. Read the pages for the work in front of you:
   - [State and actions](https://ralphbibera.github.io/tla-swift/state-and-actions.md) says what counts as state and what counts as an action
   - [Invariants and checks](https://ralphbibera.github.io/tla-swift/invariants.md) covers the rules tla-swift evaluates in every state
   - [Types and bounds](https://ralphbibera.github.io/tla-swift/types-and-bounds.md) lists the values each type takes
   - [Temporal properties](https://ralphbibera.github.io/tla-swift/temporal-properties.md) covers liveness, fairness and the tags that are not supported yet
   - [Separate models](https://ralphbibera.github.io/tla-swift/separate-models.md) says what single-file models can do today
   - [Reading a failure](https://ralphbibera.github.io/tla-swift/reading-a-failure.md) explains the output of a failing run
   - [Limits](https://ralphbibera.github.io/tla-swift/limits.md) says what a passing run doesn't tell you
   - [CLI reference](https://ralphbibera.github.io/tla-swift/cli.md) lists every option and exit status
   - [Checking TLA+ files](https://ralphbibera.github.io/tla-swift/checking-tla.md) covers `.tla` and `.cfg` files
3. If the docs and the built command disagree, trust `.build/debug/tla -help` and the checker's own output.

The docs say what tla-swift does. These rules say how to use it honestly:

- Never weaken an invariant or add a guard to make a run pass. Change a property only when the requirements justify it.
- Add a fairness tag only when the implementation or its environment gives that scheduling guarantee.
- Keep reachable state inside the bounds. A guard that stops the model before a bug hides the bug.
- Never describe a feature from tla-ts that tla-swift does not support yet, such as `@view`, `@constraint`, `@refines` or `tla tlapm`.

## Run and investigate

Run the checker directly:

```sh
.build/debug/tla Counter.swift
.build/debug/tla Checkout.tla -config Checkout.cfg
```

Use the command that matches the model. Keep the checker output and exit status. Read warnings and errors. A Swift compile error, a `ModuleTypes` failure, or an unfinished search isn't a passing result. A Swift file that uses unsupported syntax is rejected with status 255 and a file, line and column; it is not skipped.

A failing invariant prints a trace. For example, the stock model above fails:

```text
Error: Invariant stockIsNotNegative is violated.
```

followed by the states from `<Initial predicate>` to the violation. For each violation, read the complete counterexample. Map its actions and values back to the app's code. For a liveness failure, explain the repeating cycle or stuttering that prevents progress. Distinguish an implementation defect from an inaccurate model or an unsupported assumption.

If fixing the app is in scope, add a regression test for the counterexample, fix its cause, and rerun the model and relevant tests. Correct a model only when the implementation or requirements justify the change. Preserve the failing property.

Report the checked files, properties, bounds, assumptions, and completed search statistics. Include the command and numbered steps for each violation. A passing result applies to the explored model and its bounds. Identify modeled behavior separately from code checked directly.
