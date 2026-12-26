# CLI reference

The command is `tla`. It checks a TLA+ module or a Swift source file. Everything in this page was run against the current `main` build.

## Usage

```text
Usage: tla file.tla|file.swift [-config file.cfg] [-seed n] [-tool] [-deadlock] [-continue]
    [-nowarning] [-dfid depth]
  -config     Use this configuration instead of the module's sibling .cfg file
  -seed       Use this seed for the Randomization and RandomElement operators
  -tool       Emit TLC tool messages
  -deadlock   Disable deadlock checking
  -continue   Continue after a violation
  -nowarning  Suppress warnings
  -dfid       Check depth first with the given maximum depth

A .swift file is compiled to TLA+ and checked in memory. Swift source errors are
reported with file, line and column.
```

`-h`, `-help` and `--help` print this text and exit 0. Options may appear before or after the file argument.

## File arguments

The command takes exactly one file:

| Argument | What is checked |
| --- | --- |
| `Counter.swift` | The Swift file is translated in memory to a TLA+ module and a configuration, then checked |
| `Lamp.tla` | The TLA+ module is checked with `Lamp.cfg` in the same directory, or with `-config` |
| `Lamp` | The same as `Lamp.tla`; `.tla` is appended when there is no suffix |

For a TLA+ module, a configuration file is required. Without `-config`, the default is the sibling file with the same base name and a `.cfg` extension. A `.swift` file uses its generated configuration; passing `-config` with a `.swift` file is rejected.

## Options

| Option | Description |
| --- | --- |
| `-config <file>` | Use this configuration instead of the sibling `.cfg`. A `.cfg` suffix is added when missing |
| `-seed <n>` | Seed for the `Randomization` and `RandomElement` operators. Defaults to 0 |
| `-tool` | Emit TLC tool messages, framed with `@!@!@STARTMSG` and `@!@!@ENDMSG` |
| `-deadlock` | Disable deadlock checking. Overrides the configuration |
| `-continue` | Continue after an invariant violation instead of stopping |
| `-nowarning` | Suppress warnings |
| `-dfid <depth>` | Check depth first, up to the given maximum depth |

### Depth-first example

The `Lamp.tla` model from [Checking TLA+ files](checking-tla.md) has two states and no failure. Running it with `-dfid 2` prints a depth-first summary:

```sh
.build/debug/tla -dfid 2 Lamp.tla
```

```text
Starting... (2026-12-26 20:53:42)
Finished computing initial states: 1 states generated, with 1 of them distinct.
Starting level 2: 1 states generated, 1 distinct states found.
Progress: 2 states generated, 2 distinct states found.
2 states generated, 2 distinct states found.
```

### Tool output

With `-tool`, each message is wrapped for TLC tooling. A failing invariant prints blocks such as:

```text
@!@!@STARTMSG 2110:1 @!@!@
Invariant LampOff is violated.
@!@!@ENDMSG 2110 @!@!@
```

## Exit status

| Status | Meaning | Example |
| --- | --- | --- |
| 0 | The check completed with no error | A passing Swift file or TLA+ module |
| 1 | A command-line option has a bad value | `-dfid x` |
| 11 | Deadlock reached | A state with no outgoing action |
| 12 | Invariant violated | A Swift `@always` function or a `.cfg` `INVARIANT` returns false |
| 150 | The module could not be read or had semantic errors | Missing `.tla` file, unknown operator |
| 151 | The configuration could not be read | Missing `.cfg` file |
| 255 | Command-line usage error or a Swift source error | Missing module argument, `Param.swift:3:16: function parameters are not supported` |

Errors are written to standard error and model-checking output to standard output. A malformed option value prints the TLC usage line after the error.
