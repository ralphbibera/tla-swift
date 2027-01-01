import Foundation

/// How the text operators read strings.
enum SwiftTextMode {
  /// As TLC does, by UTF-16 units.
  case units
  /// As Swift does, by Characters, where equal text is the same string.
  case characters
  /// The same for a program that also reads the bytes of its text, which equal strings can differ in.
  case charactersAndBytes
}

// Set before a search starts and only read while it runs.
nonisolated(unsafe) var swiftTextMode = SwiftTextMode.units

/// A String.Index, which Swift compares by its place alone. One that a String made also says that it
/// starts a Character, and how long that is. Swift then uses this on any other text too.
struct SwiftTextIndex {
  /// The number of bytes before it.
  let place: Int
  let isCharacterAligned: Bool
  let width: Int?

  /// Swift has six bits for the length.
  init(place: Int, width: Int?) {
    self.place = place
    isCharacterAligned = true
    self.width = width.flatMap { $0 < 64 ? $0 : nil }
  }

  init(place: Int) {
    self.place = place
    isCharacterAligned = false
    width = nil
  }

  /// The model holds the index as one number: 128 times its place, and 1 and the length.
  init(code: Int) {
    let mark = code & 127
    place = code >> 7
    isCharacterAligned = mark > 0
    width = mark > 1 ? mark - 1 : nil
  }

  var code: Int { place << 7 | (isCharacterAligned ? 1 + (width ?? 0) : 0) }
}

/// Text as Swift sees it. TLA+ compares strings by their units, so text is kept in its canonical
/// composed form, in which Swift's equal strings are the same.
enum SwiftText {
  private static func describe(_ scalar: Unicode.Scalar) -> String {
    "U+" + String(scalar.value, radix: 16, uppercase: true).leftPadded(to: 4)
  }

  /// Scalars that equal another one, although Swift reads a number from only one of them or gives
  /// them other properties, such as the Kelvin sign and K.
  private static let unequalScalars: Set<UInt32> = [0x37E, 0x3D3, 0x3D4, 0x1FEF, 0x212A, 0xFA05]

  /// The one form of all strings that Swift calls equal to this one.
  static func normalize(_ text: String, keepsBytes: Bool) throws -> String {
    for scalar in text.unicodeScalars {
      // Later versions of Unicode can give a scalar that has no meaning yet another form.
      guard let age = scalar.properties.age, age.major < 15 || (age.major == 15 && age.minor == 0)
      else {
        throw try createRefusal(
          "tla-swift can't model \(describe(scalar)) in a String, because Swift 6.0 doesn't know it yet"
        )
      }
    }
    // From the decomposed form, which equal texts share whatever Foundation does next.
    let normal = text.decomposedStringWithCanonicalMapping.precomposedStringWithCanonicalMapping
    // Foundation on macOS composes a tag letter and an accent, as in U+E0067 U+0301, and Swift doesn't.
    guard normal == text else {
      throw try createRefusal(
        "tla-swift can't model the String \(text.unicodeScalars.map(describe).joined(separator: " ")), because its composed form isn't equal to it"
      )
    }
    for scalar in text.unicodeScalars + Array(normal.unicodeScalars)
    where unequalScalars.contains(scalar.value) {
      throw try createRefusal(
        "tla-swift can't model \(describe(scalar)) in a String, because it equals another character that Swift treats differently"
      )
    }
    if keepsBytes, !normal.unicodeScalars.elementsEqual(text.unicodeScalars) {
      throw try createRefusal(
        "tla-swift can't model the bytes of a String that isn't in Unicode's composed form")
    }
    return normal
  }

  static func isPlain(_ units: [UInt16]) -> Bool { units.allSatisfy { $0 < 0x80 && $0 != 0x0D } }

