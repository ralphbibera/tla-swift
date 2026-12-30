/// tla-ts src/check.ts and src/search.ts, the options and the prepared search

struct CliSettings {
  var readLine: (() throws -> String?)?
  var printPrompt: ((_ text: String, _ code: Int?) -> Void)?
  var hasUserFile: Bool?
  var runtimeInvariants: [RuntimeInvariant]?
  var errorCodes: [Int]?
  var systemProperties: OrderedMap<String, String>?
  var environmentVariables: OrderedMap<String, String>?
  // Whether SANY's checks accepted the spec, whose levels the check then doesn't check again.
  var isSanyAccepted: Bool?
  /// Receives whether the spec has warnings once the front end is done.
  var onFrontEnd: ((_ hasWarnings: Bool) throws -> Void)?
  /// The modules whose operators TLC overrides in Java, as the class path's override classes name them.
  var overriddenModules: OrderedSet<String>?
}

struct ModuleOperator {
  var kind: ModuleOperatorKind
  var module: String
  var `operator`: String
  var constants: OrderedMap<String, String>?
}

enum ModuleOperatorKind: String {
  case postcondition
  case constraint
  case view
}

enum TlcScheduler: String {
  case random
  case rl
  case rlaction
}

struct TraceSpecOptions {
  var module: String
  var traceFile: String?
}

struct CheckOptions {
  enum LivenessCheck: String { case `default`, final, off }

  enum Config {
    case text(String)
    case model(ModelConfig)
  }

  var source: ModuleSource
  var config: Config
  var loadModule: ModuleLoader?
  var loadClass: ((_ name: String) throws -> [UInt8]?)?
  var onPrint: ((_ text: String) -> Void)?
  var onPause: (() -> Void)?
  var files = FileSystem()
  var seed: Int64?
  var workers: Int?
  /// TLC's -lncheck: "final" checks liveness only on the complete graph, "off" never looks for a cycle.
  var livenessCheck: LivenessCheck?
  /// TLC's -fp: the index of the polynomial in TLC's FP64.Polys that fingerprints states.
  var fingerprintPolynomial: Int?
  /// False for TLC's -terse, which prints a lazy value, such as SUBSET S, without enumerating it.
  var isLazyValueExpanded: Bool?
  /// TLC's -view: prints each state as the value of the configuration's VIEW.
  var isViewPrinted: Bool?
  /// TLC's -difftrace: compares each state of a trace with the one before it, as TLC does to print only what changed.
  var isDiffTrace: Bool?
  /// TLC's -maxSetSize: the most elements TLC enumerates into a set, or states into a list of them.
  var maxSetSize: Int?
  /// TLC's -dump: writes the reachable states, or with `dot` the state graph, through writeFile.
  var dump: StateDump?
  /// Receives the state graph, which the check of a service's calls reads after the search.
  var stateGraph: StateGraph?
  /// TLC's -tool, which changes the messages of TLC's errors.
  var isTool: Bool?
  /// TLC's -continue: reports each violation through onProgress and goes on.
  var isContinued: Bool?
  /// Skips fingerprintDistance, which takes fingerprinting every state again after the search.
  var isFingerprintDistanceSkipped: Bool?
  var moduleOperators: [ModuleOperator]?
  /// TLC's trace exploration spec, and the binary trace TLC records for it unless -noTEBin.
  var traceSpec: TraceSpecOptions?
  /// Whether the caller printed SANY's report, its warnings included, before the check.
  var isSanyReported: Bool?
  /// Names the steps of a trace as the search took them, for a spec whose next steps depend on how far the search is.
  var isTakenStepTraced: Bool?
  /// False for TLC's -nowarning, which changes how TLC computes some successors.
  var isWarningEnabled: Bool?
  /// TLC's -coverage, in minutes.
  var coverage: Double?
  /// The most values a check stores before it stops with TlaStoreLimitError.
  var maxStoredValues: Int?
  /// The most objects and environments a program's heap holds before its check stops with TlaHeapBudgetError.
  var maxHeapObjects: Int?
  var version: TlcVersion?
  var onProgress: ((_ progress: CheckProgress) throws -> Void)?
  var settings = CliSettings()
  var referenceTrace: SwiftReferenceTrace?
  var swiftAsyncTrace: SwiftAsyncTrace?
  var isSwiftModel: Bool = false
  /// Whether integers have 64 bits instead of the 32 that TLC has.
  var allowsWideIntegers = false
  var isTypedTierDisabled: Bool = false

  init(source: ModuleSource, config: Config) {
    self.source = source
    self.config = config
  }
}
