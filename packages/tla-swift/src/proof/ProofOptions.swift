import Foundation

enum ProofOptionType { case int, float, string }

struct ProofOption {
  let name: String
  let values: [ProofOptionType]
  let documentation: String
  let supported: Bool

  init(_ name: String, _ values: [ProofOptionType], _ documentation: String, supported: Bool = true)
  {
    self.name = name
    self.values = values
    self.documentation = documentation
    self.supported = supported
  }

  static let all: [ProofOption] = [
    .init("", [], " "),
    .init("(basic options)", [], " "),
    .init("", [], " "),
    .init("--help", [], " show this help message and exit", supported: false),
    .init("-help", [], " (same as --help)", supported: false),
    .init("--version", [], " show version number and exit"),
    .init("--verbose", [], " produce verbose messages", supported: false),
    .init("-v", [], " (same as --verbose)", supported: false),
    .init("", [], " "),
    .init("--where", [], " show location of standard library and exit", supported: false),
    .init("--config", [], " show configuration and exit"),
    .init("--summary", [], " show summary of theorems (implies -N and not -C)"),
    .init(
      "--strict", [],
      " report incomplete proofs, empty proof targets and failed obligations as errors and exit with a non-zero status"
    ),
    .init("--timing", [], " show runtime statistics", supported: false),
    .init("", [], " "),
    .init("-I", [.string], "<dir> add <dir> to search path"),
    .init("-d", [.string], "", supported: false),
    .init("", [], " "),
    .init("-k", [], " keep going on backend failures"),
    .init("-N", [], " do not run any backend verifiers"),
    .init("-C", [], " check proofs in Isabelle/TLA+", supported: false),
    .init("", [], " "),
    .init("--threads", [.int], "<int> set number of worker threads to <int>"),
    .init("--method", [.string], "<meth> set default method to <meth> (try --method help)"),
    .init("--solver", [.string], "<solver> set SMT solver to <solver>"),
    .init("--smt-logic", [.string], "<logic> set SMT logic to <logic>"),
    .init("--stretch", [.float], "<f> multiply all timeouts by <f>"),
    .init("--fast-isabelle", [], "", supported: false),
    .init("", [], " "),
    .init("(advanced options)", [], " "),
    .init("", [], " "),
    .init("--noflatten", [], " do not flatten obligations"),
    .init("--nonormal", [], " do not normalize obligations before printing", supported: false),
    .init("--debug", [.string], "{[-]<flag>} enable/disable debugging flags"),
    .init("--paranoid", [], "", supported: false),
    .init("--isaprove", [], "", supported: false),
    .init("", [], " "),
    .init("--toolbox", [.int, .int], "<int><int> toolbox mode"),
    .init(
      "--toolbox-vsn", [.int], "<int> Toolbox protocol version, 1|2, 1 by default.",
      supported: false),
    .init("--line", [.int], "<int> line to prove"),
    .init(
      "--wait", [.int], "<time> wait for <time> before printing obligations in progress",
      supported: false),
    .init(
      "--stdin", [],
      " read the tla file from stdin instead of file system. Only applies if single tla file is provided as input.",
      supported: false),
    .init(
      "--prefer-stdlib", [],
      " prefer built-in standard modules if the module search path contains files with the same names as modules in stdlib.",
      supported: false),
    .init(
      "--parser", [.string], " Set parser backend to use: TLAPM (default) or SANY.",
      supported: false),
    .init(
      "--module-jar", [.string],
      " Add a path to a .jar file containing additional TLA+ modules, such\n        as the community modules. Multiple .jar files can be added by using\n        this option multiple times.",
      supported: false),
    .init("--noproving", [], " do not prove, report fingerprinted results only"),
    .init("", [], " "),
    .init("--printallobs", [], " print obligations in all toolbox messages"),
    .init("", [], " "),
    .init("--fpdir", [.string], "", supported: false),
    .init("--safefp", [], " check tlapm, zenon, Isabelle versions for fingerprints"),
    .init(
      "--nofp", [],
      " do not use existing fingerprints, but overwrite any preexisting fingerprints associated with the current proof obligations, using the newly computed fingerprints and results"
    ),
    .init("--nofpl", [.int, .int], "<int><int> disable fingerprint use between given lines"),
    .init("--cleanfp", [], " erase fingerprint file before starting"),
    .init("", [], " "),
    .init(
      "--erasefp", [.string, .string],
      "<f><back> erase from file <f> all results of backend <back>", supported: false),
    .init(
      "--printfp", [.string], "<f> print the fingerprints stored in file <f> and quit",
      supported: false),
    .init("--usefp", [.string], "<f> load fingerprints from file <f> (save as usual)"),
    .init(
      "--fpp", [], " print the fingerprints of obligations in toolbox messages", supported: false),
    .init(
      "--cache-dir", [.string],
      "<directory> save auxiliary and temporary files under <directory>. Alternatively, this directory can be defined via the variable `TLAPM_CACHE_DIR` of the runtime environment. The command-line parameter takes precedence over the environment variable. If neither is specified, the default value is \".tlacache\"."
    ),
  ]

  static let methodHelp = """
    configured methods:

      zenon   -- Zenon
      auto    -- Isabelle with "auto" tactic
      blast   -- Isabelle with "blast" tactic
      force   -- Isabelle with "force" tactic
      smt     -- Default SMT solver
      z3      -- Z3
      cvc5    -- cvc5
      yices   -- Yices
      verit   -- VeriT
      spass   -- SPASS
      zipper  -- Zipperposition
      ls4     -- LS4

      fail    -- Dummy method that always fails
    """

  static let usage = """
    Usage: tla <Spec.tla|Spec.cfg|spec.ts|spec.js|glob>... [-config <Spec.cfg>] [-calls <num>] [-checkDeadlock] [-checkTypes] [-continue] [-deadlock] [-dump [<format>] <file>] [-fp <num>] [-frame] [-github] [-lncheck <final|default|off>] [-maxSetSize <num>] [-metadir <directory>] [-nowarning] [-seed <num>] [-strictThrows] [-terse] [-tool] [-view] [-workers <count|auto>]
           tla tlapm [-N] [--summary] [--strict] [--toolbox <start> <end>] [--line <num>] [--printallobs] [--threads <num>] [--version] [--config] [-I <directory>]... [-k] [--noproving] [--nofp] [--nofpl <start> <end>] [--safefp] [--cleanfp] [--usefp <file>] [--cache-dir <directory>] [--debug <flags>]... [--method <methods>] [--solver <command>] [--smt-logic <logic>] [--stretch <factor>] [--noflatten] <Module.tla|glob>...
           tla same <file>:<function> <file>:<function>
           tla translate <Spec.tla.ts>...
           tla [<JVM option>]... tlc2.TLC <TLC option>... <Spec>
           (-cp tla2tools.jar or -Dtla-ts.tlc=1.7.4 picks the TLC to reproduce)
           tla [<JVM option>]... tla2sany.xml.XMLExporter [-I <directory>]... [-o] [-t] [-r] [-u] <Module.tla>
    """
}
