# Use TLA-swift with a coding agent

A coding agent can run `tla`, read the violation, and report it to you before it edits anything. This page gives the prompt, explains what the agent reads, and shows the output it has to interpret.

## The prompt

Paste this prompt into your coding agent:

```text
Read https://ralphbibera.github.io/tla-swift/llms.txt, then use TLA-swift to formally verify the Swift code in this project. Show me each violation it finds with the steps that cause it, and ask before you change any code.
```

The prompt has three instructions:

1. Read `llms.txt`, so the agent learns the tool from its documentation.
2. Report each violation with its steps, so you see the trace and not a summary.
3. Ask before changing code, so you decide whether the bug is in the code or in the property.

## What llms.txt gives the agent

`https://ralphbibera.github.io/tla-swift/llms.txt` is a short index written for language models. It includes an `Install` section pointing to the one-line installer (`curl -fsSL https://ralphbibera.github.io/tla-swift/install.sh | sh`), [GitHub Releases](https://github.com/ralphbibera/tla-swift/releases), and the source build fallback (`swift build -c release`), followed by links to every page of these docs as Markdown.

If `tla` is not already on `PATH`, the agent installs the verified release binary via `install.sh` (macOS arm64, Linux x86_64, Linux arm64), or falls back to building from source with `swift build -c release`.

The linked pages cover how to model the code, run the check and report a failure, plus the [Limits](/limits) page that says which Swift constructs the translator accepts.

## What the agent runs

If `tla` is missing, the agent installs it first:

```shell
curl -fsSL https://ralphbibera.github.io/tla-swift/install.sh | sh
```

Then the agent runs one command per file or quoted glob:

```shell
tla counter.swift
```

TLA-swift translates the file to TLA+ and model checks it. The translation is an ordinary program and not a model call, so the run itself costs no tokens. The agent spends tokens only to read the output.

For this counter:

```swift
var count: Int = 0

func increment() {
  count += 1
}

func small() -> Bool { return count < 3 }
```

the output is:

```text
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant small is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0

State 2: <increment line 62, col 14 to line 62, col 41 of module counter>
count = 1

State 3: <increment line 62, col 14 to line 62, col 41 of module counter>
count = 2

State 4: <increment line 62, col 14 to line 62, col 41 of module counter>
count = 3

4 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

## What the agent should report

A useful report has the three facts the output carries:

- The property that failed. `Error: Invariant small is violated.` names the function.
- The steps. Each `State` header names the action that ran, and the lines under it give the state after the call.
- The exit status. The command exits with 0 when the run passes and 12 when an invariant fails.

The exit status lets the agent tell a pass from a failure without parsing text. [Run TLA-swift in continuous integration](/continuous-integration) lists the statuses.

The line and column in a `State` header point into the generated TLA+ module, not into your Swift file. The agent should match steps to your code by action name and by the state values.

## Why the agent asks first

A violation has two possible causes. The code is wrong, or the property says something you didn't mean. For the counter, the fix could be a guard in `increment`, or it could be a different bound in `small`. Only you know which one matches your intent.

The properties also come from somewhere. If the agent writes the invariants, read them. A passing run means those invariants held. It doesn't mean the program is correct.

## Where the agent puts models

The translator reads a Swift file or a group of Swift files. Name a model that lives in its own file `[name].tla.swift`; the first such file is the model and supplies the TLA+ module name, and the other Swift files passed in the same command are helpers that can be called without imports. Without a `.tla.swift` input, the first file is the model. State variables and actions may live in any compiled file; a separate model file can hold the state while a helper holds the code under test, as in [Finding a race](/finding-a-race).

## Next step

Give the agent a worked target. [Find a race condition](/finding-a-race) models two clients that read a balance and write it back. The model is short enough to paste into a prompt.
