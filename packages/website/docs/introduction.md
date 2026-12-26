# Introduction

TLA-swift formally verifies Swift by translating it to TLA+ and model checking it. This page covers what it checks, what it doesn't, who it's for, and what's in these docs.

## What TLA-swift is

TLA-swift is a command, `tla`, and a library, `TLA`. You pass the command a Swift file. TLA-swift translates the file into a TLA+ module, then model checks that module.

TLA+ is a language for describing how a system's state changes. A model checker is a program that visits every state a model can reach. It tests a property in each one. TLC is the model checker that ships with TLA+. TLA-swift includes a reimplementation of TLC in Swift, so you don't need Java.

Here is a file that TLA-swift can check:

```swift
// Counter.swift
var count: Int = 0

func increment() {
  count += 1
}

/// @always
func small() -> Bool { return count < 3 }
```

The top-level `var` is the state. The function that changes state is an action. The function that returns a `Bool` is an invariant, which is a property that must hold in every state.

Run `.build/debug/tla Counter.swift` and the run fails. TLA-swift prints the three calls to `increment` that take `count` from 0 to 3. [Check your first file](/quickstart) shows the full output.

## What it checks that tests don't

A test runs one sequence of calls that you chose. It passes if that sequence behaves. A bug that needs a different sequence stays hidden until someone writes that sequence down.

TLA-swift doesn't ask you for the sequence. It calls every action from every state it has reached. It tests each invariant in each new state. When an invariant returns `false`, TLA-swift prints the calls that led there.

The search is exhaustive over the states the model can reach. Swift's `Int` is checked against all TLA+ integers, so a model stays finite only when its guards bound the values. A `number`-style fixed list of values per parameter is not available for Swift functions yet: function parameters are not supported. [Types and bounds](/types-and-bounds) lists every Swift type the translator accepts.

To cover every integer, prove the file instead with `tla tlapm`. Proving is not supported yet in TLA-swift; the source tree contains a front end, but it is not wired into the `tla` command. [Proving TLA+](/proving) describes the status.

The model is the code. TLA-swift rebuilds the TLA+ module from the Swift file on every run. There is no separate specification file to keep in sync.

## What it doesn't do

TLA-swift is an early research preview. Know these limits before you rely on a passing run:

- A passing run means the properties you wrote held in the states TLA-swift reached. It doesn't mean the program is correct.
- TLA-swift doesn't support all of Swift yet. Some code is translated wrong or not at all.
- Some programs have more states than a run can finish.
- Model checking doesn't replace tests, end-to-end tests or observability. Each one checks a different part of a program.

[Limits](/limits) covers these in detail.

## Who it's for

These docs have two kinds of reader:

- Swift developers who don't know formal verification. You write no TLA+ and no proofs. You mark a function that says what must stay true, then run one command.
- TLA+ users who want TLC without the Java virtual machine. `.build/debug/tla Counter.tla` checks a specification. Proving a module with `tlapm` is not supported yet.

You can also hand the work to a coding agent. The translation is an ordinary program and not a model call, so it costs no tokens. [Use TLA-swift with a coding agent](/coding-agents) has the prompt.

## What's in these docs

The docs have six parts:

- Start here: this page, [Installation](/installation), [Check your first file](/quickstart) and [Concepts](/concepts).
- Checking Swift: how to write state, actions, invariants and temporal properties, and how to read a failure. Start with [State and actions](/state-and-actions).
- TLA+: checking specifications, and proving TLA+ modules. Start with [Checking TLA+](/checking-tla).
- Guides: worked tasks such as [Find a race condition](/finding-a-race) and [Run TLA-swift in continuous integration](/continuous-integration).
- Reference: the [command line](/cli), the [API](/api), the [errors](/errors) and a [glossary](/glossary).
- Project: [How it works](/how-it-works), [Benchmarks](/benchmarks) and [Contributing](/contributing).

Next, [install TLA-swift](/installation) or go straight to [Check your first file](/quickstart), which needs only a build.
