# Installation

TLA-swift ships as a Swift package, which provides the `tla` command and a library. This page shows how to build it, add it to a project, and confirm what you are running.

## Run it without installing

You need a Swift 6 toolchain and zlib development headers. macOS ships zlib with the system SDK; on Debian or Ubuntu install `zlib1g-dev`:

```shell
sudo apt-get install zlib1g-dev
```

Clone the repository and build:

```shell
git clone https://github.com/ralphbibera/tla-swift
cd tla-swift
swift build -j 2
```

The command checks Swift files and TLA+ specs:

```shell
# translate Swift to TLA+ and check it
.build/debug/tla counter.swift

# check a TLA+ spec
.build/debug/tla Counter.tla
```

`tla tlapm` runs provers such as Z3 and Zenon. Proving is not supported yet: the front end exists in the source tree, but the provers it needs are not ported. [Proving TLA+](/proving) shows the status.

## Add it to a project

Add the package as a dependency when you want a fixed version of the library:

```swift
dependencies: [
  .package(url: "https://github.com/ralphbibera/tla-swift", branch: "main")
]
```

The package exports the `TLA` library: `ModelChecker`, `SwiftSourceCompiler` and the contract types. [API](/api) documents each one.

```swift
import TLA
```

## Which Swift version you need

The package uses `swift-tools-version: 6.0` and declares macOS 13 or later. It has no Swift package dependencies, but links the system zlib library. It was built and tested here with Swift 6.0.3 on Ubuntu 24.04.

## Confirm the version

The command has no `--version` flag; it rejects it with `unrecognized option`. Run the command with no file to see what it reports:

```shell
.build/debug/tla
```

```text
Error: Error: Missing input TLA+ module.
Usage: java tlc2.TLC [-help] [-option] inputfile
```

The run exits with status 1 because it had no input. The banner says `TLC2` in error messages because TLA-swift prints the same output format as TLC. The `-h` help page names the binary's build timestamp, not a package version.

## Print the options

Pass `-help` or `-h` to print the option list:

```shell
.build/debug/tla -help
```

The text is TLC's own help page, because the command takes TLC's options. Options start with one dash. `--help` and `--version` are not options, and the command rejects them with `unrecognized option`.

[Command line](/cli) lists the options that TLA-swift supports for each kind of input.

## Files a run writes

A check writes nothing, for a Swift file or a TLA+ module. Two other commands write files:

- A failing check of a TLA+ spec in tla-ts writes `Spec_TTrace_<number>.tla` and `Spec_TTrace_<number>.bin` next to the spec. TLA-swift does not write these files yet.
- `tla tlapm` keeps results in `.tlacache` in the current folder. Proving is not supported yet.

## Next step

Write a seven-line file and watch a run fail in [Check your first file](/quickstart).
