/// A string value. Equal texts share one object, so `===` compares them as JavaScript does.
final class TlaString {
  let units: [UInt16]
  @exclusivity(unchecked) var rank = -1
  @exclusivity(unchecked) var rankEpoch = -1
  @exclusivity(unchecked) var hash: Int32 = 0
  @exclusivity(unchecked) var fingerprint: Int32 = 0
  @exclusivity(unchecked) var hasHash = false
  @exclusivity(unchecked) var hasFingerprint = false
  private(set) lazy var text = String(decoding: units, as: UTF16.self)

  private init(_ units: [UInt16]) { self.units = units }

  var length: Int { units.count }

  nonisolated(unsafe) private static var known: [[UInt16]: TlaString] = [:]

  static func get(_ units: [UInt16]) -> TlaString {
    if let string = known[units] { return string }
    let string = TlaString(units)
    known[units] = string
    return string
  }

  static func get(_ text: String) -> TlaString { get(Array(text.utf16)) }
}

extension TlaString: Hashable {
  static func == (left: TlaString, right: TlaString) -> Bool { left === right }
  func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
