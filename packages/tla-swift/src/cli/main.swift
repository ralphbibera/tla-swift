import Foundation
import TLA
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

private let usage = """
  Usage: tla file.tla|file.swift... [-config file.cfg] [-seed n] [-tool] [-github] [-deadlock] [-continue]
      [-nowarning] [-dfid depth] [-workers n|auto]
    -config     Use this configuration instead of the module's sibling .cfg file
    -seed       Use this seed for the Randomization and RandomElement operators
    -tool       Emit TLC tool messages
    -github     Print a GitHub Actions error annotation for each failure
    -deadlock   Disable deadlock checking
    -continue   Continue after a violation
    -nowarning  Suppress warnings
    -dfid       Check depth first with the given maximum depth
    -lncheck V  Set the liveness checking mode
    -difftrace  Print only changed variables in traces
    -workers    Use this many worker threads, or auto for one per processor

  A .swift file is compiled to TLA+ and checked in memory. Swift source errors are
  reported with file, line and column.
  """
private let usageTemplate = "\n\u{1B}[1mNAME\u{1B}[0m\n\n\tTLC - provides model checking and simulation of TLA+ specifications - Version __BUILD_VERSION__\n\n\n\u{1B}[1mSYNOPSIS\u{1B}[0m\n\n\t\u{1B}[1mTLC\u{1B}[0m [\u{1B}[1m-h\u{1B}[0m] [\u{1B}[1m-cleanup\u{1B}[0m] [\u{1B}[1m-continue\u{1B}[0m] [\u{1B}[1m-deadlock\u{1B}[0m] [\u{1B}[1m-debug\u{1B}[0m] [\u{1B}[1m-difftrace\u{1B}[0m] [\u{1B}[1m-gzip\u{1B}[0m] [\u{1B}[1m-noGenerateSpecTE\u{1B}[0m] [\u{1B}[1m-nowarning\u{1B}[0m] [\u{1B}[1m-terse\u{1B}[0m] [\u{1B}[1m-tool\u{1B}[0m] [\u{1B}[1m-view\u{1B}[0m] [\u{1B}[1m-checkpoint\u{1B}[0m \u{1B}[3mminutes\u{1B}[0m] [\u{1B}[1m-config\u{1B}[0m \u{1B}[3mfile\u{1B}[0m] [\u{1B}[1m-coverage\u{1B}[0m \u{1B}[3mminutes\u{1B}[0m] [\u{1B}[1m-dfid\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] [\u{1B}[1m-dump\u{1B}[0m \u{1B}[3mformat file\u{1B}[0m] [\u{1B}[1m-dumpTrace\u{1B}[0m \u{1B}[3mformat file\u{1B}[0m] [\u{1B}[1m-fp\u{1B}[0m \u{1B}[3mN\u{1B}[0m] [\u{1B}[1m-fpbits\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] [\u{1B}[1m-fpmem\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] [\u{1B}[1m-inv\u{1B}[0m \u{1B}[3mexpr\u{1B}[0m] [\u{1B}[1m-invlevel\u{1B}[0m \u{1B}[3mn\u{1B}[0m] [\u{1B}[1m-loadTrace\u{1B}[0m \u{1B}[3mformat file\u{1B}[0m] [\u{1B}[1m-maxSetSize\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] [\u{1B}[1m-messagesAsErrors\u{1B}[0m \u{1B}[3mcodes\u{1B}[0m] [\u{1B}[1m-metadir\u{1B}[0m \u{1B}[3mpath\u{1B}[0m] [\u{1B}[1m-postCondition\u{1B}[0m \u{1B}[3mmod!oper\u{1B}[0m] [\u{1B}[1m-recover\u{1B}[0m \u{1B}[3mid\u{1B}[0m] [\u{1B}[1m-suppressMessages\u{1B}[0m \u{1B}[3mcodes\u{1B}[0m] [\u{1B}[1m-teSpecOutDir\u{1B}[0m \u{1B}[3msome-dir-name\u{1B}[0m] [\u{1B}[1m-userFile\u{1B}[0m \u{1B}[3mfile\u{1B}[0m] [\u{1B}[1m-workers\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] \u{1B}[1m-debugger\u{1B}[0m \u{1B}[3mnosuspend\u{1B}[0m SPEC\n\t\u{1B}[1mTLC\u{1B}[0m [\u{1B}[1m-h\u{1B}[0m] [\u{1B}[1m-cleanup\u{1B}[0m] [\u{1B}[1m-continue\u{1B}[0m] [\u{1B}[1m-deadlock\u{1B}[0m] [\u{1B}[1m-debug\u{1B}[0m] [\u{1B}[1m-difftrace\u{1B}[0m] [\u{1B}[1m-gzip\u{1B}[0m] [\u{1B}[1m-noGenerateSpecTE\u{1B}[0m] [\u{1B}[1m-nowarning\u{1B}[0m] [\u{1B}[1m-terse\u{1B}[0m] [\u{1B}[1m-tool\u{1B}[0m] [\u{1B}[1m-aril\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] [\u{1B}[1m-checkpoint\u{1B}[0m \u{1B}[3mminutes\u{1B}[0m] [\u{1B}[1m-config\u{1B}[0m \u{1B}[3mfile\u{1B}[0m] [\u{1B}[1m-coverage\u{1B}[0m \u{1B}[3mminutes\u{1B}[0m] [\u{1B}[1m-depth\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] [\u{1B}[1m-dump\u{1B}[0m \u{1B}[3mformat file\u{1B}[0m] [\u{1B}[1m-dumpTrace\u{1B}[0m \u{1B}[3mformat file\u{1B}[0m] [\u{1B}[1m-fp\u{1B}[0m \u{1B}[3mN\u{1B}[0m] [\u{1B}[1m-fpbits\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] [\u{1B}[1m-fpmem\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] [\u{1B}[1m-inv\u{1B}[0m \u{1B}[3mexpr\u{1B}[0m] [\u{1B}[1m-invlevel\u{1B}[0m \u{1B}[3mn\u{1B}[0m] [\u{1B}[1m-loadTrace\u{1B}[0m \u{1B}[3mformat file\u{1B}[0m] [\u{1B}[1m-maxSetSize\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] [\u{1B}[1m-messagesAsErrors\u{1B}[0m \u{1B}[3mcodes\u{1B}[0m] [\u{1B}[1m-metadir\u{1B}[0m \u{1B}[3mpath\u{1B}[0m] [\u{1B}[1m-postCondition\u{1B}[0m \u{1B}[3mmod!oper\u{1B}[0m] [\u{1B}[1m-recover\u{1B}[0m \u{1B}[3mid\u{1B}[0m] [\u{1B}[1m-seed\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] [\u{1B}[1m-suppressMessages\u{1B}[0m \u{1B}[3mcodes\u{1B}[0m] [\u{1B}[1m-teSpecOutDir\u{1B}[0m \u{1B}[3msome-dir-name\u{1B}[0m] [\u{1B}[1m-userFile\u{1B}[0m \u{1B}[3mfile\u{1B}[0m] [\u{1B}[1m-workers\u{1B}[0m \u{1B}[3mnum\u{1B}[0m] \u{1B}[1m-debugger\u{1B}[0m \u{1B}[3mnosuspend\u{1B}[0m -simulate [file=X,num=Y] SPEC\n\n\u{1B}[1mDESCRIPTION\u{1B}[0m\n\n\tThe model checker (\u{1B}[1mTLC\u{1B}[0m) provides the functionalities of model checking\n\tor simulation of TLA+ specifications. It may be invoked from the command\n\tline, or via the model checking functionality of the Toolbox.\n\t\n\tBy default, \u{1B}[1mTLC\u{1B}[0m starts in the model checking mode using breadth-first\n\tapproach for the state space exploration.\n\t\n\tA pretty-printed and in-depth description of \u{1B}[1mTLC\u{1B}[0m can be found at:\n\t\n\t\t    https://lamport.azurewebsites.net/tla/current-tools.pdf\n\n\u{1B}[1mOPTIONS\u{1B}[0m\n\n\t\u{1B}[1m-aril\u{1B}[0m \u{1B}[3mnum\u{1B}[0m\n\t\tadjust the seed for random simulation; defaults to 0\n\t\u{1B}[1m-checkpoint\u{1B}[0m \u{1B}[3mminutes\u{1B}[0m\n\t\tinterval between check point; defaults to 30\n\t\u{1B}[1m-cleanup\u{1B}[0m\n\t\tclean up the states directory\n\t\u{1B}[1m-config\u{1B}[0m \u{1B}[3mfile\u{1B}[0m\n\t\tprovide the configuration file; defaults to SPEC.cfg\n\t\u{1B}[1m-continue\u{1B}[0m\n\t\tcontinue running even when an invariant is violated; default\n\t\tbehavior is to halt on first violation\n\t\u{1B}[1m-coverage\u{1B}[0m \u{1B}[3mminutes\u{1B}[0m\n\t\tinterval between the collection of coverage information;\n\t\tif not specified, no coverage will be collected\n\t\u{1B}[1m-deadlock\u{1B}[0m\n\t\tif specified DO NOT CHECK FOR DEADLOCK. Setting the flag is\n\t\tthe same as setting CHECK_DEADLOCK to FALSE in config\n\t\tfile. When -deadlock is specified, config entry is\n\t\tignored; default behavior is to check for deadlocks\n\t\u{1B}[1m-debug\u{1B}[0m\n\t\tprint various debugging information - not for production use\n\t\t\n\t\u{1B}[1m-debugger\u{1B}[0m \u{1B}[3mnosuspend\u{1B}[0m\n\t\trun simulation or model-checking in debug mode such that TLC's\n\t\tstate-space exploration can be temporarily halted and variables\n\t\tbe inspected. The only debug front-end so far is the TLA+\n\t\tVSCode extension, which has to be downloaded and configured\n\t\tseparately, though other front-ends could be implemeted via the\n\t\tdebug-adapter-protocol.\n\t\tSpecifying the optional parameter 'nosuspend' causes\n\t\tTLC to start state-space exploration without waiting for a\n\t\tdebugger front-end to connect. Without 'nosuspend', TLC\n\t\tsuspends state-space exploration before the first ASSUME is\n\t\tevaluated (but after constants are processed). With 'nohalt',\n\t\tTLC does not halt state-space exploration when an evaluation\n\t\tor runtime error is caught. Without 'nohalt', evaluation or\n\t\truntime errors can be inspected in the debugger before TLC\n\t\tterminates. The optional parameter 'port=1274' makes the\n\t\tdebugger listen on port 1274 instead of on the standard\n\t\tport 4712, and 'port=0' lets the debugger choose a port.\n\t\tMultiple optional parameters must be comma-separated.\n\t\tSpecifying '-debugger' implies '-workers 1'.\n\t\u{1B}[1m-depth\u{1B}[0m \u{1B}[3mnum\u{1B}[0m\n\t\tspecifies the depth of random simulation; defaults to 100\n\t\u{1B}[1m-dfid\u{1B}[0m \u{1B}[3mnum\u{1B}[0m\n\t\trun the model check in depth-first iterative deepening\n\t\tstarting with an initial depth of 'num'\n\t\u{1B}[1m-difftrace\u{1B}[0m\n\t\tshow only the differences between successive states when\n\t\tprinting trace information; defaults to printing\n\t\tfull state descriptions\n\t\u{1B}[1m-dump\u{1B}[0m \u{1B}[3mformat file\u{1B}[0m\n\t\tdump all states into the specified file.\n\t\tThe format parameter can be omitted, or it can be a comma-separated\n\t\tlist beginning with 'dot' that may also contain a subset of\n\t\tthe items 'colorize', 'actionlabels', and 'constrained'. If format is\n\t\tomitted, TLC writes a list of all reachable states, described by TLA+\n\t\tformulas, on file. Otherwise, TLC writes the state graph in dot format,\n\t\tthe input format of the GraphViz program for displaying graphs. \n\t\tThe parameter 'colorize' indicates that state transitions should be \n\t\tcolored according to the action generating the transition,  \n\t\tand 'actionlabels' indicates that they should be labeled with \n\t\tthe name of the action. The parameter 'constrained' causes TLC to include\n\t\tstates in the dot file that are excluded from the model via a state or\n\t\taction constraint.\n\t\u{1B}[1m-dumpTrace\u{1B}[0m \u{1B}[3mformat file\u{1B}[0m\n\t\tin case of a property violation, formats the TLA+ error trace\n\t\tas the given format and dumps the output to the specified\n\t\tfile.  The file is relative to the same directory as the\n\t\tmain spec. The formats are \"json\", \"tlc\", \"tla\",\n\t\t\"tlcplain\", \"tlcTESpec\", \"tlcaction\", \"dot\", and \"cbor\".\n\t\tAll but \"json\" and \"tlc\" require the CommunityModules\n\t\t(https://github.com/tlaplus/CommunityModules) on the\n\t\tclasspath.  To dump to multiple formats, the -dumpTrace\n\t\tparameter may appear multiple times.\n\t\tThe git commits 1eb815620 and 386eaa19f show that adding new\n\t\tformats is easy.\n\t\t\n\t\u{1B}[1m-fp\u{1B}[0m \u{1B}[3mN\u{1B}[0m\n\t\tuse the Nth irreducible polynomial from the list stored\n\t\tin the class FP64\n\t\u{1B}[1m-fpbits\u{1B}[0m \u{1B}[3mnum\u{1B}[0m\n\t\tthe number of MSB used by MultiFPSet to create nested\n\t\tFPSets; defaults to 1\n\t\u{1B}[1m-fpmem\u{1B}[0m \u{1B}[3mnum\u{1B}[0m\n\t\ta value in (0.0,1.0) representing the ratio of total\n\t\tphysical memory to devote to storing the fingerprints\n\t\tof found states; defaults to 0.25\n\t\u{1B}[1m-gzip\u{1B}[0m\n\t\tcontrol if gzip is applied to value input/output streams;\n\t\tdefaults to 'off'\n\t\u{1B}[1m-h\u{1B}[0m\n\t\tdisplay these help instructions\n\t\u{1B}[1m-inv\u{1B}[0m \u{1B}[3mexpr\u{1B}[0m\n\t\tevaluate the given (state-level) TLA+ formula expr as an invariant\n\t\u{1B}[1m-invlevel\u{1B}[0m \u{1B}[3mn\u{1B}[0m\n\t\twith n \\in Nat, evaluate the invariant TLCGet(\"level\") < n,\n\t\twhere TLCGet(\"level\") represents the distance of the current\n\t\tstate to some initial state. In other words, TLC will print the\n\t\tfirst trace it encounters with length n. After that, TLC will\n\t\tstop, unless the '-continue' parameter is specified.\n\t\u{1B}[1m-loadTrace\u{1B}[0m \u{1B}[3mformat file\u{1B}[0m\n\t\tload a trace from the specified file in the given format\n\t\tto use as a constraint. The file is relative to the same\n\t\tdirectory as the main spec. At the time of writing, TLC\n\t\tsupports the \"tlc\" and the \"json\" formats.\n\t\tNote: -loadTrace is not supported in simulation mode.\n\t\t\n\t\u{1B}[1m-maxSetSize\u{1B}[0m \u{1B}[3mnum\u{1B}[0m\n\t\tthe size of the largest set which TLC will enumerate; defaults\n\t\tto 1000000 (10^6)\n\t\u{1B}[1m-messagesAsErrors\u{1B}[0m \u{1B}[3mcodes\u{1B}[0m\n\t\ttreat specific messages as errors; comma-separated list of\n\t\tmessage codes\n\t\tSANY message codes can be found in https://github.com/tlaplus/tlaplus/blob/master/tlatools/org.lamport.tlatools/src/tla2sany/semantic/ErrorCode.java#L38\n\t\tTLC message codes can be found in https://github.com/tlaplus/tlaplus/blob/master/tlatools/org.lamport.tlatools/src/tlc2/output/EC.java#L19\n\t\u{1B}[1m-metadir\u{1B}[0m \u{1B}[3mpath\u{1B}[0m\n\t\tspecify the directory in which to store metadata; defaults to\n\t\tSPEC-directory/states if not specified\n\t\u{1B}[1m-noGenerateSpecTE\u{1B}[0m\n\t\tWhether to skip generating a trace exploration (TE) spec in\n\t\tthe event of TLC finding a state or behavior that does\n\t\tnot satisfy the invariants; TLC's default behavior is to\n\t\tgenerate this spec.\n\t\u{1B}[1m-nowarning\u{1B}[0m\n\t\tdisable all warnings; defaults to reporting warnings\n\t\u{1B}[1m-postCondition\u{1B}[0m \u{1B}[3mmod!oper\u{1B}[0m\n\t\tevaluate the given (constant-level) operator oper in the TLA+\n\t\tmodule mod at the end of model-checking.\n\t\u{1B}[1m-recover\u{1B}[0m \u{1B}[3mid\u{1B}[0m\n\t\trecover from the checkpoint with the specified id\n\t\u{1B}[1m-seed\u{1B}[0m \u{1B}[3mnum\u{1B}[0m\n\t\tprovide the seed for random simulation; defaults to a\n\t\trandom long pulled from a pseudo-RNG\n\t\u{1B}[1m-simulate\u{1B}[0m\n\t\trun in simulation mode; optional parameters may be specified\n\t\tcomma delimited: 'num=X' where X is the maximum number of\n\t\ttotal traces to generate and/or 'file=Y' where Y is the\n\t\tabsolute-pathed prefix for trace file modules to be written\n\t\tby the simulation workers; for example Y='/a/b/c/tr' would\n\t\tproduce, e.g, '/a/b/c/tr_1_15'\n\t\u{1B}[1m-suppressMessages\u{1B}[0m \u{1B}[3mcodes\u{1B}[0m\n\t\tsuppress specific messages; comma-separated list of\n\t\tmessage codes; cannot be combined with -nowarning\n\t\tSANY message codes can be found in https://github.com/tlaplus/tlaplus/blob/master/tlatools/org.lamport.tlatools/src/tla2sany/semantic/ErrorCode.java#L38\n\t\tTLC message codes can be found in https://github.com/tlaplus/tlaplus/blob/master/tlatools/org.lamport.tlatools/src/tlc2/output/EC.java#L19\n\t\u{1B}[1m-teSpecOutDir\u{1B}[0m \u{1B}[3msome-dir-name\u{1B}[0m\n\t\tDirectory to which to output the TE spec if TLC generates\n\t\tan error trace. Can be a relative (to root spec dir)\n\t\tor absolute path. By default the TE spec is output\n\t\tto the same directory as the main spec.\n\t\u{1B}[1m-terse\u{1B}[0m\n\t\tdo not expand values in Print statements; defaults to\n\t\texpanding values\n\t\u{1B}[1m-tool\u{1B}[0m\n\t\trun in 'tool' mode, surrounding output with message codes;\n\t\tif '-generateSpecTE' is specified, this is enabled\n\t\tautomatically\n\t\u{1B}[1m-userFile\u{1B}[0m \u{1B}[3mfile\u{1B}[0m\n\t\tan absolute path to a file in which to log user output (for\n\t\texample, that which is produced by Print)\n\t\u{1B}[1m-view\u{1B}[0m\n\t\tapply VIEW (if provided) when printing out states\n\t\u{1B}[1m-workers\u{1B}[0m \u{1B}[3mnum\u{1B}[0m\n\t\tthe number of TLC worker threads; defaults to 1. Use 'auto'\n\t\tto automatically select the number of threads based on the\n\t\tnumber of available cores.\n\n\u{1B}[1mTIPS\u{1B}[0m\n\n\tWhen using the  '-generateSpecTE' you can version the generated specification by doing:\n\t\t./tla2tools.jar -generateSpecTE MySpec.tla && NAME=\"SpecTE-$(date +%s)\" && sed -e \"s/MODULE SpecTE/MODULE $NAME/g\" SpecTE.tla > $NAME.tla\n\n\tIf, while checking a SpecTE created via '-generateSpecTE', you get an error message concerning\n\tCONSTANT declaration and you've previous used 'integers' as model values, rename your\n\tmodel values to start with a non-numeral and rerun the model check to generate a new SpecTE.\n\n\tIf, while checking a SpecTE created via '-generateSpecTE', you get a warning concerning\n\tduplicate operator definitions, this is likely due to the 'monolith' specification\n\tcreation. Try re-running TLC adding the 'nomonolith' option to the '-generateSpecTE'\n\tparameter.\n\n\tWhen using more than one worker, the reported depth might differ across runs. For small models, use a single worker. For large models, the diameter will almost always appear deterministic.\n"

