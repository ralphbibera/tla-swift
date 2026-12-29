# Installation

TLA-swift ships as a Swift package, which provides the `tla` command and a library. This page shows how to build it, add it to a project, and confirm what you are running.

## Run it without installing

You need a Swift 6 toolchain. Clone the repository and build:

```shell
git clone https://github.com/ralphbibera/tla-swift
cd tla-swift
swift build -c release -j 4
```

The release target builds without whole-module optimization, so a machine with 4 GB of memory can build it. Use `.build/release/tla`; for a faster debug build use `swift build -j 2` and `.build/debug/tla`.

The command checks Swift files and TLA+ specs:

```shell
# translate Swift to TLA+ and check it
.build/debug/tla counter.swift

# check a TLA+ spec
.build/debug/tla Counter.tla
```

`tla tlapm` checks proofs in TLA+ modules with the provers it finds on your `PATH`, such as Z3 and Zenon; it runs the tlapm proof manager in process and does not need an installed `tlapm`. `tla tlapm File.swift` proves a Swift file's invariants by induction; the proof treats `Int` as unbounded, so it does not cover integer overflow. [Proving TLA+](/proving) shows the status.


## Download a release binary

Tagged releases and manual workflow runs publish standalone `tla` archives for Linux x86_64,
Linux arm64, and Apple silicon macOS (`tla-swift-macos-arm64`). Each archive has a matching
`.sha256` file. Extract the archive and run the included `tla` binary; the embedded standard
modules mean the binary does not need a Swift toolchain or a separate modules directory.

The macOS asset is built for the arm64 runner architecture, not as a universal binary.

## Add it to a project

Add the package as a dependency when you want a fixed version of the library:

```swift
dependencies: [
  .package(url: "https://github.com/ralphbibera/tla-swift", branch: "main")
]
```

The package exports the `TLA` library: `compile`, `check`, `prove`, `parseModule`, `parseConfig` and `formatValue`, along with the lower-level `SwiftSourceCompiler`, `SwiftMultiFileCompiler`, `SwiftProofModule`, `Contract`, and `SameCommand` entry points. [API](/api) documents each one.

```swift
import TLA
```

## Which Swift version you need

The package uses `swift-tools-version: 6.0` and declares macOS 13 or later. It has no external dependencies. It was built and tested here with Swift 6.0.3 and Swift 6.3.3 on Ubuntu 24.04.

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

A passing check writes nothing. A failing check of a TLA+ spec writes `<Spec>_TTrace_<number>.tla` and `<Spec>_TTrace_<number>.bin` next to the input; pass `-noGenerateSpecTE` to suppress them. A failing Swift check writes no trace file. `tla tlapm` keeps its results in `.tlacache` in the current folder.

## Next step

Write a seven-line file and watch a run fail in [Check your first file](/quickstart).