  /// The ends of the Characters, in units.
  static func ends(_ string: TlaString) throws -> [Int] {
    if let known = cache.get(string) { return known }
    if let scalar = findUnstable(Array(string.text.unicodeScalars)) {
      throw try createRefusal(
        "tla-swift can't count the Characters of a String with \(describe(scalar)), because versions of Swift divide it differently"
      )
    }
    var end = 0
    let ends = string.text.map { character -> Int in
      end += character.utf16.count
      return end
    }
    cache.set(string, ends)
    return ends
  }

  /// The Characters before an index, which goes back to the start of the Character that it is in.
  static func countCharacters(_ string: TlaString, before index: SwiftTextIndex) throws -> Int {
    let place = index.place
    if isPlain(string.units) {
      if place < string.length, index.width ?? 1 != 1 { throw try refuseIndex() }
      return min(max(place, 0), string.length)
    }
    let ends = try byteEnds(string)
    var low = 0
    var high = ends.count
    while low < high {
      let middle = (low + high) / 2
      if ends[middle] <= place { low = middle + 1 } else { high = middle }
    }
    if index.isCharacterAligned, place <= ends.last ?? 0 {
      let start = low == 0 ? 0 : ends[low - 1]
      let width = low < ends.count ? ends[low] - start : nil
      guard place == start, width == nil || index.width == nil || index.width == width else {
        throw try refuseIndex()
      }
    }
    return low
  }

  /// The index after the first `count` Characters, as Swift gets by going over them.
  static func findIndex(_ string: TlaString, after count: Int) throws -> SwiftTextIndex {
    if isPlain(string.units) {
      return SwiftTextIndex(place: count, width: count < string.length ? 1 : nil)
    }
    let ends = try byteEnds(string)
    let place = count == 0 ? 0 : ends[count - 1]
    return SwiftTextIndex(place: place, width: count < ends.count ? ends[count] - place : nil)
  }

  private static func refuseIndex() throws -> TlaError {
    try createRefusal(
      "tla-swift can't model an index that comes from other text, because it isn't the start of a Character of this text or the Character there has another length"
    )
  }

  private static func byteEnds(_ string: TlaString) throws -> [Int] {
    var bytes = 0
    var start = 0
    return try ends(string).map { end in
      bytes += String(decoding: string.units[start..<end], as: UTF16.self).utf8.count
      start = end
      return bytes
    }
  }

  /// The index, or the start of the scalar that it is in.
  static func alignToScalar(_ string: TlaString, _ index: Int) -> Int {
    let bytes = string.text.utf8
    guard index > 0, index < bytes.count else { return index }
    var place = bytes.index(bytes.startIndex, offsetBy: index)
    var aligned = index
    while bytes[place] & 0xC0 == 0x80 {
      place = bytes.index(before: place)
      aligned -= 1
    }
    return aligned
  }

  /// Where reading starts. Swift doesn't check an index that a String has made.
  private static func startOfReading(_ string: TlaString, _ index: SwiftTextIndex) throws -> Int {
    let aligned = alignToScalar(string, index.place)
    if index.isCharacterAligned, aligned != index.place { throw try refuseIndex() }
    return aligned
  }

  /// A part of the text, which can start or end in a Character, as in the middle of CRLF.
  static func slice(
    _ string: TlaString, _ from: SwiftTextIndex, _ to: SwiftTextIndex
  ) throws -> TlaString {
    let bytes = Array(string.text.utf8)
    let part = try bytes[startOfReading(string, from)..<startOfReading(string, to)]
    return TlaString.get(String(decoding: part, as: UTF8.self))
  }

  /// The Character that starts at the index, also where that is in the middle of CRLF.
  static func readCharacter(_ string: TlaString, _ index: SwiftTextIndex) throws -> TlaString {
    let rest = try slice(string, index, SwiftTextIndex(place: string.text.utf8.count))
    let character = isPlain(rest.units) ? 1 : try ends(rest)[0]
    let read = TlaString.get(Array(rest.units[0..<character]))
    if let width = index.width, width != read.text.utf8.count { throw try refuseIndex() }
    return read
  }