private func tlcUsage() -> String {
  let now = Date()
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.timeZone = TimeZone(identifier: "UTC")
  formatter.dateFormat = "yyyy.MM.dd.HHmmss"
  return usageTemplate.replacingOccurrences(of: "__BUILD_VERSION__", with: formatter.string(from: now))
}


private func readText(_ url: URL) -> String? {
  guard let data = try? Data(contentsOf: url) else { return nil }
  return String(decoding: data, as: UTF8.self)
}

private let maximumInteger: Int32 = 2_147_483_647
private let maximumLong = Int64.max
private let fingerprintPolynomialCount = 131

private let tlcMessageCodeRanges: [ClosedRange<Int32>] = [
  -123456...(-123456), -1...0, 1000...1003, 1005...1005, 1101...1102, 2000...2001,
  2100...2149, 2154...2274, 2279...2287, 2300...2301, 2400...2405, 2501...2502,
  2772...2780, 3000...3002, 3100...3114, 4000...4002, 5001...5007, 7000...7010,
  20000...20000,
]

private let sanyErrorCodeRanges: [ClosedRange<Int32>] = [
  4003...4005, 4200...4206, 4220...4224, 4240...4247, 4260...4262, 4270...4275,
  4290...4294, 4310...4315, 4330...4337, 4350...4357,
]

