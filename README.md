# TLA-swift

Formally verify Swift code with [TLA+](https://github.com/tlaplus/tlaplus).

Under the hood, TLA-swift is a translator that turns a subset of Swift into TLA+, checked by a reimplementation of [TLC](https://github.com/tlaplus/tlaplus) written in Swift that needs no Java.

This is a Swift port of [tla-ts](https://github.com/aidenybai/tla-ts) by Aiden Bai. The port is in progress: its Swift language subset is smaller than tla-ts and some TLA+ behaviour still differs. [Limits](https://ralphbibera.github.io/tla-swift/limits) lists what is missing.

[Visit website](https://ralphbibera.github.io/tla-swift/)

## How it works

1. Build the command with `swift build -j 2`.
2. Run `.build/debug/tla [file].swift`.
3. TLA-swift translates Swift into TLA+.
4. TLA-swift model checks the Swift code and finds violations.

Here, TLA-swift checks a counter:

```swift
// Counter.swift
var count: Int = 0

func increment() {
  count += 1
}

/// @always
func small() -> Bool { return count < 3 }
```

The top-level `var` is a TLA+ variable, `increment` an action and `small` an invariant. TLA-swift builds that TLA+ module in memory on every run; there is no separate specification file to keep in sync. The run fails after three calls to `increment` with `Invariant small is violated.` and exits with status 12. [Check your first file](https://ralphbibera.github.io/tla-swift/quickstart) walks through the output.

## Install

Paste this prompt into your coding agent:

```text
Read https://ralphbibera.github.io/tla-swift/llms.txt, then use TLA-swift to formally verify the Swift code in this project. Show me each violation it finds with the steps that cause it, and ask before you change any code.
```

Or install it yourself. You need a Swift 6 toolchain:

```shell
git clone https://github.com/ralphbibera/tla-swift
cd tla-swift
swift build -c release -j 4
```

Use `.build/release/tla` for the release binary, or `swift build -j 2` for the faster-building debug binary at `.build/debug/tla`.

You can also add the `TLA` library to a Swift package:

```swift
dependencies: [
  .package(url: "https://github.com/ralphbibera/tla-swift", branch: "main")
]
```

## CLI

Pass a Swift file or a TLA+ spec:

```shell
# translate Swift to TLA+ and check it
.build/debug/tla counter.swift

# check a TLA+ spec
.build/debug/tla Counter.tla
```

For a TLA+ spec, TLA-swift reads `Counter.cfg` from the same folder and takes TLC's options. `tla tlapm` checks proofs with an installed TLAPS. [Proving](https://ralphbibera.github.io/tla-swift/proving) shows the status.

Separate model files and imports are covered in [Separate models](https://ralphbibera.github.io/tla-swift/separate-models).

## Docs

The [docs](https://ralphbibera.github.io/tla-swift/) cover everything TLA-swift does:

- [Check your first file](https://ralphbibera.github.io/tla-swift/quickstart) walks through one run and its failure
- [State and actions](https://ralphbibera.github.io/tla-swift/state-and-actions) covers `var`, `let` and actions
- [Invariants and checks](https://ralphbibera.github.io/tla-swift/invariants) covers the functions checked in every state
- [Types and bounds](https://ralphbibera.github.io/tla-swift/types-and-bounds) lists the values each type takes
- [Temporal properties](https://ralphbibera.github.io/tla-swift/temporal-properties) covers tags such as `@always` and `@fair`
- [CLI reference](https://ralphbibera.github.io/tla-swift/cli) lists every option and exit status
- [API reference](https://ralphbibera.github.io/tla-swift/api) covers `TLA.compile`, `TLA.check`, `TLA.prove` and the result types
- [Errors](https://ralphbibera.github.io/tla-swift/errors) lists the errors the command reports

## Benchmarks

Benchmarks are not published yet. The port is still widening its Swift language support, so timings would not compare like for like.

## Development

The toolchain needs Swift 6. The package uses `swift-tools-version: 6.0` and was built with Swift 6.0.3 and Swift 6.3.3 on Ubuntu 24.04. On a machine with one CPU and little memory, `-j 1` is a safer build flag.

```shell
swift build -j 2
swift test
```

The example sources live in `examples/swift-source`: `Counter.swift` passes, and `Race.swift` fails its invariant with status 12.

Run `sh scripts/setup.sh` once per clone to install the commit, staged-change and push hooks.

The docs site is a VitePress app in `packages/website`. It needs Node 24:

```shell
cd packages/website
npm install
npm run dev
```

`npm run build` builds the site. Running examples from the docs against your build checks the pasted output:

```shell
TLA_BIN=$(pwd)/.build/debug/tla npm --prefix packages/website run check:examples
```

## License

Modified MIT license in [LICENSE](LICENSE), which names Aiden Bai (original TypeScript implementation) and Ralph Bibera (Swift port) and holds the third-party notices for the bundled TLA+ modules.
