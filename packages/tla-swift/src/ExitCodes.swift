/// tla-ts src/exit-codes.ts, without the exit codes of Node.

enum ExitStatus {
  static let success = 0
  static let abort = 1
  static let assumptionViolation = 10
  static let deadlock = 11
  static let safetyViolation = 12
  static let livenessViolation = 13
  static let assertViolation = 14
  static let traceMismatch = 15
  static let specEvaluationFailure = 75
  static let safetyEvaluationFailure = 76
  static let livenessEvaluationFailure = 77
  static let specParseError = 150
  static let configParseError = 151
  static let error = 255
}

private let messageExitStatuses: [Int: Int] = {
  var statuses: [Int: Int] = [:]
  for code in Array(2222...2245) + [2272, 2273, 2274, 2280, 2281] + Array(5001...5007) {
    statuses[code] = ExitStatus.configParseError
  }
  statuses[2253] = ExitStatus.livenessEvaluationFailure
  for code in [2109, 2115, 2103, 2147] { statuses[code] = ExitStatus.specEvaluationFailure }
  for code in [2111, 2146] { statuses[code] = ExitStatus.safetyEvaluationFailure }
  for code in [2107, 2110] { statuses[code] = ExitStatus.safetyViolation }
  for code in [2112, 2113, 2116, 2108] { statuses[code] = ExitStatus.livenessViolation }
  statuses[2114] = ExitStatus.deadlock
  for code in [2104, 2105, 2404, 2405, 2780] { statuses[code] = ExitStatus.assumptionViolation }
  statuses[2132] = ExitStatus.assertViolation
  for code in [2171, 3002] { statuses[code] = ExitStatus.specParseError }
  return statuses
}()

func getMessageExitStatus(_ code: Int) -> Int { messageExitStatuses[code] ?? ExitStatus.error }

@discardableResult
func setExitCode<Thrown>(_ error: Thrown, _ code: Int) -> Thrown {
  if let error = error as? TlaError, error.assignedExitCode == nil { error.assignedExitCode = code }
  return error
}

func getExitCode(_ error: any Error) -> Int? { (error as? TlaError)?.assignedExitCode }