private let sanyWarningCodes: [Int32: String] = [
  4800: "EXTENDED_MODULES_SYMBOL_UNIFICATION_AMBIGUITY",
  4801: "INSTANCED_MODULES_SYMBOL_UNIFICATION_AMBIGUITY",
  4802: "RECORD_CONSTRUCTOR_FIELD_NAME_CLASH",
  4803: "PLUSCAL_ALGORITHM_AND_TRANSLATION_CHANGED_SINCE_LAST_TRANSLATION",
  4804: "PLUSCAL_ALGORITHM_CHANGED_SINCE_LAST_TRANSLATION",
  4805: "PLUSCAL_TRANSLATION_CHANGED_SINCE_LAST_TRANSLATION",
]

private let loadedTraceFormats: Set<String> = ["tlc", "json"]
private let dumpedTraceFormats: Set<String> = [
  "json", "tlc", "tla", "tlcplain", "tlcTESpec", "tlcaction", "dot", "cbor",
]

private let dumpedTraceCommunityModules: [String: (format: String, module: String)] = [
  "dot": ("dot", "GraphViz"),
  "tla": ("tla", "IOUtils"),
  "tlcplain": ("tlcplain", "IOUtils"),
  "tlctespec": ("tlcTESpec", "IOUtils"),
  "tlcaction": ("tlcaction", "IOUtils"),
  "cbor": ("cbor", "CBOR"),
]

private func javaTrim(_ text: String) -> String {
  var scalars = Array(text.unicodeScalars)
  while let first = scalars.first, first.value <= 0x20 { scalars.removeFirst() }
  while let last = scalars.last, last.value <= 0x20 { scalars.removeLast() }
  return String(String.UnicodeScalarView(scalars))
}

private func parseJavaInt(_ text: String) -> Int32? {
  let scalars = Array(text.unicodeScalars)
  var index = 0
  let negative: Bool
  if index < scalars.count && (scalars[index] == "-" || scalars[index] == "+") {
    negative = scalars[index] == "-"
    index += 1
  } else {
    negative = false
  }
  guard index < scalars.count else { return nil }
  var value: Int64 = 0
  let limit: Int64 = negative ? 2_147_483_648 : 2_147_483_647
  while index < scalars.count {
    let scalar = scalars[index]
    guard scalar.value >= 48, scalar.value <= 57 else { return nil }
    value = value * 10 + Int64(scalar.value - 48)
    if value > limit { return nil }
    index += 1
  }
  return Int32(negative ? -value : value)
}

private func parseJavaLong(_ text: String) -> Int64? {
  let scalars = Array(text.unicodeScalars)
  var index = 0
  let negative: Bool
  if index < scalars.count && (scalars[index] == "-" || scalars[index] == "+") {
    negative = scalars[index] == "-"
    index += 1
  } else {
    negative = false
  }
  guard index < scalars.count else { return nil }
  var magnitude: UInt64 = 0
  let limit: UInt64 = negative ? 9_223_372_036_854_775_808 : 9_223_372_036_854_775_807
  while index < scalars.count {
    let scalar = scalars[index]
    guard scalar.value >= 48, scalar.value <= 57 else { return nil }
    let digit = UInt64(scalar.value - 48)
    if magnitude > (limit - digit) / 10 { return nil }
    magnitude = magnitude * 10 + digit
    index += 1
  }
  if negative {
    return magnitude == 9_223_372_036_854_775_808 ? Int64.min : -Int64(magnitude)
  }
  return Int64(magnitude)
}

