# Installation

Install the prebuilt `tla` binary with one command, download a release archive directly, add the `TLA` Swift package, or build from source. This page covers each option and how to confirm what you are running.

## Install a release binary

On macOS (arm64), Linux (x86_64), or Linux (arm64), install the latest release binary into `$HOME/.local/bin`:

```shell
curl -fsSL https://ralphbibera.github.io/tla-swift/install.sh | sh
```

The installer downloads the matching archive and `SHA256SUMS` from [GitHub Releases](https://github.com/ralphbibera/tla-swift/releases), verifies the SHA-256 checksum using `sha256sum` or `shasum -a 256`, and installs `tla` into `TLA_INSTALL_DIR` (default `$HOME/.local/bin`). Set `TLA_VERSION=v0.1.0` to pin a specific release.

You can also download archives directly from [GitHub Releases](https://github.com/ralphbibera/tla-swift/releases):

| Platform | Archive |
| --- | --- |
| macOS (Apple silicon, arm64) | `tla-swift-macos-arm64.tar.gz` |
| Linux with glibc 2.35 or newer (x86_64) | `tla-swift-linux-x86_64.tar.gz` |
| Linux with glibc 2.35 or newer (arm64) | `tla-swift-linux-arm64.tar.gz` |

The Linux builds run on Ubuntu 22.04, Debian 12 and newer. There are no builds for Intel Macs or Windows. The archive includes the standard TLA+ modules. Checking Swift code also requires a Swift toolchain with `swiftc` on your PATH. [Proving](/proving) requires separate provers.

## Add it to a project

Add the package as a dependency in `Package.swift`:

```swift
dependencies: [
  .package(url: "https://github.com/ralphbibera/tla-swift", from: "0.1.0")
]
```

The `TLA` library provides `compile`, `check`, `prove`, `parseModule`, `parseConfig` and `formatValue`. See the [API reference](/api).

## Build from source

You need a Swift 6 toolchain. Clone the repository and build a release binary:

```shell
git clone https://github.com/ralphbibera/tla-swift
cd tla-swift
swift build -c release
```

Use `.build/release/tla`. On machines with 4 GB of memory, pass `-j 4`; for a faster debug build, use `swift build -j 2` and `.build/debug/tla`.

## Which Swift version you need

The package uses `swift-tools-version: 6.0` and declares macOS 13 or later. It has no external dependencies. It was built and tested with Swift 6.0.3 and Swift 6.3.3 on Ubuntu 24.04.

## Confirm the version

The command has no `--version` flag; it rejects it with `unrecognized option`. Run the command with no file. The first line names the version:

```shell
.build/debug/tla
```

```text
TLC2 Version 0.1.0 (rev: tla-swift)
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

Check a checkout against a separate rule in [Check your first file](/quickstart).
