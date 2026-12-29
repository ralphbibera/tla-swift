import Foundation

/// A string value. Equal texts share one object, so `===` compares them as JavaScript does.
final class TlaString {
  let units: [UInt16]
  @exclusivity(unchecked) var rank = -1
  @exclusivity(unchecked) var rankEpoch = -1
  @exclusivity(unchecked) var hash: Int32 = 0
  @exclusivity(unchecked) var fingerprint: Int32 = 0
  @exclusivity(unchecked) var hasHash = false
  @exclusivity(unchecked) var hasFingerprint = false
  let text: String

  private init(_ units: [UInt16], text: String?) {
    self.units = units
    self.text = text ?? String(decoding: units, as: UTF16.self)
  }

  var length: Int { units.count }

  // Leaf lock protecting `known`; never acquires any other lock.
  private static let knownLock = NSLock()
  // Accesses are synchronized by `knownLock`.
  nonisolated(unsafe) private static var known: [[UInt16]: TlaString] = [:]

  static func get(_ units: [UInt16]) -> TlaString {
    knownLock.lock()
    defer { knownLock.unlock() }
    if let string = known[units] { return string }
    let string = TlaString(units, text: nil)
    known[units] = string
    return string
  }

  static func get(_ text: String) -> TlaString {
    let units = Array(text.utf16)
    knownLock.lock()
    defer { knownLock.unlock() }
    if let string = known[units] { return string }
    let string = TlaString(units, text: text)
    known[units] = string
    return string
  }
}

extension TlaString: Hashable {
  static func == (left: TlaString, right: TlaString) -> Bool { left === right }
  func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
