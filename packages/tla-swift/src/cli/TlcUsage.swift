/// tla-ts src/cli/tlc-usage.ts, lines 1-359
import Foundation

private struct UsageArgument {
  var name: String
  var sampleValue: String?
  var description: String?
  var isOptional: Bool
  var subOptions: String?
}

private let sharedArguments: [UsageArgument] = [
  UsageArgument(
    name: "-checkpoint",
    sampleValue: "minutes",
    description: "interval between check point; defaults to 30",
    isOptional: true
  ),
  UsageArgument(name: "-cleanup", description: "clean up the states directory", isOptional: true),
  UsageArgument(
    name: "-config",
    sampleValue: "file",
    description: "provide the configuration file; defaults to SPEC.cfg",
    isOptional: true
  ),
  UsageArgument(
    name: "-continue",
    description:
      "continue running even when an invariant is violated; default\nbehavior is to halt on first violation",
    isOptional: true
  ),
  UsageArgument(
    name: "-coverage",
    sampleValue: "minutes",
    description:
      "interval between the collection of coverage information;\nif not specified, no coverage will be collected",
    isOptional: true
  ),
  UsageArgument(
    name: "-deadlock",
    description:
      "if specified DO NOT CHECK FOR DEADLOCK. Setting the flag is\nthe same as setting CHECK_DEADLOCK to FALSE in config\nfile. When -deadlock is specified, config entry is\nignored; default behavior is to check for deadlocks",
    isOptional: true
  ),
  UsageArgument(
    name: "-postCondition",
    sampleValue: "mod!oper",
    description:
      "evaluate the given (constant-level) operator oper in the TLA+\nmodule mod at the end of model-checking.",
    isOptional: true
  ),
  UsageArgument(
    name: "-difftrace",
    description:
      "show only the differences between successive states when\nprinting trace information; defaults to printing\nfull state descriptions",
    isOptional: true
  ),
  UsageArgument(
    name: "-dumpTrace",
    sampleValue: "format file",
    description:
      "in case of a property violation, formats the TLA+ error trace\nas the given format and dumps the output to the specified\nfile.  The file is relative to the same directory as the\nmain spec. The formats are \"json\", \"tlc\", \"tla\",\n\"tlcplain\", \"tlcTESpec\", \"tlcaction\", \"dot\", and \"cbor\".\nAll but \"json\" and \"tlc\" require the CommunityModules\n(https://github.com/tlaplus/CommunityModules) on the\nclasspath.  To dump to multiple formats, the -dumpTrace\nparameter may appear multiple times.\nThe git commits 1eb815620 and 386eaa19f show that adding new\nformats is easy.\n",
    isOptional: true
  ),
  UsageArgument(
    name: "-inv",
    sampleValue: "expr",
    description: "evaluate the given (state-level) TLA+ formula expr as an invariant",
    isOptional: true
  ),
  UsageArgument(
    name: "-invlevel",
    sampleValue: "n",
    description:
      "with n \\in Nat, evaluate the invariant TLCGet(\"level\") < n,\nwhere TLCGet(\"level\") represents the distance of the current\nstate to some initial state. In other words, TLC will print the\nfirst trace it encounters with length n. After that, TLC will\nstop, unless the '-continue' parameter is specified.",
    isOptional: true
  ),
  UsageArgument(
    name: "-debug",
    description: "print various debugging information - not for production use\n",
    isOptional: true
  ),
  UsageArgument(
    name: "-dump",
    sampleValue: "format file",
    description:
      "dump all states into the specified file.\nThe format parameter can be omitted, or it can be a comma-separated\nlist beginning with 'dot' that may also contain a subset of\nthe items 'colorize', 'actionlabels', and 'constrained'. If format is\nomitted, TLC writes a list of all reachable states, described by TLA+\nformulas, on file. Otherwise, TLC writes the state graph in dot format,\nthe input format of the GraphViz program for displaying graphs. \nThe parameter 'colorize' indicates that state transitions should be \ncolored according to the action generating the transition,  \nand 'actionlabels' indicates that they should be labeled with \nthe name of the action. The parameter 'constrained' causes TLC to include\nstates in the dot file that are excluded from the model via a state or\naction constraint.",
    isOptional: true
  ),
  UsageArgument(
    name: "-fp",
    sampleValue: "N",
    description: "use the Nth irreducible polynomial from the list stored\nin the class FP64",
    isOptional: true
  ),
  UsageArgument(
    name: "-fpbits",
    sampleValue: "num",
    description: "the number of MSB used by MultiFPSet to create nested\nFPSets; defaults to 1",
    isOptional: true
  ),
  UsageArgument(
    name: "-fpmem",
    sampleValue: "num",
    description:
      "a value in (0.0,1.0) representing the ratio of total\nphysical memory to devote to storing the fingerprints\nof found states; defaults to 0.25",
    isOptional: true
  ),
  UsageArgument(
    name: "-noGenerateSpecTE",
    description:
      "Whether to skip generating a trace exploration (TE) spec in\nthe event of TLC finding a state or behavior that does\nnot satisfy the invariants; TLC's default behavior is to\ngenerate this spec.",
    isOptional: true
  ),
  UsageArgument(
    name: "-teSpecOutDir",
    sampleValue: "some-dir-name",
    description:
      "Directory to which to output the TE spec if TLC generates\nan error trace. Can be a relative (to root spec dir)\nor absolute path. By default the TE spec is output\nto the same directory as the main spec.",
    isOptional: true
  ),
  UsageArgument(
    name: "-gzip",
    description: "control if gzip is applied to value input/output streams;\ndefaults to 'off'",
    isOptional: true
  ),
  UsageArgument(name: "-h", description: "display these help instructions", isOptional: true),
  UsageArgument(
    name: "-loadTrace",
    sampleValue: "format file",
    description:
      "load a trace from the specified file in the given format\nto use as a constraint. The file is relative to the same\ndirectory as the main spec. At the time of writing, TLC\nsupports the \"tlc\" and the \"json\" formats.\nNote: -loadTrace is not supported in simulation mode.\n",
    isOptional: true
  ),
  UsageArgument(
    name: "-maxSetSize",
    sampleValue: "num",
    description:
      "the size of the largest set which TLC will enumerate; defaults\nto 1000000 (10^6)",
    isOptional: true
  ),
  UsageArgument(
    name: "-metadir",
    sampleValue: "path",
    description:
      "specify the directory in which to store metadata; defaults to\nSPEC-directory/states if not specified",
    isOptional: true
  ),
  UsageArgument(
    name: "-nowarning",
    description: "disable all warnings; defaults to reporting warnings",
    isOptional: true
  ),
  UsageArgument(
    name: "-suppressMessages",
    sampleValue: "codes",
    description:
      "suppress specific messages; comma-separated list of\nmessage codes; cannot be combined with -nowarning\nSANY message codes can be found in https://github.com/tlaplus/tlaplus/blob/master/tlatools/org.lamport.tlatools/src/tla2sany/semantic/ErrorCode.java#L38\nTLC message codes can be found in https://github.com/tlaplus/tlaplus/blob/master/tlatools/org.lamport.tlatools/src/tlc2/output/EC.java#L19",
    isOptional: true
  ),
  UsageArgument(
    name: "-messagesAsErrors",
    sampleValue: "codes",
    description:
      "treat specific messages as errors; comma-separated list of\nmessage codes\nSANY message codes can be found in https://github.com/tlaplus/tlaplus/blob/master/tlatools/org.lamport.tlatools/src/tla2sany/semantic/ErrorCode.java#L38\nTLC message codes can be found in https://github.com/tlaplus/tlaplus/blob/master/tlatools/org.lamport.tlatools/src/tlc2/output/EC.java#L19",
    isOptional: true
  ),
  UsageArgument(
    name: "-recover",
    sampleValue: "id",
    description: "recover from the checkpoint with the specified id",
    isOptional: true
  ),
  UsageArgument(
    name: "-terse",
    description: "do not expand values in Print statements; defaults to\nexpanding values",
    isOptional: true
  ),
  UsageArgument(
    name: "-tool",
    description:
      "run in 'tool' mode, surrounding output with message codes;\nif '-generateSpecTE' is specified, this is enabled\nautomatically",
    isOptional: true
  ),
  UsageArgument(
    name: "-userFile",
    sampleValue: "file",
    description:
      "an absolute path to a file in which to log user output (for\nexample, that which is produced by Print)",
    isOptional: true
  ),
  UsageArgument(
    name: "-workers",
    sampleValue: "num",
    description:
      "the number of TLC worker threads; defaults to 1. Use 'auto'\nto automatically select the number of threads based on the\nnumber of available cores.",
    isOptional: true
  ),
  UsageArgument(
    name: "-debugger",
    sampleValue: "nosuspend",
    description:
      "run simulation or model-checking in debug mode such that TLC's\nstate-space exploration can be temporarily halted and variables\nbe inspected. The only debug front-end so far is the TLA+\nVSCode extension, which has to be downloaded and configured\nseparately, though other front-ends could be implemeted via the\ndebug-adapter-protocol.\nSpecifying the optional parameter 'nosuspend' causes\nTLC to start state-space exploration without waiting for a\ndebugger front-end to connect. Without 'nosuspend', TLC\nsuspends state-space exploration before the first ASSUME is\nevaluated (but after constants are processed). With 'nohalt',\nTLC does not halt state-space exploration when an evaluation\nor runtime error is caught. Without 'nohalt', evaluation or\nruntime errors can be inspected in the debugger before TLC\nterminates. The optional parameter 'port=1274' makes the\ndebugger listen on port 1274 instead of on the standard\nport 4712, and 'port=0' lets the debugger choose a port.\nMultiple optional parameters must be comma-separated.\nSpecifying '-debugger' implies '-workers 1'.",
    isOptional: false,
    subOptions: "nosuspend"
  ),
  UsageArgument(name: "SPEC", isOptional: false),
]

