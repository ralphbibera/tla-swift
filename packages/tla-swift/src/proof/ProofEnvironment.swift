import Foundation

struct ProofEnvironment {
  func configuration(_ options: ProofArguments, version: String) -> String {
    let environment = ProcessInfo.processInfo.environment
    let smtCommand = options.value("--solver") ?? environment["TLAPM_SMT_SOLVER"]
    let isFlattened =
      !options.has("--noflatten")
      && ["yes", "true", nil].contains(environment["TLAPM_FLATTEN"])
    return formatTlapmConfig(
      TlapmConfig(
        solvers: findSolvers(environment), smtCommand: smtCommand, workers: options.workers,
        isFlattened: isFlattened))
  }
}