private func parseJavaDouble(_ text: String) -> Double? {
  let trimmed = javaTrim(text)
  if trimmed == "NaN" || trimmed == "+NaN" || trimmed == "-NaN" { return .nan }
  if trimmed == "Infinity" || trimmed == "+Infinity" { return .infinity }
  if trimmed == "-Infinity" { return -.infinity }
  let allowed = CharacterSet(charactersIn: "0123456789+-.eEfFdDxXpPabcdefABCDEF")
  guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }),
    trimmed.range(of: #"^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?[fFdD]?$"#,
      options: .regularExpression) != nil
  else { return nil }
  let stripped = String(trimmed.dropLast(trimmed.last == "f" || trimmed.last == "F"
    || trimmed.last == "d" || trimmed.last == "D" ? 1 : 0))
  return Double(stripped)
}

private func splitLikeJava(_ text: String, _ separator: Character) -> [String] {
  if text.isEmpty { return [text] }
  var parts = text.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
  while parts.last == "" { parts.removeLast() }
  return parts
}

private struct ParsedCommandLine {
  var options = CheckOptions()
  var isTool = false
  var isGithub = false
  var showsWarnings = true
  var suppressedCodes: [Int] = []
  var errorCodes: [Int] = []
  var configPath: String?
  var specs: [String] = []
  var dumpPath: String?
  var dumpIsDot = false
  var invariants: [String] = []
  var postConditions: [String] = []
  var userFile: String?
  var metadir: String?
  var traceSpecOutput: String?
  var traceSpecForced = false
  var traceSpecDisabled = false
  var traceBinaryDisabled = false
  var recoverDirectory: String?
  var isCheckpointRequested = false
  var workers: Int?
  var dfidDepth: Int32?
  var coverage: Int32?
  var depth: Int32 = 100
  var aril: Int64 = 0
  var maxSetSize: Int32?
  var libraryPaths: [String] = []
  var classPathEntries: [String] = []
  var systemProperties: [String: String] = [:]
  var tlcVersion = "master"
  var fingerprintIndex: Int?
  var mode = "model-check"
  var seedWasSet = false
  var isContinued: Bool { options.continuesAfterViolation }
}

private enum CLIParseError: Error {
  case usage
  case commandLine(isTool: Bool, message: String)
  case uncaught(String)
}