  /// A scalar that versions of Swift treat differently where it is.
  private static func findUnstable(_ scalars: [Unicode.Scalar]) -> Unicode.Scalar? {
    func isIn(_ ranges: [ClosedRange<UInt32>], _ scalar: Unicode.Scalar) -> Bool {
      ranges.contains { $0.contains(scalar.value) }
    }
    if let scalar = scalars.first(where: { $0.value == 0x11A3A }) { return scalar }
    for (place, joiner) in scalars.enumerated() {
      let isVirama = swiftTextViramas.contains(joiner.value)
      guard isVirama || joiner.value == 0x200D else { continue }
      func isUnstable(_ scalar: Unicode.Scalar) -> Bool {
        isIn(swiftTextJoinedScalars, scalar) || (isVirama && isIn(swiftTextConjunctScalars, scalar))
      }
      // A joiner reaches over marks to the first scalar that isn't one.
      for direction in [-1, 1] {
        var next = place + direction
        while scalars.indices.contains(next) {
          let scalar = scalars[next]
          if isUnstable(scalar) { return scalar }
          let properties = scalar.properties
          guard
            properties.isGraphemeExtend || properties.canonicalCombiningClass != .notReordered
              || properties.generalCategory == .spacingMark || scalar.value == 0x200D
          else { break }
          next += direction
        }
      }
    }
    return nil
  }

  static func join(_ left: TlaString, _ right: TlaString) throws -> TlaString {
    let units = left.units + right.units
    // ASCII never joins with what comes before it.
    if right.units.first.map({ $0 < 0x80 }) != false { return TlaString.get(units) }
    return TlaString.get(
      try normalize(
        String(decoding: units, as: UTF16.self), keepsBytes: swiftTextMode == .charactersAndBytes))
  }

  private static func requireKnownProperties(_ string: TlaString) throws {
    for scalar in string.text.unicodeScalars where scalar.value >= 0x80 {
      if swiftTextPropertyScalars.contains(where: { $0.contains(scalar.value) }) {
        throw try createRefusal(
          "tla-swift can't model the case and properties of \(describe(scalar)), because versions of Swift differ"
        )
      }
    }
  }

  static func convertCase(_ string: TlaString, isUpper: Bool) throws -> TlaString {
    try requireKnownProperties(string)
    let text = isUpper ? string.text.uppercased() : string.text.lowercased()
    return TlaString.get(
      try normalize(text, keepsBytes: swiftTextMode == .charactersAndBytes))
  }

  /// A property of the Character, or nil for one that this doesn't know.
  static func hasProperty(_ string: TlaString, _ name: String) throws -> Bool? {
    try requireKnownProperties(string)
    guard let character = string.text.first else { return nil }
    switch name {
    case "isLetter": return character.isLetter
    case "isNumber": return character.isNumber
    case "isWholeNumber": return character.isWholeNumber
    case "isWhitespace": return character.isWhitespace
    case "isNewline": return character.isNewline
    case "isUppercase": return character.isUppercase
    case "isLowercase": return character.isLowercase
    case "isPunctuation": return character.isPunctuation
    case "isSymbol": return character.isSymbol
    case "isHexDigit": return character.isHexDigit
    case "isASCII": return character.isASCII
    default: return nil
    }
  }

  static func getWholeNumber(_ string: TlaString) throws -> Int? {
    try requireKnownProperties(string)
    return string.text.first?.wholeNumberValue
  }

  /// Swift orders strings by the scalars of their composed form.
  static func isLess(_ left: TlaString, _ right: TlaString) -> Bool {
    left.text.unicodeScalars.lexicographicallyPrecedes(right.text.unicodeScalars)
  }

  private static let cache = SwiftTextCache()
}

extension String {
  fileprivate func leftPadded(to count: Int) -> String {
    String(repeating: "0", count: Swift.max(count - self.count, 0)) + self
  }
}

// The lock guards `known`.
private final class SwiftTextCache: @unchecked Sendable {
  private let lock = NSLock()
  private var known: [TlaString: [Int]] = [:]

