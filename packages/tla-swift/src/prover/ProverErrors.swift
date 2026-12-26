struct TlapmBugError: Error {
  let message = "Oops, this seems to be a bug in TLAPM."
}

struct TlaProverError: Error {
  let message: String

  init(_ message: String) {
    self.message = message
  }
}

struct TlaUnsupportedError: Error {
  let message: String

  init(_ message: String) {
    self.message = message
  }
}