private func parseCommandLine(_ args: [String]) throws -> ParsedCommandLine {
  var state = ParsedCommandLine()
  state.isTool = args.contains("-tool")
  var suppressedTLC: [Int32] = []
  var suppressedSANY: [Int32] = []
  var errorTLC: [Int32] = []
  var errorSANY: [Int32] = []
  var index = 0
  let reject: (String) -> CLIParseError = { .commandLine(isTool: state.isTool, message: $0) }
  let take = { () -> String? in
    guard index < args.count else { return nil }
    defer { index += 1 }
    return args[index]
  }
  let missing = { () -> CLIParseError in
    .uncaught(
      "java.lang.ArrayIndexOutOfBoundsException: Index \(args.count) out of bounds for length \(args.count)")
  }
  let applyInteger: (String, String, @escaping (Int32) -> CLIParseError?) -> CLIParseError? = {
    text, malformed, apply in
    guard let value = parseJavaInt(text) else {
      return reject("\(malformed) But encountered \(text)")
    }
    return apply(value)
  }
  let intervalFlag: (String, String, String, @escaping (Int32) -> Void) -> (String) -> CLIParseError? = {
    name, missing, malformed, assign in
    return { text in
      applyInteger(text, malformed) { value in
        let milliseconds = Int64(value) * 60_000
        if milliseconds < 0 {
          return reject("Error: expect a nonnegative integer for -\(name) option.")
        }
        assign(value)
        return nil
      }
    }
  }
  let parseMessageCodes: (String, Bool) -> CLIParseError? = { text, isSuppressed in
    for item in splitLikeJava(text, ",") {
      let trimmed = javaTrim(item)
      guard let code = parseJavaInt(trimmed) else {
        return reject("Error: For input string: \"\(trimmed)\"")
      }
      if tlcMessageCodeRanges.contains(where: { $0.contains(code) }) {
        if isSuppressed { suppressedTLC.append(code) } else { errorTLC.append(code) }
        continue
      }
      if sanyWarningCodes[code] == nil && !sanyErrorCodeRanges.contains(where: { $0.contains(code) }) {
        return reject("Error: unknown message code: \(code)")
      }
      if isSuppressed && sanyWarningCodes[code] == nil {
        return reject("Error: code \(code) is an error and cannot be suppressed.")
      }
      if isSuppressed { suppressedSANY.append(code) } else { errorSANY.append(code) }
    }
    return nil
  }

  while index < args.count {
    let flag = args[index]
    index += 1
    if flag.hasPrefix("-D"), flag.contains("=") {
      let property = String(flag.dropFirst(2))
      if let equals = property.firstIndex(of: "=") {
        let name = String(property[..<equals])
        let value = String(property[property.index(after: equals)...])
        state.systemProperties[name] = value
        if name == "TLA-Library" {
          state.libraryPaths.append(
            contentsOf: value.split(separator: ":", omittingEmptySubsequences: false).map(String.init))
        }
        if name == "tla-ts.tlc" { state.tlcVersion = value == "1.7.4" ? "1.7.4" : "master" }
        continue
      }
    }
    if flag == "-cp" || flag == "-classpath" || flag == "--class-path" {
      guard let path = take() else { throw reject("Error: missing class path value.") }
      state.classPathEntries.append(
        contentsOf: path.split(separator: ":", omittingEmptySubsequences: false).map(String.init))
      continue
    }
    if flag == "-jar" {
      guard let path = take() else { throw reject("Error: missing jar file.") }
      state.classPathEntries.append(path)
      continue
    }
    if flag.hasPrefix("-X") { continue }
    if flag == "tlc2.TLC" || flag == "tla2sany.xml.XMLExporter" { continue }
    switch flag {
    case "-modelcheck", "-cleanup", "-gzip", "-debug", "-strictThrows", "-shared":
      break
    case "-checkTypes":
      state.options.checkTypes = true
    case "-github":
      state.isGithub = true
    case "-checkDeadlock":
      state.options.checksSwiftDeadlock = true
    case "-difftrace":
      state.options.diffTrace = true
    case let library where library.hasPrefix("-DTLA-Library="):
      let paths = library.dropFirst("-DTLA-Library=".count)
      state.libraryPaths.append(
        contentsOf: paths.split(separator: ":", omittingEmptySubsequences: false).map(String.init))
    case "-lib":
      guard let path = take() else { throw reject("Error: expect a path for -lib option.") }
      state.libraryPaths.append(path)
    case "-frame":
      state.options.printsFrame = true
    case "-terse":
      state.options.terse = true
    case "-view":
      state.options.useView = true
    case "-deadlock":
      state.options.checksDeadlock = false
    case "-continue":
      state.options.continuesAfterViolation = true
    case "-nowarning":
      state.showsWarnings = false
    case "-tool":
      state.isTool = true
    case "-help", "-h":
      throw CLIParseError.usage
    case "-config":
      guard let path = take() else { throw reject("Error: expect a file name for -config option.") }
      let name = path.hasSuffix(".cfg") ? String(path.dropLast(4)) : path
      state.configPath = name.hasSuffix(".tla") ? name : name + ".cfg"
    case "-seed":
      guard let text = take() else { throw reject("Error: seed required.") }
      guard let seed = parseJavaLong(text) else {
        throw reject("Error: An integer for seed required. But encountered \(text)")
      }
      state.options.seed = seed
      state.seedWasSet = true
    case "-aril":
      guard let text = take() else { throw reject("Error: aril required.") }
      guard let value = parseJavaLong(text) else {
        throw reject("Error: An integer for aril required. But encountered \(text)")
      }
      state.aril = value
    case "-depth":
      guard let text = take() else { throw reject("Error: trace length required.") }
      if let error = applyInteger(text, "Error: An integer for trace length required.", { value in
        state.depth = value
        return nil
      }) { throw error }
    case "-maxSetSize":
      guard let text = take() else { throw reject("Error: maxSetSize required.") }
      if let error = applyInteger(text, "Error: An integer for maxSetSize required.") { value in
        if value < 1 {
          return reject("Error: Value in interval [0, \(maximumInteger)] for maxSetSize required. But encountered \(text)")
        }
        state.maxSetSize = value
        state.options.maxSetSize = value
        return nil
      } { throw error }
    case "-calls":
      guard let text = take() else { throw reject("Error: expect a positive integer for -calls option.") }
      if let error = applyInteger(text, "Error: expect a positive integer for -calls option.") { value in
        if value < 1 {
          return reject("Error: expect a positive integer for -calls option. But encountered \(text)")
        }
        state.options.swiftCalls = Int(value)
        return nil
      } { throw error }
    case "-recover":
      guard let text = take() else { throw reject("Error: need to specify the metadata directory for recovery.") }
      state.recoverDirectory = text
    case "-metadir":
      guard let text = take() else { throw reject("Error: need to specify the metadata directory.") }
      state.metadir = text
    case "-teSpecOutDir":
      guard let text = take() else { throw reject("Error: expected a path for -teSpecOutDir option.") }
      state.traceSpecOutput = text
    case "-lncheck":
      guard let text = take() else { throw reject("Error: expect a strategy such as final for -lncheck option.") }
      state.options.lnCheck = text
    case "-userFile":
      guard let text = take() else { throw reject("Error: need to specify the full qualified file.") }
      guard FileManager.default.createFile(atPath: text, contents: nil) else {
        throw reject("Error: Failed to create user output log file.")
      }
      state.userFile = text
    case "-workers":
      guard let text = take() else { throw reject("Error: expect an integer or 'auto' for -workers option.") }
      let count: Int32?
      if javaTrim(text).lowercased() == "auto" {
        count = Int32(ProcessInfo.processInfo.activeProcessorCount)
      } else {
        count = parseJavaInt(text)
      }
      guard let count else {
        throw reject("Error: worker number or 'auto' required. But encountered \(text)")
      }
      if count < 1 { throw reject("Error: at least one worker required.") }
      state.workers = Int(count)
    case "-dfid":
      guard let text = take() else { throw reject("Error: expect a nonnegative integer for -dfid option.") }
      if let error = applyInteger(text, "Error: expect a nonnegative integer for -dfid option.") { value in
        if value < 0 { return reject("Error: expect a nonnegative integer for -dfid option.") }
        state.dfidDepth = value
        state.options.depthFirstDepth = Int(value)
        return nil
      } { throw error }
    case "-coverage":
      guard let text = take() else { throw reject("Error: coverage report interval required.") }
      if let error = intervalFlag("coverage", "", "Error: An integer for coverage report interval required.", {
        state.coverage = $0
        state.options.coverage = Int($0)
      })(text) { throw error }
    case "-checkpoint":
      guard let text = take() else { throw reject("Error: checkpoint interval required.") }
      if let error = intervalFlag("checkpoint", "", "Error: An integer for checkpoint interval is required.", {
        state.isCheckpointRequested = Int32(truncatingIfNeeded: Int64($0) * 60_000) > 0
      })(text) { throw error }
    case "-fp":
      guard let text = take() else { throw reject("Error: expect an integer for -fp option.") }
      if let error = applyInteger(text, "Error: A number for -fp is required.") { value in
        if value < 0 || value >= Int32(fingerprintPolynomialCount) {
          return reject("Error: The number for -fp must be between 0 and \(fingerprintPolynomialCount - 1) (inclusive).")
        }
        state.fingerprintIndex = Int(value)
        state.options.fingerprintPolynomial = Int(value)
        return nil
      } { throw error }
    case "-fpmem":
      guard let text = take() else { throw reject("Error: fpset memory size required.") }
      guard let size = parseJavaDouble(text), !size.isNaN, size >= 0 else {
        throw reject("Error: An positive integer or a fraction for fpset memory size/percentage required. But encountered \(text)")
      }
      if size > 1 {
        print("Using -fpmem with an abolute memory value has been deprecated. Please allocate memory for the TLC process via the JVM mechanisms and use -fpmem to set the fraction to be used for fingerprint storage.\n")
      }
    case "-fpbits":
      guard let text = take() else { throw reject("Error: fpbits required.") }
      if let error = applyInteger(text, "Error: An integer for fpbits required.") { value in
        if value < 0 || value > 30 {
          return reject("Error: Value in interval [0, 30] for fpbits required. But encountered \(text)")
        }
        return nil
      } { throw error }
    case "-suppressMessages", "-messagesAsErrors":
      guard let text = take() else {
        throw reject("Error: \(flag) requires a comma-separated list of message codes.")
      }
      if let error = parseMessageCodes(text, flag == "-suppressMessages") { throw error }
    case "-inv":
      guard let expression = take() else { throw missing() }
      state.invariants.append(expression)
    case "-invlevel":
      guard let text = take() else { throw missing() }
      guard parseJavaInt(text) != nil else {
        throw reject("Error: An integer for -invlevel required. But encountered \(text)")
      }
      state.invariants.append(
        "LET _T == INSTANCE TLC _N == INSTANCE Naturals IN _N!<(_T!TLCGet(\"level\"), \(text))")
    case "-debugger":
      if let next = args.indices.contains(index) ? args[index] : nil,
        ["port=", "nosuspend", "nohalt", "suspend", "halt"].contains(where: { next.contains($0) })
      {
        index += 1
      }
    case "-generateSpecTE":
      state.traceSpecForced = true
      if args.indices.contains(index) && args[index] == "nomonolith" { index += 1 }
    case "-noGenerateSpecTE":
      state.traceSpecDisabled = true
    case let noTE where noTE.lowercased() == "-note":
      state.traceSpecDisabled = true
    case "-noGenerateSpecTEBin":
      state.traceBinaryDisabled = true
    case let noTEBin where noTEBin.lowercased() == "-notebin":
      state.traceBinaryDisabled = true
    case "-simulate", "-generate":
      state.mode = flag == "-generate" ? "generate" : "simulate"
      if index < args.count && ["stats=", "file=", "num=", "sched"].contains(where: {
        args[index].contains($0)
      }) {
        let options = args[index].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        index += 1
        var traceCount: Int64?
        var actionStatistics: ActionStatistics?
        for option in options {
          if option == "stats=basic" {
            actionStatistics = .basic
          } else if option == "stats=full" {
            actionStatistics = .full
          } else if option.hasPrefix("num=") {
            let count = option.replacingOccurrences(of: "num=", with: "")
            traceCount = parseJavaLong(count)
            if traceCount == nil {
              throw CLIParseError.uncaught("java.lang.NumberFormatException: For input string: \"\(count)\"")
            }
          } else if option.hasPrefix("file=") {
            state.options.simulationFile = option.replacingOccurrences(of: "file=", with: "")
          }
        }
        for option in options where option.hasPrefix("sched=") {
          let scheduler = String(option.dropFirst("sched=".count))
          if scheduler == "rl" {
            state.options.simulationScheduler = "rl"
          } else if scheduler == "rlaction" && state.options.simulationScheduler != "rl" {
            state.options.simulationScheduler = "rlaction"
          }
        }
        if let traceCount { state.options.simulationTraceCount = traceCount }
        if let actionStatistics { state.options.simulationActionStatistics = actionStatistics }
        if traceCount == nil && options.contains(where: { $0.hasPrefix("file=") }) {
          throw reject("Error: You need to specify a 'num' argument when using the 'file' argument, for example: '\"num=5,file=test.txt\"'.")
        }
      }
    case "-dump":
      if state.tlcVersion == "1.7.4" {
        FileHandle.standardError.write(Data("Error: tla-ts runs the Java classes tlc2.TLC and tla2sany.xml.XMLExporter, not -dump.\n".utf8))
        exit(1)
      }
      guard index < args.count else { throw reject("Error: A file name for dumping states required.") }
      let format = args[index]
      if format.hasPrefix("class,") {
        throw reject("Trying to instantiate a custom IStateWriter implementation \(format.replacingOccurrences(of: "class,", with: "")).")
      }
      let isDot = format.hasPrefix("dot") && index + 1 < args.count
      let file = args[isDot ? index + 1 : index]
      index += isDot ? 2 : 1
      let dumpPath = file.hasSuffix(isDot ? ".dot" : ".dump") ? file : file + (isDot ? ".dot" : ".dump")
      state.options.dumpPath = dumpPath
      state.options.dumpIsDot = isDot
      if isDot {
        let dumpOptions = format.split(separator: ",", omittingEmptySubsequences: false).dropFirst()
        state.options.dumpDotColorize = dumpOptions.contains(where: { $0.lowercased() == "colorize" })
        state.options.dumpDotActionLabels = dumpOptions.contains(where: { $0.lowercased() == "actionlabels" })
        state.options.dumpDotSnapshot = dumpOptions.contains(where: { $0.lowercased() == "snapshot" })
        state.options.dumpDotConstrained = dumpOptions.contains(where: { $0.lowercased() == "constrained" })
        state.options.dumpDotStuttering = dumpOptions.contains(where: { $0.lowercased() == "stuttering" })
        state.options.dumpDotStrict = dumpOptions.contains(where: { $0.lowercased() == "strict" })
      }
    case let traceFlag where traceFlag.lowercased() == "-loadtrace" || traceFlag.lowercased() == "-dumptrace":
      let name = traceFlag.lowercased() == "-loadtrace" ? "-loadTrace" : "-dumpTrace"
      guard index + 1 < args.count else {
        throw reject(traceFlag.lowercased() == "-loadtrace"
          ? "Error: A format and a file name for loading traces required."
          : "Error: A format and a file name for dumping traces required.")
      }
      let format = args[index]
      index += 2
      let formats = traceFlag.lowercased() == "-loadtrace" ? loadedTraceFormats : dumpedTraceFormats
      guard formats.contains(where: { $0.lowercased() == format.lowercased() }) else {
        throw reject("Error: Unknown format \(format) given to \(name).")
      }
      if traceFlag.lowercased() == "-dumptrace" {
        state.options.traceExports.append(
          TraceExportRequest(format: format, path: args[index - 1]))
      } else {
        state.options.loadTraceFormat = format
        state.options.loadTracePath = args[index - 1]
      }
    case let postFlag where postFlag.lowercased() == "-postcondition":
      guard let target = take() else {
        throw reject("Error: Module!Operator for postCondition required.")
      }
      guard target.contains("!") else {
        throw reject("Module!Operator for postCondition required. Encountered: \(target)")
      }
      let parts = splitLikeJava(target, "!")
      guard parts.count == 2 else {
        throw reject("Module!Operator for postCondition must be of the form module!operator. Encountered: \(target)")
      }
      guard !parts[0].isEmpty else {
        throw reject("Module name for postCondition required. Encountered: \(target)")
      }
      guard !parts[0].contains(".") else {
        throw reject("Module name for postCondition must not contain a dot. Encountered: \(parts[0])")
      }
      guard !parts[1].contains(".") else {
        throw reject("Operator name for postCondition must not contain a dot. Encountered: \(parts[1])")
      }
      state.postConditions.append(target)
    default:
      if flag.hasPrefix("-") {
        throw reject("Error: unrecognized option: \(flag)")
      }
      state.specs.append(flag)
    }
  }

  if !state.showsWarnings && suppressedTLC.count + suppressedSANY.count > 0 {
    throw reject(
      "Error: -nowarning already suppresses all warnings, making -suppressMessages redundant. Remove -nowarning to suppress only the specified messages, or remove -suppressMessages to suppress all warnings.")
  }
  let tlcOverlap = Array(Set(suppressedTLC.filter { errorTLC.contains($0) })).sorted()
  let sanyOverlap = Array(Set(suppressedSANY.filter { errorSANY.contains($0) })).sorted()
  let overlap = !tlcOverlap.isEmpty
    ? tlcOverlap.map { String($0) }
    : sanyOverlap.map { sanyWarningCodes[$0] ?? String($0) }
  if !overlap.isEmpty {
    throw reject(
      "Error: The following codes were set to both -suppressMessages and -messagesAsErrors: [\(overlap.joined(separator: ", "))]")
  }
  state.suppressedCodes = suppressedTLC.map { Int($0) } + suppressedSANY.map { Int($0) }
  state.errorCodes = errorTLC.map { Int($0) } + errorSANY.map { Int($0) }
  if !state.seedWasSet {
    var rng = SystemRandomNumberGenerator()
    let high = UInt64(UInt32.random(in: UInt32.min...UInt32.max, using: &rng))
    let low = UInt64(UInt32.random(in: UInt32.min...UInt32.max, using: &rng))
    state.options.seed = Int64(bitPattern: (high << 32) | low)
  }
  if state.mode == "simulate" || state.mode == "generate" {
    state.options.isSimulation = true
    state.options.simulationMode = state.mode
    state.options.simulationDepth = Int(state.depth)
    state.options.simulationAril = state.aril
  }
  if let workers = state.workers { state.options.workers = workers }
  state.options.systemProperties = state.systemProperties
  state.options.tlcVersion = state.tlcVersion
  let communityOnClassPath = state.classPathEntries.contains {
    let name = ($0 as NSString).lastPathComponent.lowercased()
    return name.contains("communitymodules")
  }
  if !state.classPathEntries.isEmpty || state.tlcVersion != "master" {
    state.options.communityModulesOverrides = communityOnClassPath
  } else {
    state.options.communityModulesOverrides = false
  }
  return state
}