private let commandVariants = [
  sharedArguments + [
    UsageArgument(
      name: "-dfid",
      sampleValue: "num",
      description:
        "run the model check in depth-first iterative deepening\nstarting with an initial depth of 'num'",
      isOptional: true
    ),
    UsageArgument(
      name: "-view",
      description: "apply VIEW (if provided) when printing out states",
      isOptional: true
    ),
  ],
  sharedArguments + [
    UsageArgument(
      name: "-depth",
      sampleValue: "num",
      description: "specifies the depth of random simulation; defaults to 100",
      isOptional: true
    ),
    UsageArgument(
      name: "-seed",
      sampleValue: "num",
      description:
        "provide the seed for random simulation; defaults to a\nrandom long pulled from a pseudo-RNG",
      isOptional: true
    ),
    UsageArgument(
      name: "-aril",
      sampleValue: "num",
      description: "adjust the seed for random simulation; defaults to 0",
      isOptional: true
    ),
    UsageArgument(
      name: "-simulate",
      description:
        "run in simulation mode; optional parameters may be specified\ncomma delimited: 'num=X' where X is the maximum number of\ntotal traces to generate and/or 'file=Y' where Y is the\nabsolute-pathed prefix for trace file modules to be written\nby the simulation workers; for example Y='/a/b/c/tr' would\nproduce, e.g, '/a/b/c/tr_1_15'",
      isOptional: false,
      subOptions: "file=X,num=Y"
    ),
  ],
]