  func get(_ string: TlaString) -> [Int]? {
    lock.lock()
    defer { lock.unlock() }
    return known[string]
  }

  func set(_ string: TlaString, _ ends: [Int]) {
    lock.lock()
    defer { lock.unlock() }
    known[string] = ends
  }
}

private func readIndex(_ args: ValueArray, _ name: String) throws -> (TlaString, Int) {
  guard case .string(let text) = args[0], case .number(let index) = args[1] else {
    throw TlaEvaluationError("\(name) takes a string and a number")
  }
  return (text, index)
}

// Immutable after initialization.
nonisolated(unsafe) let swiftTextOperators: [Builtin] = [
  defineOperator("SilTextLess", 2) { args in
    guard case .string(let left) = args[0], case .string(let right) = args[1] else {
      throw TlaEvaluationError("SilTextLess compares two strings")
    }
    return .boolean(SwiftText.isLess(left, right))
  },
  defineOperator("SilTextBytes", 1) { args in
    guard case .string(let text) = args[0] else {
      throw TlaEvaluationError("SilTextBytes takes a string")
    }
    // The model holds a UInt8 in its signed form.
    let bytes = text.text.utf8.map { Value.number(Int(Int8(bitPattern: $0))) }
    return .object(createTuple(ValueArray(bytes)))
  },
  defineOperator("SilTextSize", 1) { args in
    guard case .string(let text) = args[0] else {
      throw TlaEvaluationError("SilTextSize takes a string")
    }
    return .number(text.text.utf8.count)
  },
  defineOperator("SilTextCount", 2) { args in
    let (text, index) = try readIndex(args, "SilTextCount")
    return .number(try SwiftText.countCharacters(text, before: SwiftTextIndex(code: index)))
  },
  defineOperator("SilTextIndex", 2) { args in
    let (text, count) = try readIndex(args, "SilTextIndex")
    return .number(try SwiftText.findIndex(text, after: count).code)
  },
  defineOperator("SilTextAlign", 2) { args in
    let (text, place) = try readIndex(args, "SilTextAlign")
    return .number(SwiftText.alignToScalar(text, place))
  },
  defineOperator("SilTextAt", 2) { args in
    let (text, index) = try readIndex(args, "SilTextAt")
    return .string(
      rankString(try SwiftText.readCharacter(text, SwiftTextIndex(code: index))))
  },
  defineOperator("SilTextPart", 3) { args in
    let (text, from) = try readIndex(args, "SilTextPart")
    guard case .number(let to) = args[2] else {
      throw TlaEvaluationError("SilTextPart takes a string and two numbers")
    }
    return .string(
      rankString(
        try SwiftText.slice(text, SwiftTextIndex(code: from), SwiftTextIndex(code: to))))
  },
  defineOperator("SilTextCase", 2) { args in
    guard case .string(let text) = args[0], case .boolean(let isUpper) = args[1] else {
      throw TlaEvaluationError("SilTextCase takes a string and a Boolean")
    }
    return .string(rankString(try SwiftText.convertCase(text, isUpper: isUpper)))
  },
  defineOperator("SilTextIs", 2) { args in
    guard case .string(let text) = args[0], case .string(let name) = args[1],
      let answer = try SwiftText.hasProperty(text, name.text)
    else { throw TlaEvaluationError("SilTextIs takes a Character and the name of a property") }
    return .boolean(answer)
  },
  defineOperator("SilTextCode", 1) { args in
    guard case .string(let text) = args[0] else {
      throw TlaEvaluationError("SilTextCode takes a Character")
    }
    return .number(text.text.first?.asciiValue.map(Int.init) ?? -1)
  },
  defineOperator("SilTextNumber", 1) { args in
    guard case .string(let text) = args[0] else {
      throw TlaEvaluationError("SilTextNumber takes a Character")
    }
    return .number(try SwiftText.getWholeNumber(text) ?? -1)
  },
]