private func fail(_ message: String, status: Int32 = 255) -> Never {
  FileHandle.standardError.write(Data("Error: \(message)\n".utf8))
  exit(status)
}

private func commandLineFail(_ message: String, status: Int32 = 1, isTool: Bool = false) -> Never {
  let reporter = Reporter { print($0, terminator: "") }
  reporter.isToolMode = isTool
  reporter.printWelcome()
  reporter.commandLineError(message)
  exit(status)
}

private func describe(_ error: ContractError) -> String {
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

private func makeReporter(_ parsed: ParsedCommandLine) -> Reporter {
  let reporter = Reporter { print($0, terminator: "") }
  reporter.isToolMode = parsed.isTool
  reporter.showsWarnings = parsed.showsWarnings
  reporter.suppressedCodes = Set(parsed.suppressedCodes)
  reporter.errorCodes = Set(parsed.errorCodes)
  reporter.onWarningAsError = { code in
    fflush(stdout)
    exit(Reporter.exitStatus(for: code))
  }
  return reporter
}

private func checkSwift(_ path: String, options: CheckOptions, reporter: Reporter) -> Int32 {
  do {
    var contract = try SwiftSourceCompiler.compile(
      file: URL(fileURLWithPath: path), calls: options.swiftCalls)
    if options.checksSwiftDeadlock {
      contract.checksDeadlock = true
    }
    if options.printsFrame {
      let output = try contract.translate()
      print(output.module)
      print(output.config, terminator: "")
    }
    for note in contract.notes {
      print(note)
    }
    if !contract.skippedFunctions.isEmpty {
      for skipped in contract.skippedFunctions {
        print("TLA-swift calls no \(skipped.name): \(skipped.reason)")
      }
      let checked = contract.exportedFunctionCount - contract.skippedFunctions.count
      let file = URL(fileURLWithPath: path).lastPathComponent
      if checked == 0 {
        print(
          "TLA-swift can't check any function that \(file) exports: the lines above say why it calls none of them")
        return 75
      }
      print(
        "TLA-swift checks \(checked) of the \(contract.exportedFunctionCount) functions that \(file) exports: the lines above say why it calls none of the others")
    }
    return try contract.check(reporter: reporter, options: options)
  } catch let error as SwiftSourceError {
    return reportFailure("\(path):\(error.line):\(error.column): \(error.message)")
  } catch let error as ContractError {
    return reportFailure("\(path):1:1: \(describe(error))")
  } catch {
    return reportFailure("\(path):1:1: \(error)")
  }
}

private func reportFailure(_ message: String, status: Int32 = 255) -> Int32 {
  FileHandle.standardError.write(Data("Error: \(message)\n".utf8))
  return status
}

private func expandInputPaths(_ inputs: [String], isConfigured: Bool) -> [String] {
  let globCharacters = CharacterSet(charactersIn: "*?[{")
  return inputs.flatMap { argument -> [String] in
    let isGlob =
      argument.rangeOfCharacter(from: globCharacters) != nil
      && !FileManager.default.fileExists(atPath: argument)
    let matches: [String]
    if isGlob {
      var found = glob_t()
      defer { globfree(&found) }
      guard glob(argument, GLOB_BRACE, nil, &found) == 0 else { return [] }
      matches = (0..<Int(found.gl_pathc)).compactMap { index in
        found.gl_pathv[index].map { String(cString: $0) }
      }.sorted()
    } else {
      matches = [argument]
    }
    return matches.compactMap { path in
      let url = URL(fileURLWithPath: path)
      let ext = url.pathExtension
      let normalized: String
      if ext == "cfg" {
        normalized = path.dropLast(4) + ".tla"
      } else if ext == "tla" || ext == "swift" || isGlob || !ext.isEmpty {
        normalized = path
      } else {
        normalized = path + ".tla"
      }
      if isGlob && normalized.hasSuffix(".tla") && !isConfigured {
        let config = String(normalized.dropLast(4)) + ".cfg"
        if !FileManager.default.fileExists(atPath: config) { return nil }
      }
      return normalized
    }
  }
}

private func githubEscapeData(_ text: String) -> String {
  text.replacingOccurrences(of: "%", with: "%25")
    .replacingOccurrences(of: "\r", with: "%0D")
    .replacingOccurrences(of: "\n", with: "%0A")
}

private func githubEscapeProperty(_ text: String) -> String {
  githubEscapeData(text)
    .replacingOccurrences(of: ":", with: "%3A")
    .replacingOccurrences(of: ",", with: "%2C")
}

private func githubRelativePath(_ path: String) -> String {
  let current = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
  let target = URL(fileURLWithPath: path).standardizedFileURL
  let prefix = current.path.hasSuffix("/") ? current.path : current.path + "/"
  if target.path.hasPrefix(prefix) {
    return String(target.path.dropFirst(prefix.count))
  }
  return target.path
}

private func githubFailureAnnotation(path: String, status: Int32) -> String {
  let file = githubEscapeProperty(githubRelativePath(path))
  return "::error file=\(file),title=tla-swift::\(githubEscapeData("tla-swift stops with exit status \(status). The job log has its output."))"
}

private func checkTLAFile(
  _ spec: String, parsed: ParsedCommandLine, reporter: Reporter, startSeconds: Int
) -> Int32 {
  let module = URL(fileURLWithPath: spec)
  let base = module.deletingPathExtension()
  var options = parsed.options
  options.sourcePath = module.standardizedFileURL.path
  let specStem = base.lastPathComponent
  let isTraceSpecGenerated =
    parsed.traceSpecForced
    || (!parsed.traceSpecDisabled && !parsed.isTool && !parsed.isContinued
      && !specStem.contains("_TTrace"))
  if isTraceSpecGenerated {
    let defaultModule = "\(specStem)_TTrace_\(startSeconds)"
    let moduleName: String
    let directory: String
    if let output = parsed.traceSpecOutput {
      if output.lowercased().hasSuffix(".tla") {
        let name = (output as NSString).lastPathComponent
        let parent = (output as NSString).deletingLastPathComponent
        directory = parent
        moduleName = String(name.dropLast(4))
      } else {
        directory = output
        moduleName = defaultModule
      }
    } else {
      directory = base.deletingLastPathComponent().path
      moduleName = defaultModule
    }
    let specPath =
      directory.isEmpty || directory == "."
      ? "\(moduleName).tla" : "\(directory)/\(moduleName).tla"
    let display: String
    if let output = parsed.traceSpecOutput {
      display = output.contains("/") ? specPath : "./" + specPath
    } else {
      let rawDirectory = (spec as NSString).deletingLastPathComponent
      display = rawDirectory.isEmpty ? "./\(moduleName).tla" : "\(rawDirectory)/\(moduleName).tla"
    }
    options.traceSpecModule = moduleName
    options.traceSpecDirectory = directory
    options.traceSpecPath = specPath
    options.traceSpecDisplayPath = display
    if !parsed.traceBinaryDisabled {
      options.traceSpecFile =
        directory.isEmpty || directory == "."
        ? "\(moduleName).bin" : "\(directory)/\(moduleName).bin"
    }
  }

  if var dumpPath = options.dumpPath {
    if dumpPath.hasPrefix("${metadir}") {
      let metadir = module.deletingLastPathComponent().appendingPathComponent("states").path
      dumpPath = dumpPath.replacingOccurrences(of: "${metadir}", with: metadir)
      options.dumpPath = dumpPath
      try? FileManager.default.createDirectory(atPath: metadir, withIntermediateDirectories: true)
    }
    guard FileManager.default.createFile(atPath: dumpPath, contents: nil) else {
      print("Error: Unable to write to file \(dumpPath)")
      commandLineFail(
        "Error: Given file name \(dumpPath) for dumping states invalid.", status: 1,
        isTool: parsed.isTool)
    }
  }

  if options.tlcVersion != "1.7.4" {
    let temporary = options.systemProperties["java.io.tmpdir"]
      ?? FileManager.default.temporaryDirectory.path
    if !FileManager.default.fileExists(atPath: temporary) {
      var hash: UInt64 = 1469598103934665603
      for byte in module.standardizedFileURL.path.utf8 {
        hash = (hash ^ UInt64(byte)) &* 1099511628211
      }
      let name = "tlc-\(hash)"
      let path = temporary.hasSuffix("/") ? "\(temporary)\(name)" : "\(temporary)/\(name)"
      FileHandle.standardError.write(Data("java.nio.file.NoSuchFileException: \(path)\n".utf8))
    }
  }
  guard let source = readText(module) else {
    return reportFailure("Cannot read module \(module.path)", status: 150)
  }
  func reportMissingConfig(_ path: String) -> Int32 {
    reporter.printWelcome()
    reporter.printStartupBanner(options)
    return ModelChecker.reportConfigReadError(path, reporter)
  }
  let configuration: String
  if let configPath = parsed.configPath {
    if configPath.hasSuffix(".tla") {
      guard let embedded = readText(URL(fileURLWithPath: configPath)) else {
        return reportMissingConfig(configPath)
      }
      configuration = EmbeddedConfig.extract(source: embedded, name: base.lastPathComponent)
    } else {
      let name = configPath.hasSuffix(".cfg") ? configPath : configPath + ".cfg"
      guard let text = readText(URL(fileURLWithPath: name)) else {
        return reportMissingConfig(name)
      }
      configuration = text
    }
  } else {
    let name = (spec as NSString).deletingPathExtension + ".cfg"
    guard let text = readText(URL(fileURLWithPath: name)) else {
      return reportMissingConfig(name)
    }
    configuration = text
  }
  let directory = module.deletingLastPathComponent()
  options.runtimeInvariants = parsed.invariants
  options.postConditions = parsed.postConditions
  options.userFile = parsed.userFile
  let libraryDirectories = parsed.libraryPaths.filter { !$0.isEmpty }.map {
    URL(fileURLWithPath: $0)
  }
  return ModelChecker.run(
    module: base.lastPathComponent, config: configuration, options: options,
    reporter: reporter
  ) { name in
    if name == base.lastPathComponent { return source }
    if let text = readText(directory.appendingPathComponent(name + ".tla")) { return text }
    for library in libraryDirectories {
      if let text = readText(library.appendingPathComponent(name + ".tla")) { return text }
    }
    for entry in parsed.classPathEntries where !entry.isEmpty && !StandardModules.isStandardModule(name) {
      if entry.hasSuffix(".jar") {
        if let bytes = try? Jar.readJarEntry(entry, name: name + ".tla") {
          return String(decoding: bytes, as: UTF8.self)
        }
      } else if let text = readText(
        URL(fileURLWithPath: entry).appendingPathComponent(name + ".tla"))
      {
        return text
      }
    }
    return nil
  }
}

private func checkSwiftFiles(
  _ paths: [String], parsed: ParsedCommandLine, reporter: Reporter
) -> Int32 {
  do {
    var options = parsed.options
    options.sourcePath = URL(fileURLWithPath: paths[0]).standardizedFileURL.path
    var contract = try SwiftMultiFileCompiler.compile(
      paths: paths, calls: options.swiftCalls)
    if options.checksSwiftDeadlock { contract.checksDeadlock = true }
    if options.printsFrame {
      let output = try contract.translate()
      print(output.module)
      print(output.config, terminator: "")
    }
    for note in contract.notes { print(note) }
    return try contract.check(reporter: reporter, options: options)
  } catch let error as SwiftSourceFileError {
    return reportFailure(error.description, status: 255)
  } catch let error as SwiftSourceError {
    return reportFailure("\(paths[0]):\(error.line):\(error.column): \(error.message)")
  } catch {
    return reportFailure("\(error)")
  }
}

private func checkInputFile(
  _ spec: String, parsed: ParsedCommandLine, reporter: Reporter, startSeconds: Int
) -> Int32 {
  if spec.hasSuffix(".swift") {
    guard parsed.configPath == nil else {
      return reportFailure(
        "A Swift source file is checked with its generated configuration; -config is not supported.")
    }
    var options = parsed.options
    options.sourcePath = URL(fileURLWithPath: spec).standardizedFileURL.path
    return checkSwift(spec, options: options, reporter: reporter)
  }
  return checkTLAFile(spec, parsed: parsed, reporter: reporter, startSeconds: startSeconds)
}

private func checkFiles(
  _ paths: [String], parsed: ParsedCommandLine, startSeconds: Int
) -> Int32 {
  var exitCodes: [Int32] = []
  for (index, path) in paths.enumerated() {
    if index > 0 { print("") }
    let url = URL(fileURLWithPath: path)
    if path.hasSuffix(".swift") {
      print("Checking \(url.lastPathComponent)")
    } else {
      let stem = url.deletingPathExtension().lastPathComponent
      print("Checking \(url.lastPathComponent) with \(stem).cfg")
    }
    fflush(stdout)
    let status = checkInputFile(
      path, parsed: parsed, reporter: makeReporter(parsed), startSeconds: startSeconds)
    exitCodes.append(status)
    if parsed.isGithub && status != 0 {
      print(githubFailureAnnotation(path: path, status: status))
    }
  }
  return exitCodes.first(where: { $0 != 0 }) ?? 0
}


private func runTranslate(_ arguments: [String]) -> Int32 {
  if arguments.isEmpty || arguments.contains(where: { $0.hasPrefix("-") }) {
    return reportFailure("Usage: tla translate <Spec.swift>...", status: 255)
  }
  let mark = "\\* Written by tla translate\n"
  for path in arguments {
    guard path.hasSuffix(".swift") else {
      return reportFailure("\(path) isn't a .swift file that tla translate writes specifications for", status: 255)
    }
    let contract: Contract
    let output: (module: String, config: String)
    do {
      contract = try SwiftSourceCompiler.compile(file: URL(fileURLWithPath: path))
      output = try contract.translate()
    } catch let error as SwiftSourceError {
      return reportFailure("\(path):\(error.line):\(error.column): \(error.message)", status: 255)
    } catch let error as ContractError {
      return reportFailure("\(path):1:1: \(describe(error))", status: 255)
    } catch {
      return reportFailure("\(path):1:1: \(error)", status: 255)
    }
    let directory = (path as NSString).deletingLastPathComponent
    func outputPath(_ suffix: String) -> String {
      let name = "\(contract.name).\(suffix)"
      return directory.isEmpty ? name : "\(directory)/\(name)"
    }
    let files = [
      (outputPath("tla"), mark + output.module),
      (outputPath("cfg"), mark + output.config),
    ]
    for (file, _) in files {
      guard FileManager.default.fileExists(atPath: file) else { continue }
      guard let existing = try? String(contentsOfFile: file, encoding: .utf8),
        existing.hasPrefix(mark)
      else {
        return reportFailure(
          "\(file) exists and tla translate didn't write it: move it or delete it first",
          status: 255)
      }
    }
    for (file, text) in files {
      do {
        try text.write(toFile: file, atomically: true, encoding: .utf8)
      } catch {
        return reportFailure("cannot write \(file): \(error.localizedDescription)", status: 255)
      }
    }
    print("Wrote \(contract.name).tla")
  }
  return 0
}

private func run(_ arguments: [String], standardSources: StandardSources? = nil) -> Int32 {
  if let output = XmlExportCommand.launch(arguments: arguments) {
    if !output.stdout.isEmpty {
      FileHandle.standardOutput.write(Data(output.stdout.utf8))
    }
    if !output.stderr.isEmpty {
      FileHandle.standardError.write(Data(output.stderr.utf8))
    }
    return output.status
  }
  if arguments.first == "tlapm" {
    return Int32(runTlapm(Array(arguments.dropFirst())))
  }
  if arguments.first == "same" {
    let result = SameCommand.run(arguments: Array(arguments.dropFirst()))
    if !result.stdout.isEmpty {
      FileHandle.standardOutput.write(Data(result.stdout.utf8))
    }
    if !result.stderr.isEmpty {
      FileHandle.standardError.write(Data(result.stderr.utf8))
    }
    return result.status
  }
  if arguments.first == "translate" {
    return runTranslate(Array(arguments.dropFirst()))
  }
  do {
    var parsed = try parseCommandLine(arguments)
    parsed.options.standardSources = standardSources
    let expandedSpecs = expandInputPaths(parsed.specs, isConfigured: parsed.configPath != nil)
    let eligibleSpecs = expandedSpecs.filter {
      $0.hasSuffix(".tla") || $0.hasSuffix(".swift")
    }
    let specFile = eligibleSpecs.first ?? expandedSpecs.first
    let specDirectory = specFile.map {
      URL(fileURLWithPath: $0).deletingLastPathComponent()
    } ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    for request in parsed.options.traceExports {
      guard let missing = dumpedTraceCommunityModules[request.format.lowercased()] else {
        continue
      }
      if parsed.tlcVersion == "1.7.4" { continue }
      let moduleFile = specDirectory.appendingPathComponent("\(missing.module).tla").path
      if FileManager.default.fileExists(atPath: moduleFile) { continue }
      var onClassPath = false
      for entry in parsed.classPathEntries where !entry.isEmpty {
        if entry.hasSuffix(".jar") {
          if (try? Jar.readJarEntry(entry, name: "\(missing.module).tla")) != nil {
            onClassPath = true
            break
          }
        } else if FileManager.default.fileExists(
          atPath: URL(fileURLWithPath: entry)
            .appendingPathComponent("\(missing.module).tla").path)
        {
          onClassPath = true
          break
        }
      }
      if onClassPath { continue }
      let message = "Parsing or semantic analysis failed.\n-dumpTrace \(missing.format) requires the CommunityModules (https://github.com/tlaplus/CommunityModules) on the classpath, but TLC cannot find its module \(missing.module)."
      if parsed.isTool {
        print("@!@!@STARTMSG 2171:1 @!@!@\n\(message)\n@!@!@ENDMSG 2171 @!@!@")
      } else {
        print(message)
      }
      return 150
    }
    if parsed.configPath != nil && parsed.specs.count > 1 {
      commandLineFail(
        "Error: more than one input files: \(parsed.specs[0].hasSuffix(".tla") ? String(parsed.specs[0].dropLast(4)) : parsed.specs[0]) and \(parsed.specs[1])",
        status: 1, isTool: parsed.isTool)
    }
    var seenSpecs = Set<String>()
    let specs = eligibleSpecs.filter { seenSpecs.insert($0).inserted }
    guard let spec = specs.first else {
      commandLineFail("Error: Missing input TLA+ module.", status: 1, isTool: parsed.isTool)
    }
    if parsed.configPath != nil && specs.count > 1 {
      FileHandle.standardError.write(
        Data("Error: -config applies to one specification, but several were given.\n".utf8))
      return 1
    }
    let reporter = makeReporter(parsed)
    if let recover = parsed.recoverDirectory {
      let checkpoint = recover + "/vars.chkpt"
      if !FileManager.default.fileExists(atPath: checkpoint) {
        reporter.generalError(
          "The directory \(recover) holds no checkpoint to recover from.")
        return 255
      }
      return reportFailure(
        "tla-swift can't recover a model check from the checkpoint in \(recover).")
    }
    if parsed.isCheckpointRequested {
      return reportFailure("tla-swift doesn't write checkpoints.")
    }
    let startSeconds = Int(Date().timeIntervalSince1970)
    if specs.count > 1 && specs.allSatisfy({ $0.hasSuffix(".swift") }) {
      let status = checkSwiftFiles(specs, parsed: parsed, reporter: reporter)
      if parsed.isGithub && status != 0 {
        print(githubFailureAnnotation(path: specs[0], status: status))
      }
      return status
    }
    if specs.count > 1 {
      return checkFiles(specs, parsed: parsed, startSeconds: startSeconds)
    }
    let status = checkInputFile(
      spec, parsed: parsed, reporter: reporter, startSeconds: startSeconds)
    if parsed.isGithub && status != 0 {
      print(githubFailureAnnotation(path: spec, status: status))
    }
    return status
  } catch CLIParseError.usage {
    print(tlcUsage())
    return 1
  } catch CLIParseError.commandLine(let isTool, let message) {
    let reporter = Reporter { print($0, terminator: "") }
    reporter.isToolMode = isTool
    reporter.printWelcome()
    reporter.commandLineError(message)
    return 1
  } catch CLIParseError.uncaught(let message) {
    FileHandle.standardError.write(Data("Exception in thread \"main\" \(message)\n".utf8))
    return 1
  } catch {
    FileHandle.standardError.write(Data("Error: \(error)\n".utf8))
    return 255
  }
}

if let value = ProcessInfo.processInfo.environment["TLA_CONFORMANCE_FD"],
  let descriptor = Int32(value), CommandLine.arguments.count == 1
{
  unsetenv("TLA_CONFORMANCE_FD")
  let standard = StandardSources()
  do {
    try serveWorker(descriptor: descriptor) { run($0, standardSources: standard) }
  } catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
  }
} else {
  exit(run(Array(CommandLine.arguments.dropFirst())))
}