private let description =
  "The model checker (TLC) provides the functionalities of model checking\nor simulation of TLA+ specifications. It may be invoked from the command\nline, or via the model checking functionality of the Toolbox.\n\nBy default, TLC starts in the model checking mode using breadth-first\napproach for the state space exploration.\n\nA pretty-printed and in-depth description of TLC can be found at:\n\n\t    https://lamport.azurewebsites.net/tla/current-tools.pdf"

private let tips = [
  "When using the  '-generateSpecTE' you can version the generated specification by doing:\n\t./tla2tools.jar -generateSpecTE MySpec.tla && NAME=\"SpecTE-$(date +%s)\" && sed -e \"s/MODULE SpecTE/MODULE $NAME/g\" SpecTE.tla > $NAME.tla",
  "If, while checking a SpecTE created via '-generateSpecTE', you get an error message concerning\nCONSTANT declaration and you've previous used 'integers' as model values, rename your\nmodel values to start with a non-numeral and rerun the model check to generate a new SpecTE.",
  "If, while checking a SpecTE created via '-generateSpecTE', you get a warning concerning\nduplicate operator definitions, this is likely due to the 'monolith' specification\ncreation. Try re-running TLC adding the 'nomonolith' option to the '-generateSpecTE'\nparameter.",
  "When using more than one worker, the reported depth might differ across runs. For small models, use a single worker. For large models, the diameter will almost always appear deterministic.",
]

func getBold(_ word: String) -> String {
  "\u{001B}[1m\(word)\u{001B}[0m"
}

private func getItalic(_ word: String) -> String {
  "\u{001B}[3m\(word)\u{001B}[0m"
}

private func isDashArgument(_ argument: UsageArgument) -> Bool {
  argument.name.utf16.starts(with: "-".utf16) && !argument.name.utf16.starts(with: "--".utf16)
}

