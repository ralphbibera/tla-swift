class TlaProofError: Error, CustomStringConvertible {
  let message: String
  let failure: String?
  let exception: String
  let locus: Locus?

  init(
    _ message: String, failure: String? = nil, exception: String? = nil, locus: Locus? = nil
  ) {
    self.message = message
    self.locus = locus
    if let exception {
      self.exception = exception
      self.failure = nil
    } else {
      let reported = failure ?? message
      self.failure = reported
      self.exception = "Failure(\(jsonString(reported)))"
    }
  }

  var description: String { message }
}

final class TlapmBugError: TlaProofError {
  init(_ exception: String = "Assert_failure") {
    super.init("Oops, this seems to be a bug in TLAPM.", exception: exception)
  }
}

struct TlaProverError: Error, CustomStringConvertible {
  let message: String

  init(_ message: String) {
    self.message = message
  }

  var description: String { message }
}


struct TlaMethodError: Error, CustomStringConvertible {
  let message: String
  let locus: Locus?

  init(_ message: String, _ locus: Locus? = nil) {
    self.message = message
    self.locus = locus
  }

  var description: String { message }
}

/// The API does not support this input or operation yet.
public final class TlaUnsupportedError: TlaError, @unchecked Sendable {
  public override init(_ message: String, location: Location? = nil) {
    super.init(message, location: location)
  }
}
