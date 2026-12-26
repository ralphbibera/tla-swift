struct PragmaSetting {
  let hint: String
  let value: PragmaValue
  let location: Locus
}

enum PragmaValue {
  case `default`
  case string(String)
  case float(Double)
}

struct OldMethod {
  var name: String
  var tactic: String?
  var timeout: Double?
}

typealias PragmaSettings = [PragmaSetting]

struct SourceASTToken {
  var text: String
  var location: Locus?
}

final class Pragmas {
  let file: String
  var settings: [ObjectIdentifier: [[PragmaSetting]]] = [:]
  var methods: [ObjectIdentifier: OldMethod] = [:]
  var suppressions: [ObjectIdentifier: SourceASTToken] = [:]

  init(file: String) { self.file = file }
}

func createPragmas(_ file: String) -> Pragmas {
  Pragmas(file: file)
}