private func compareNames(_ left: UsageArgument, _ right: UsageArgument) -> Int {
  left.name.utf16.lexicographicallyPrecedes(right.name.utf16)
    ? -1 : right.name.utf16.lexicographicallyPrecedes(left.name.utf16) ? 1 : 0
}

private func getSubOptions(_ argument: UsageArgument) -> String {
  argument.subOptions.map { " [\($0)]" } ?? ""
}

private func getVariantSynopsis(_ variant: [UsageArgument]) throws -> String {
  let sorted = try ArraySort.sort(variant, compareNames)
  let singleDash = sorted.filter { argument in
    argument.sampleValue == nil && argument.isOptional && isDashArgument(argument)
  }
  let shortNames =
    singleDash
    .filter { argument in argument.name.utf16.count == 2 }
    .map { argument in String(decoding: argument.name.utf16.dropFirst(), as: UTF16.self) }
    .joined()
  let requiredValueless = try ArraySort.sort(
    sorted.filter { argument in argument.sampleValue == nil && !argument.isOptional }
  ) { left, right in
    isDashArgument(left) == isDashArgument(right)
      ? compareNames(left, right)
      : isDashArgument(left) ? -1 : 1
  }
  return
    ([
      [getBold("TLC")],
      shortNames == "" ? [] : ["[\(getBold("-\(shortNames)"))]"],
      singleDash
        .filter { argument in argument.name.utf16.count != 2 }
        .map { argument in "[\(getBold(argument.name))\(getSubOptions(argument))]" },
      sorted
        .filter { argument in
          argument.sampleValue == nil && argument.isOptional
            && argument.name.utf16.starts(with: "--".utf16)
        }
        .map { argument in "[\(getBold(argument.name))\(getSubOptions(argument))]" },
      sorted
        .filter { argument in argument.sampleValue != nil && argument.isOptional }
        .map { argument in
          "[\(getBold(argument.name)) \(argument.subOptions.map { "[\($0)] " } ?? "")\(getItalic(argument.sampleValue ?? ""))]"
        },
      sorted
        .filter { argument in argument.sampleValue != nil && !argument.isOptional }
        .map { argument in "\(getBold(argument.name)) \(getItalic(argument.sampleValue ?? ""))" },
      requiredValueless.map { argument in "\(argument.name)\(getSubOptions(argument))" },
    ] as [[String]]).joined().joined(separator: " ")
}

private func getBuildVersion() -> String {
  Date()
    .ISO8601Format(.init(includingFractionalSeconds: true))
    .replacingOccurrences(
      of: #"^(\d+)-(\d+)-(\d+)T(\d+):(\d+):(\d+).*$"#,
      with: "Version $1.$2.$3.$4$5$6",
      options: .regularExpression
    )
}

func getTlcUsage() throws -> String {
  let options = try ArraySort.sort(
    OrderedMap<String, UsageArgument>(
      commandVariants.joined().map { argument in (key: argument.name, value: argument) }
    ).entries.map(\.value),
    compareNames
  ).filter { argument in
    argument.sampleValue != nil || argument.isOptional || isDashArgument(argument)
  }
  let indent = { (_ text: String, _ prefix: String) in
    text.replacingOccurrences(of: #"\r\n|\r|\n"#, with: "\n\(prefix)", options: .regularExpression)
  }
  return
    ([
      [
        "",
        "\(getBold("NAME"))\n",
        "\tTLC - provides model checking and simulation of TLA+ specifications - \(getBuildVersion())\n\n",
        "\(getBold("SYNOPSIS"))\n",
      ],
      try commandVariants.map { variant in "\t\(try getVariantSynopsis(variant))" },
      [
        "",
        "\(getBold("DESCRIPTION"))\n",
        "\t\(indent(description.replacingOccurrences(of: #"TLC(\)|\s|$)"#, with: "\(getBold("TLC"))$1", options: .regularExpression), "\t"))",
        "",
        "\(getBold("OPTIONS"))\n",
      ],
      options.map { argument in
        "\t\(getBold(argument.name))\(argument.sampleValue.map { " \(getItalic($0))" } ?? "")\n\t\t\(indent(argument.description ?? "", "\t\t"))"
      },
      [
        "",
        "\(getBold("TIPS"))\n",
      ],
      tips.map { tip in "\t\(indent(tip, "\t"))\n" },
    ] as [[String]]).joined().joined(separator: "\n")
}
