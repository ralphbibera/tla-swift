/// tla-ts src/cli/options.ts

struct OptionSpec {
  var flag: String
  var isRepeatable: Bool = false
}

struct ParsedOption {
  let name: String
  let values: [String]
}

struct ParsedArgs {
  let options: [ParsedOption]
  let positionals: [String]
  let unknown: [String]
  let incomplete: ParsedOption?

  func has(_ name: String) -> Bool {
    options.contains { $0.name == name }
  }

  func get(_ name: String) -> [String]? {
    options.last { $0.name == name }?.values
  }
}

struct CommandDefinition {
  let usage: String
  private let arities: OrderedMap<String, Int>

  init(_ usage: String, _ specs: [OptionSpec]) {
    let arities = OrderedMap<String, Int>()
    for spec in specs {
      let parts = spec.flag.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
      if let name = parts.first {
        arities.set(name, max(0, parts.count - 1))
      }
    }
    self.arities = arities
    let formattedOptions = specs.map { "[\($0.flag)]\($0.isRepeatable ? "..." : "")" }.joined(
      separator: " ")
    self.usage = usage.replacingOccurrences(of: "{options}", with: formattedOptions)
  }

  func parse(_ args: [String]) -> ParsedArgs {
    var options: [ParsedOption] = []
    var positionals: [String] = []
    var unknown: [String] = []
    var index = 0
    while index < args.count {
      let argument = args[index]
      guard let arity = arities.get(argument) else {
        if argument.utf8.starts(with: "-".utf8) {
          unknown.append(argument)
        } else {
          positionals.append(argument)
        }
        index += 1
        continue
      }
      let start = min(index + 1, args.count)
      let end = min(start + arity, args.count)
      options.append(ParsedOption(name: argument, values: Array(args[start..<end])))
      index += arity + 1
    }
    let incomplete = options.first { option in
      option.values.count < (arities.get(option.name) ?? 0)
    }
    return ParsedArgs(
      options: options, positionals: positionals, unknown: unknown, incomplete: incomplete)
  }
}

func defineCommand(_ usage: String, _ specs: [OptionSpec]) -> CommandDefinition {
  CommandDefinition(usage, specs)
}

let tlapmCommand = defineCommand(
  "tla tlapm {options} <Module.tla|glob>...",
  [
    OptionSpec(flag: "-N"),
    OptionSpec(flag: "--summary"),
    OptionSpec(flag: "--strict"),
    OptionSpec(flag: "--toolbox <start> <end>"),
    OptionSpec(flag: "--line <num>"),
    OptionSpec(flag: "--printallobs"),
    OptionSpec(flag: "--threads <num>"),
    OptionSpec(flag: "--version"),
    OptionSpec(flag: "--config"),
    OptionSpec(flag: "-I <directory>", isRepeatable: true),
    OptionSpec(flag: "-k"),
    OptionSpec(flag: "--noproving"),
    OptionSpec(flag: "--nofp"),
    OptionSpec(flag: "--nofpl <start> <end>"),
    OptionSpec(flag: "--safefp"),
    OptionSpec(flag: "--cleanfp"),
    OptionSpec(flag: "--usefp <file>"),
    OptionSpec(flag: "--cache-dir <directory>"),
    OptionSpec(flag: "--debug <flags>", isRepeatable: true),
    OptionSpec(flag: "--method <methods>"),
    OptionSpec(flag: "--solver <command>"),
    OptionSpec(flag: "--smt-logic <logic>"),
    OptionSpec(flag: "--stretch <factor>"),
    OptionSpec(flag: "--noflatten"),
  ])

let sameName = "same"

let sameCommand = defineCommand("tla \(sameName) <file>:<function> <file>:<function>", [])

let translateName = "translate"

let translateCommand = defineCommand("tla \(translateName) <Spec.swift>...", [])

func isSwiftSourcePath(_ path: String) -> Bool {
  hasUtf8Suffix(path, ".swift")
}

func describeContractError(_ error: ContractError) -> String {
  switch error {
  case .missingVariables: return "the Swift source declares no state variables"
  case .missingActions: return "the Swift source declares no action functions"
  case .invalidName(let name): return "invalid TLA+ name '\(name)'"
  case .duplicateName(let name): return "duplicate TLA+ name '\(name)'"
  case .unknownVariable(let name): return "unknown variable '\(name)'"
  case .unknownAction(let name): return "unknown action '\(name)'"
  case .nonconstantInitialValue(let name): return "initial value of '\(name)' is not constant"
  }
}

let usage = [
  "Usage: tla <Spec.tla|Spec.cfg|spec.swift|spec.ts|spec.js|glob>... [-config <Spec.cfg>] [-calls <num>] [-checkDeadlock] [-checkTypes] [-continue] [-deadlock] [-dump [<format>] <file>] [-fp <num>] [-frame] [-github] [-lncheck <final|default|off>] [-maxSetSize <num>] [-metadir <directory>] [-nowarning] [-seed <num>] [-strictThrows] [-terse] [-tool] [-view] [-workers <count|auto>]",
  "       \(tlapmCommand.usage)",
  "       \(sameCommand.usage)",
  "       \(translateCommand.usage)",
  "       tla [<JVM option>]... tlc2.TLC <TLC option>... <Spec>",
  "       (-cp tla2tools.jar or -Dtla-ts.tlc=1.7.4 picks the TLC to reproduce)",
  "       tla [<JVM option>]... tla2sany.xml.XMLExporter [-I <directory>]... [-o] [-t] [-r] [-u] <Module.tla>",
].joined(separator: "\n")
