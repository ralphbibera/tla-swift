import Foundation

/// A symbolic expression. Comparisons construct formulas rather than evaluating Swift values.
public struct ContractExpression: ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
  ExpressibleByStringLiteral
{
  let text: String
  let references: Set<String>

  /// The TLA+ text of the expression, for other generated modules such as proof modules.
  var tlaText: String { text }

  private init(_ text: String, references: Set<String> = []) {
    self.text = text
    self.references = references
  }

  init(text: String, references: Set<String> = []) {
    self.text = text
    self.references = references
  }

  public init(integerLiteral value: Int32) {
    self.init(value < 0 ? "(\(value))" : String(value))
  }

  public static func integerText(_ value: String) -> Self {
    let text = value.hasPrefix("-") ? "(\(value))" : value
    return Self(text)
  }

  public init(booleanLiteral value: Bool) { self.init(value ? "TRUE" : "FALSE") }
  public init(stringLiteral value: String) { self.init(formatString(TlaString.get(value))) }

  public static func variable(_ name: String) -> Self { Self(name, references: [name]) }

  public static func modelValue(_ name: String) -> Self { Self(name) }

  public static func record(_ fields: [(name: String, value: Self)]) -> Self {
    let text = "[" + fields.map { "\($0.name) |-> \($0.value.text)" }.joined(separator: ", ") + "]"
    return Self(
      text, references: fields.reduce(into: Set<String>()) { $0.formUnion($1.value.references) })
  }

  public static func swiftDivide(_ lhs: Self, _ rhs: Self) -> Self {
    Self(
      "TlaSwiftDiv(\(lhs.text), \(rhs.text))",
      references: lhs.references.union(rhs.references))
  }

  public static func swiftRemainder(_ lhs: Self, _ rhs: Self) -> Self {
    Self(
      "TlaSwiftMod(\(lhs.text), \(rhs.text))",
      references: lhs.references.union(rhs.references))
  }

  public static func bitwiseAnd(_ lhs: Self, _ rhs: Self) -> Self {
    Self(
      "TlaSwiftBitAnd(\(lhs.text), \(rhs.text))",
      references: lhs.references.union(rhs.references))
  }

  public static func bitwiseOr(_ lhs: Self, _ rhs: Self) -> Self {
    Self(
      "TlaSwiftBitOr(\(lhs.text), \(rhs.text))",
      references: lhs.references.union(rhs.references))
  }

  public static func bitwiseXor(_ lhs: Self, _ rhs: Self) -> Self {
    Self(
      "TlaSwiftBitXor(\(lhs.text), \(rhs.text))",
      references: lhs.references.union(rhs.references))
  }

  public static func bitwiseNot(_ value: Self) -> Self {
    Self("TlaSwiftBitNot(\(value.text))", references: value.references)
  }

  public static func bitwiseShiftLeft(_ lhs: Self, _ rhs: Self) -> Self {
    Self(
      "TlaSwiftShiftLeft(\(lhs.text), \(rhs.text))",
      references: lhs.references.union(rhs.references))
  }

  public static func bitwiseShiftRight(_ lhs: Self, _ rhs: Self) -> Self {
    Self(
      "TlaSwiftShiftRight(\(lhs.text), \(rhs.text))",
      references: lhs.references.union(rhs.references))
  }

  public static func tuple(_ elements: [Self]) -> Self {
    let text = "<<" + elements.map(\.text).joined(separator: ", ") + ">>"
    return Self(
      text, references: elements.reduce(into: Set<String>()) { $0.formUnion($1.references) })
  }

  public func field(_ name: String) -> Self {
    if let index = Int(name) {
      return Self("\(text)[\(index + 1)]", references: references)
    }
    return Self("\(text).\(name)", references: references)
  }

  public func subscripted(_ index: Self) -> Self {
    Self("\(text)[\(index.text)]", references: references.union(index.references))
  }

  public func dictionaryRead(_ key: Self) -> Self {
    Self(
      "(IF \(key.text) \\in DOMAIN \(text) THEN \(text)[\(key.text)] ELSE Null)",
      references: references.union(key.references))
  }

  public func forceUnwrap() -> Self {
    Self(
      "(IF \(text) = Null THEN <<>>[1] ELSE \(text))",
      references: references)
  }

  public func subscriptUpdate(_ index: Self, to value: Self) -> Self {
    var key = "TlaSwiftDictKey"
    var suffix = 0
    let rendered = text + value.text + index.text
    while rendered.contains(key) {
      suffix += 1
      key = "TlaSwiftDictKey\(suffix)"
    }
    return Self(
      "([\(key) \\in DOMAIN \(text) \\cup {\(index.text)} |-> IF \(key) = \(index.text) THEN \(value.text) ELSE \(text)[\(key)]])",
      references: references.union(index.references).union(value.references))
  }

  public func dictionaryRemoving(_ key: Self) -> Self {
    var name = "TlaSwiftDictKey"
    var suffix = 0
    let rendered = text + key.text
    while rendered.contains(name) {
      suffix += 1
      name = "TlaSwiftDictKey\(suffix)"
    }
    return Self(
      "([\(name) \\in (DOMAIN \(text) \\ {\(key.text)}) |-> \(text)[\(name)]])",
      references: references.union(key.references))
  }

  public func appending(_ value: Self) -> Self {
    Self("Append(\(text), \(value.text))", references: references.union(value.references))
  }

  public func head() -> Self { Self("Head(\(text))", references: references) }

  public func tail() -> Self {
    Self(
      "(IF Len(\(text)) = 0 THEN <<>>[1] ELSE Tail(\(text)))",
      references: references)
  }

  public func last() -> Self {
    Self("\(text)[Len(\(text))]", references: references)
  }

  public func droppingLast() -> Self {
    Self(
      "(IF Len(\(text)) = 0 THEN <<>>[1] ELSE SubSeq(\(text), 1, Len(\(text)) - 1))",
      references: references)
  }

  static func intRange(lower: Self, upper: Self, inclusive: Bool, indexName: String) -> Self {
    let stop =
      inclusive ? "((\(upper.text)) - (\(lower.text)) + 1)" : "((\(upper.text)) - (\(lower.text)))"
    return Self(
      "[\(indexName) \\in 1..\(stop) |-> (\(lower.text)) + \(indexName) - 1]",
      references: lower.references.union(upper.references))
  }

  public func arrayUpdate(_ index: Self, to value: Self) -> Self {
    let references = references.union(index.references).union(value.references)
    let valid = "((\(index.text) >= 0) /\\ (\(index.text) < Len(\(text))))"
    let updated = "[\(text) EXCEPT ![\(index.text) + 1] = \(value.text)]"
    let failure = "\(text)[(\(index.text) + 1)]"
    return Self("(IF \(valid) THEN \(updated) ELSE \(failure))", references: references)
  }

  public func inserting(_ value: Self) -> Self {
    Self("(\(text) \\cup {\(value.text)})", references: references.union(value.references))
  }

  public func arrayConcatenating(_ value: Self) -> Self {
    Self("(\(text) \\o \(value.text))", references: references.union(value.references))
  }

  public func arrayRemoving(at index: Self) -> Self {
    let references = references.union(index.references)
    let valid = "((\(index.text) >= 0) /\\ (\(index.text) < Len(\(text))))"
    let body =
      "[TlaSwiftRemoveIndex \\in 1..(Len(\(text)) - 1) |-> IF TlaSwiftRemoveIndex <= \(index.text) THEN \(text)[TlaSwiftRemoveIndex] ELSE \(text)[TlaSwiftRemoveIndex + 1]]"
    let failure = "\(text)[(\(index.text) + 1)]"
    return Self("(IF \(valid) THEN \(body) ELSE \(failure))", references: references)
  }

  public func stringLength() -> Self {
    Self("Len(\(text))", references: references)
  }

  public func stringHasPrefix(_ prefix: Self) -> Self {
    let condition =
      "(Len(\(text)) >= Len(\(prefix.text)) /\\ SubSeq(\(text), 1, Len(\(prefix.text))) = \(prefix.text))"
    return Self(condition, references: references.union(prefix.references))
  }

  public func stringHasSuffix(_ suffix: Self) -> Self {
    let condition =
      "(Len(\(text)) >= Len(\(suffix.text)) /\\ SubSeq(\(text), Len(\(text)) - Len(\(suffix.text)) + 1, Len(\(text))) = \(suffix.text))"
    return Self(condition, references: references.union(suffix.references))
  }

  public func stringConcatenating(_ value: Self) -> Self {
    Self("(\(text) \\o \(value.text))", references: references.union(value.references))
  }

  public func stringValue() -> Self {
    Self("ToString(\(text))", references: references)
  }

  public func arrayInserting(_ value: Self, at index: Self) -> Self {
    let references = references.union(index.references).union(value.references)
    let count = "Len(\(text))"
    let valid = "((\(index.text) >= 0) /\\ (\(index.text) <= \(count)))"
    let body =
      "[TlaSwiftInsertIndex \\in 1..(\(count) + 1) |-> IF TlaSwiftInsertIndex < (\(index.text) + 1) THEN \(text)[TlaSwiftInsertIndex] ELSE IF TlaSwiftInsertIndex = (\(index.text) + 1) THEN \(value.text) ELSE \(text)[TlaSwiftInsertIndex - 1]]"
    let failure = "\(text)[(\(index.text) + 1)]"
    return Self("(IF \(valid) THEN \(body) ELSE \(failure))", references: references)
  }

  public func removing(_ value: Self) -> Self {
    Self("(\(text) \\ {\(value.text)})", references: references.union(value.references))
  }

  public func containsElement(_ value: Self) -> Self {
    Self(
      "(\\E i \\in DOMAIN \(text) : \(text)[i] = \(value.text))",
      references: references.union(value.references))
  }

  public func containsMember(_ value: Self) -> Self {
    Self(
      "(\(value.text) \\in \(text))", references: references.union(value.references))
  }

  public func arrayCount() -> Self { Self("Len(\(text))", references: references) }

  public func setCount() -> Self { Self("Cardinality(\(text))", references: references) }

  public func dictionaryCount() -> Self {
    Self("Cardinality(DOMAIN \(text))", references: references)
  }

  public func dictionaryKeys() -> Self {
    Self("(DOMAIN \(text))", references: references)
  }

  public func dictionaryValues() -> Self {
    Self(
      "{\(text)[TlaSwiftValueKey] : TlaSwiftValueKey \\in DOMAIN \(text)}",
      references: references)
  }

  public func arraySlice(lower: Self, upper: Self, inclusive: Bool) -> Self {
    let stop = inclusive ? upper + 1 : upper
    return Self(
      "SubSeq(\(text), \(lower.text) + 1, \(stop.text))",
      references: references.union(lower.references).union(upper.references))
  }

  public func arrayPrefix(_ length: Self) -> Self {
    let count = "Len(\(text))"
    return Self(
      "(IF \(length.text) < 0 THEN <<>>[1] ELSE SubSeq(\(text), 1, IF \(length.text) < \(count) THEN \(length.text) ELSE \(count)))",
      references: references.union(length.references))
  }

  public func arraySuffix(_ length: Self) -> Self {
    let count = "Len(\(text))"
    return Self(
      "(IF \(length.text) < 0 THEN <<>>[1] ELSE SubSeq(\(text), IF \(length.text) < \(count) THEN \(count) - \(length.text) + 1 ELSE 1, \(count)))",
      references: references.union(length.references))
  }

  public func arrayDropFirst(_ length: Self) -> Self {
    let count = "Len(\(text))"
    return Self(
      "(IF \(length.text) < 0 THEN <<>>[1] ELSE IF \(length.text) >= \(count) THEN <<>> ELSE SubSeq(\(text), \(length.text) + 1, \(count)))",
      references: references.union(length.references))
  }

  public func arrayDropLastCount(_ length: Self) -> Self {
    let count = "Len(\(text))"
    return Self(
      "(IF \(length.text) < 0 THEN <<>>[1] ELSE IF \(length.text) >= \(count) THEN <<>> ELSE SubSeq(\(text), 1, \(count) - \(length.text)))",
      references: references.union(length.references))
  }

  public func setUnion(_ other: Self) -> Self {
    Self("(\(text) \\cup \(other.text))", references: references.union(other.references))
  }

  public func setIntersection(_ other: Self) -> Self {
    Self("(\(text) \\cap \(other.text))", references: references.union(other.references))
  }

  public func setSubtracting(_ other: Self) -> Self {
    Self("(\(text) \\ \(other.text))", references: references.union(other.references))
  }

  public func isSubset(_ other: Self) -> Self {
    Self("(\(text) \\subseteq \(other.text))", references: references.union(other.references))
  }

  public static func array(_ elements: [Self]) -> Self {
    let text = "<<" + elements.map(\.text).joined(separator: ", ") + ">>"
    return Self(
      text, references: elements.reduce(into: Set<String>()) { $0.formUnion($1.references) })
  }

  public static func set(_ elements: [Self]) -> Self {
    let text = "{" + elements.map(\.text).joined(separator: ", ") + "}"
    return Self(
      text, references: elements.reduce(into: Set<String>()) { $0.formUnion($1.references) })
  }

  public static func dictionary(_ pairs: [(key: Self, value: Self)]) -> Self {
    guard let first = pairs.first else {
      return Self("[dictionaryKey \\in {} |-> dictionaryKey]", references: [])
    }
    let keys = pairs.map(\.key)
    let keySet = "{" + keys.map(\.text).joined(separator: ", ") + "}"
    var body = first.value.text
    for pair in pairs.dropFirst().reversed() {
      body = "IF dictionaryKey = \(pair.key.text) THEN \(pair.value.text) ELSE \(body)"
    }
    let text =
      "[dictionaryKey \\in \(keySet) |-> IF dictionaryKey = \(first.key.text) THEN \(first.value.text) ELSE \(body)]"
    let references = pairs.reduce(into: Set<String>()) {
      $0.formUnion($1.key.references)
      $0.formUnion($1.value.references)
    }
    return Self(text, references: references)
  }

  public func update(path: [String], to value: Self) -> Self {
    let target = path.map { segment in
      if let index = Int(segment) { return "[\(index + 1)]" }
      return ".\(segment)"
    }.joined()
    return Self(
      "[\(text) EXCEPT !\(target) = \(value.text)]",
      references: references.union(value.references))
  }

  public func mapUpdate(_ key: Self, path: [String], to value: Self) -> Self {
    let target = path.map { segment in
      if let index = Int(segment) { return "[\(index + 1)]" }
      return ".\(segment)"
    }.joined()
    return Self(
      "[\(text) EXCEPT ![\(key.text)]\(target) = \(value.text)]",
      references: references.union(key.references).union(value.references))
  }

  public func mapAdd(_ key: Self, _ value: Self) -> Self {
    Self(
      "(\(text) @@ (\(key.text) :> \(value.text)))",
      references: references.union(key.references).union(value.references))
  }

  private func binary(_ op: String, _ rhs: Self) -> Self {
    Self("(\(text) \(op) \(rhs.text))", references: references.union(rhs.references))
  }

  public static func + (lhs: Self, rhs: Self) -> Self { lhs.binary("+", rhs) }
  public static func - (lhs: Self, rhs: Self) -> Self { lhs.binary("-", rhs) }
  public static func * (lhs: Self, rhs: Self) -> Self { lhs.binary("*", rhs) }
  public static func / (lhs: Self, rhs: Self) -> Self { lhs.binary("\\div", rhs) }
  public static func % (lhs: Self, rhs: Self) -> Self { lhs.binary("%", rhs) }
  public static func == (lhs: Self, rhs: Self) -> Self { lhs.binary("=", rhs) }
  public static func != (lhs: Self, rhs: Self) -> Self { lhs.binary("/=", rhs) }
  public static func < (lhs: Self, rhs: Self) -> Self { lhs.binary("<", rhs) }
  public static func > (lhs: Self, rhs: Self) -> Self { lhs.binary(">", rhs) }
  public static func <= (lhs: Self, rhs: Self) -> Self { lhs.binary("<=", rhs) }
  public static func >= (lhs: Self, rhs: Self) -> Self { lhs.binary(">=", rhs) }
  public static func && (lhs: Self, rhs: Self) -> Self { lhs.binary("/\\", rhs) }
  public static func || (lhs: Self, rhs: Self) -> Self { lhs.binary("\\/", rhs) }
  public static prefix func ! (value: Self) -> Self {
    Self("(~\(value.text))", references: value.references)
  }

  public func implies(_ consequence: Self) -> Self { binary("=>", consequence) }

  public func isIn(_ set: String) -> Self { Self("(\(text) \\in \(set))", references: references) }

  static func setConversion(_ base: Self, kind: SwiftSourceCollectionKind) -> Self {
    switch kind {
    case .set:
      return base
    case .array:
      return Self(
        "{\(base.text)[TlaSwiftSetIdx] : TlaSwiftSetIdx \\in DOMAIN \(base.text)}",
        references: base.references)
    case .dictionary:
      return Self(
        "{\(base.text)[TlaSwiftSetKey] : TlaSwiftSetKey \\in DOMAIN \(base.text)}",
        references: base.references)
    }
  }

  private static func substituteIdentifier(
    _ text: String, _ name: String, with replacement: String
  ) -> String {
    var result = ""
    var current = ""
    func isIdentifierCharacter(_ character: Character) -> Bool {
      character.isLetter || character.isNumber || character == "_" || character == "$"
    }
    for character in text {
      if isIdentifierCharacter(character) {
        current.append(character)
      } else {
        if !current.isEmpty {
          result += current == name ? replacement : current
          current = ""
        }
        result.append(character)
      }
    }
    if !current.isEmpty {
      result += current == name ? replacement : current
    }
    return result
  }

  static func closureOperation(
    _ operation: SwiftSourceClosureOperation, base: Self, initial: Self?,
    kind: SwiftSourceCollectionKind, parameters: [String], body: Self
  ) -> Self {
    let baseText = base.text
    let bodyText = body.text
    let keys = parameters
    func key(_ index: Int, fallback: String) -> String {
      index < keys.count ? keys[index] : fallback
    }
    let text: String
    switch kind {
    case .array:
      let p = key(0, fallback: "TlaSwiftClosureX")
      switch operation {
      case .map:
        let elementBody = Self.substituteIdentifier(
          bodyText, p, with: "\(baseText)[\(p)]")
        text = "[\(p) \\in DOMAIN \(baseText) |-> \(elementBody)]"
      case .filter:
        text = "SelectSeq(\(baseText), LAMBDA \(p): \(bodyText))"
      case .contains:
        text =
          "(\\E \(p) \\in {\(baseText)[TlaSwiftIdx] : TlaSwiftIdx \\in DOMAIN \(baseText)} : \(bodyText))"
      case .allSatisfy:
        text =
          "(\\A \(p) \\in {\(baseText)[TlaSwiftIdx] : TlaSwiftIdx \\in DOMAIN \(baseText)} : \(bodyText))"
      case .first:
        let index = "TlaSwiftFirstIdx"
        let other = "TlaSwiftFirstIdxOther"
        let matchIndex = Self.substituteIdentifier(
          bodyText, p, with: "\(baseText)[\(index)]")
        let matchOther = Self.substituteIdentifier(
          bodyText, p, with: "\(baseText)[\(other)]")
        let exists = "(\\E \(index) \\in DOMAIN \(baseText) : \(matchIndex))"
        text =
          "(IF \(exists) THEN \(baseText)[CHOOSE \(index) \\in DOMAIN \(baseText) : (\(matchIndex)) /\\ (\\A \(other) \\in DOMAIN \(baseText) : (\(matchOther)) => \(index) <= \(other))] ELSE Null)"
      case .firstIndex:
        let index = "TlaSwiftFirstIndex"
        let other = "TlaSwiftFirstIndexOther"
        let matchIndex = Self.substituteIdentifier(
          bodyText, p, with: "\(baseText)[\(index)]")
        let matchOther = Self.substituteIdentifier(
          bodyText, p, with: "\(baseText)[\(other)]")
        let exists = "(\\E \(index) \\in DOMAIN \(baseText) : \(matchIndex))"
        text =
          "(IF \(exists) THEN (CHOOSE \(index) \\in DOMAIN \(baseText) : (\(matchIndex)) /\\ (\\A \(other) \\in DOMAIN \(baseText) : (\(matchOther)) => \(index) <= \(other))) - 1 ELSE Null)"
      case .count:
        text = "Len(SelectSeq(\(baseText), LAMBDA \(p): \(bodyText)))"
      case .min, .max:
        let first = key(0, fallback: "TlaSwiftA")
        let second = key(1, fallback: "TlaSwiftB")
        let elements = "{\(baseText)[TlaSwiftIdx] : TlaSwiftIdx \\in DOMAIN \(baseText)}"
        if operation == .min {
          text =
            "(IF DOMAIN \(baseText) = {} THEN Null ELSE CHOOSE \(second) \\in \(elements) : (\\A \(first) \\in \(elements) : ~(\(bodyText))))"
        } else {
          text =
            "(IF DOMAIN \(baseText) = {} THEN Null ELSE CHOOSE \(first) \\in \(elements) : (\\A \(second) \\in \(elements) : ~(\(bodyText))))"
        }
      case .reduce:
        let acc = key(0, fallback: "TlaSwiftAcc")
        let element = key(1, fallback: "TlaSwiftElement")
        text =
          "_TlaSwift_FoldSeq(LAMBDA \(element), \(acc): \(bodyText), \(initial?.text ?? "0"), \(baseText))"
      case .sorted:
        let lhs = key(0, fallback: "TlaSwiftA")
        let rhs = key(1, fallback: "TlaSwiftB")
        text = "SortSeq(\(baseText), LAMBDA \(lhs), \(rhs): \(bodyText))"
      }
    case .set:
      let p = key(0, fallback: "TlaSwiftClosureX")
      switch operation {
      case .map:
        let seqName = "\(p)_seq"
        let idxName = "\(p)_idx"
        let elementBody = Self.substituteIdentifier(
          bodyText, p, with: "\(seqName)[\(idxName)]")
        text =
          "(LET \(seqName) == _TlaSwift_SetToSeq(\(baseText)) IN [\(idxName) \\in DOMAIN \(seqName) |-> \(elementBody)])"
      case .filter:
        text = "{\(p) \\in \(baseText) : \(bodyText)}"
      case .contains:
        text = "(\\E \(p) \\in \(baseText) : \(bodyText))"
      case .allSatisfy:
        text = "(\\A \(p) \\in \(baseText) : \(bodyText))"
      case .first:
        text =
          "(IF (\\E \(p) \\in \(baseText) : \(bodyText)) THEN CHOOSE \(p) \\in \(baseText) : \(bodyText) ELSE Null)"
      case .firstIndex:
        text = "Null"
      case .count:
        text = "Cardinality({\(p) \\in \(baseText) : \(bodyText)})"
      case .min, .max:
        let first = key(0, fallback: "TlaSwiftA")
        let second = key(1, fallback: "TlaSwiftB")
        if operation == .min {
          text =
            "(IF \(baseText) = {} THEN Null ELSE CHOOSE \(second) \\in \(baseText) : (\\A \(first) \\in \(baseText) : ~(\(bodyText))))"
        } else {
          text =
            "(IF \(baseText) = {} THEN Null ELSE CHOOSE \(first) \\in \(baseText) : (\\A \(second) \\in \(baseText) : ~(\(bodyText))))"
        }
      case .reduce:
        let acc = key(0, fallback: "TlaSwiftAcc")
        let element = key(1, fallback: "TlaSwiftElement")
        text =
          "_TlaSwift_FoldSet(LAMBDA \(element), \(acc): \(bodyText), \(initial?.text ?? "0"), \(baseText))"
      case .sorted:
        let lhs = key(0, fallback: "TlaSwiftA")
        let rhs = key(1, fallback: "TlaSwiftB")
        text = "_TlaSwift_SetToSortSeq(\(baseText), LAMBDA \(lhs), \(rhs): \(bodyText))"
      }
    case .dictionary:
      let k = key(0, fallback: "TlaSwiftKey")
      switch operation {
      case .map:
        text = "[\(k) \\in DOMAIN \(baseText) |-> \(bodyText)]"
      case .filter:
        text =
          "[\(k) \\in {\(k) \\in DOMAIN \(baseText) : \(bodyText)} |-> \(baseText)[\(k)]]"
      case .contains:
        text = "(\\E \(k) \\in DOMAIN \(baseText) : \(bodyText))"
      case .allSatisfy:
        text = "(\\A \(k) \\in DOMAIN \(baseText) : \(bodyText))"
      case .first:
        text =
          "(IF (\\E \(k) \\in DOMAIN \(baseText) : \(bodyText)) THEN LET \(k) == CHOOSE \(k) \\in DOMAIN \(baseText) : \(bodyText) IN <<\(k), \(baseText)[\(k)]>> ELSE Null)"
      case .firstIndex:
        text = "Null"
      case .count:
        text = "Cardinality({\(k) \\in DOMAIN \(baseText) : \(bodyText)})"
      case .min, .max:
        let first = key(0, fallback: "TlaSwiftA")
        let second = key(1, fallback: "TlaSwiftB")
        let elements =
          "{<<TlaSwiftKey, \(baseText)[TlaSwiftKey]>> : TlaSwiftKey \\in DOMAIN \(baseText)}"
        if operation == .min {
          text =
            "(IF DOMAIN \(baseText) = {} THEN Null ELSE CHOOSE \(second) \\in \(elements) : (\\A \(first) \\in \(elements) : ~(\(bodyText))))"
        } else {
          text =
            "(IF DOMAIN \(baseText) = {} THEN Null ELSE CHOOSE \(first) \\in \(elements) : (\\A \(second) \\in \(elements) : ~(\(bodyText))))"
        }
      case .reduce:
        let acc = key(0, fallback: "TlaSwiftAcc")
        let element = key(1, fallback: "TlaSwiftElement")
        text =
          "_TlaSwift_FoldSet(LAMBDA \(element), \(acc): \(bodyText), \(initial?.text ?? "0"), {<<TlaSwiftKey, \(baseText)[TlaSwiftKey]>> : TlaSwiftKey \\in DOMAIN \(baseText)})"
      case .sorted:
        let lhs = key(0, fallback: "TlaSwiftA")
        let rhs = key(1, fallback: "TlaSwiftB")
        text =
          "_TlaSwift_SetToSortSeq({<<TlaSwiftKey, \(baseText)[TlaSwiftKey]>> : TlaSwiftKey \\in DOMAIN \(baseText)}, LAMBDA \(lhs), \(rhs): \(bodyText))"
      }
    }
    let refs = base.references.union(initial?.references ?? []).union(body.references)
      .subtracting(Set(parameters))
    return Self(text, references: refs)
  }

  public func choose(then yes: Self, else no: Self) -> Self {
    Self(
      "(IF \(text) THEN \(yes.text) ELSE \(no.text))",
      references: references.union(yes.references).union(no.references))
  }
}

/// An exported function that was left out because a parameter type has no finite value list.
public struct ContractSkippedFunction: Equatable {
  public let name: String
  public let reason: String

  public init(_ name: String, reason: String) {
    self.name = name
    self.reason = reason
  }
}

/// A formal action parameter and the finite set of values it ranges over.
public struct ContractActionParameter {
  public let name: String
  public let domain: String

  public init(_ name: String, domain: String) {
    self.name = name
    self.domain = domain
  }
}

/// A guarded simultaneous assignment. Omitted variables retain their previous values.
public struct ContractAction {
  public let name: String
  public let parameters: [ContractActionParameter]
  public let condition: ContractExpression
  public let updates: [String: ContractExpression]

  public init(
    _ name: String, parameters: [ContractActionParameter] = [],
    when condition: ContractExpression = true, updates: [String: ContractExpression]
  ) {
    self.name = name
    self.parameters = parameters
    self.condition = condition
    self.updates = updates
  }
}

public enum ContractError: Error, Equatable {
  case missingVariables
  case missingActions
  case invalidName(String)
  case duplicateName(String)
  case unknownVariable(String)
  case unknownAction(String)
  case nonconstantInitialValue(String)
}

public enum ContractTemporalOperator: Equatable {
  case eventually
  case alwaysEventually
  case eventuallyAlways

  var prefix: String {
    switch self {
    case .eventually: return "<>"
    case .alwaysEventually: return "[]<>"
    case .eventuallyAlways: return "<>[]"
    }
  }
}

public enum ContractProperty {
  case temporal(name: String, temporal: ContractTemporalOperator, condition: ContractExpression)
  case leadsTo(name: String, cause: ContractExpression, effect: ContractExpression)
  case action(name: String, condition: ContractExpression)
  case quantified(
    name: String, parameters: [String], domains: [String], body: ContractExpression)

  public var name: String {
    switch self {
    case .temporal(let name, _, _), .leadsTo(let name, _, _), .action(let name, _),
      .quantified(let name, _, _, _):
      return name
    }
  }
}

public enum ContractFairnessKind: Equatable {
  case weak
  case strong
}

public struct ContractView {
  public let name: String
  public let condition: ContractExpression

  public init(_ name: String, condition: ContractExpression) {
    self.name = name
    self.condition = condition
  }
}

public struct ContractRefinement {
  public let name: String
  public let instanceName: String
  public let mapName: String
  public let moduleName: String
  public let variables: [String]
  public let spec: String?
  public let initName: String
  public let nextName: String
  public let mapping: [String: ContractExpression]

  public init(
    name: String, instanceName: String, mapName: String, moduleName: String,
    variables: [String], spec: String?, initName: String, nextName: String,
    mapping: [String: ContractExpression]
  ) {
    self.name = name
    self.instanceName = instanceName
    self.mapName = mapName
    self.moduleName = moduleName
    self.variables = variables
    self.spec = spec
    self.initName = initName
    self.nextName = nextName
    self.mapping = mapping
  }
}

public struct ContractFairness {
  public let action: String
  public let kind: ContractFairnessKind

  public init(_ action: String, kind: ContractFairnessKind = .weak) {
    self.action = action
    self.kind = kind
  }
}

/// A generated reference-model canonicalizer that renumbers reachable instances.
public struct ContractReferenceModel {
  public let variables: [String]
  public let preamble: [String]

  public init(variables: [String], preamble: [String]) {
    self.variables = variables
    self.preamble = preamble
  }
}

/// A finite-state model whose initial assignments declare its state variables.
public struct Contract {
  public let name: String
  public let initial: [String: ContractExpression]
  public let initialDomains: [String: String]
  public let actions: [ContractAction]
  public let invariants: [String: ContractExpression]
  public let constraints: [String: ContractExpression]
  public let actionConstraints: [String: ContractExpression]
  public let properties: [ContractProperty]
  public let fairness: [ContractFairness]
  public let view: ContractView?
  public let symmetricSets: [[String]]
  public let refinements: [ContractRefinement]
  public let externalModules: [String: String]
  public let configExtras: [String]
  public let classLimitNames: [String]
  public let modelValues: [String]
  public let skippedFunctions: [ContractSkippedFunction]
  public let exportedFunctionCount: Int
  public internal(set) var notes: [String]
  public let checks: [ContractCheck]
  public let definitions: [String]
  public var checksDeadlock: Bool
  public let referenceModel: ContractReferenceModel?
  var referenceTrace: SwiftReferenceTrace?
  var swiftAsyncTrace: SwiftAsyncTrace?

  public init(
    name: String, initial: [String: ContractExpression], initialDomains: [String: String] = [:],
    actions: [ContractAction], invariants: [String: ContractExpression] = [:],
    constraints: [String: ContractExpression] = [:],
    actionConstraints: [String: ContractExpression] = [:],
    properties: [ContractProperty] = [], fairness: [ContractFairness] = [],
    view: ContractView? = nil, symmetricSets: [[String]] = [],
    refinements: [ContractRefinement] = [], externalModules: [String: String] = [:],
    configExtras: [String] = [], classLimitNames: [String] = [], modelValues: [String] = [],
    skippedFunctions: [ContractSkippedFunction] = [], exportedFunctionCount: Int = 0,
    notes: [String] = [], checks: [ContractCheck] = [], definitions: [String] = [],
    checksDeadlock: Bool = true, referenceModel: ContractReferenceModel? = nil
  ) {
    self.name = name
    self.initial = initial
    self.initialDomains = initialDomains
    self.actions = actions
    self.invariants = invariants
    self.constraints = constraints
    self.actionConstraints = actionConstraints
    self.properties = properties
    self.fairness = fairness
    self.view = view
    self.symmetricSets = symmetricSets
    self.refinements = refinements
    self.externalModules = externalModules
    self.configExtras = configExtras
    self.classLimitNames = classLimitNames
    self.modelValues = modelValues
    self.skippedFunctions = skippedFunctions
    self.exportedFunctionCount = exportedFunctionCount
    self.notes = notes
    self.checks = checks
    self.definitions = definitions
    self.checksDeadlock = checksDeadlock
    self.referenceModel = referenceModel
  }

  private static let reserved: Set<String> = [
    "ASSUME", "ASSUMPTION", "AXIOM", "CASE", "CHOOSE", "CONSTANT", "CONSTANTS", "ELSE", "EXCEPT",
    "EXTENDS", "IF", "IN", "INSTANCE", "LET", "LOCAL", "MODULE", "OTHER", "THEN", "THEOREM",
    "LEMMA", "PROPOSITION", "COROLLARY", "VARIABLE", "VARIABLES", "WITH", "DOMAIN", "ENABLED",
    "SUBSET", "UNCHANGED", "UNION", "BY", "HAVE", "HIDE", "LAMBDA", "NEW", "OBVIOUS", "OMITTED",
    "PICK", "PROOF", "PROVE", "QED", "RECURSIVE", "STATE", "SUFFICES", "TAKE", "TEMPORAL", "USE",
    "WITNESS", "ACTION", "DEFINE", "ONLY", "DEF", "DEFS", "TRUE", "FALSE", "BOOLEAN", "STRING",
    "Nat", "Int", "Naturals", "Integers", "Init", "Next", "INIT", "NEXT", "SPECIFICATION",
    "INVARIANT", "INVARIANTS", "PROPERTY", "PROPERTIES", "CONSTRAINT", "CONSTRAINTS",
    "ACTION_CONSTRAINT", "ACTION_CONSTRAINTS", "POSTCONDITION", "POSTCONDITIONS", "POSSIBLE",
    "VIEW", "SYMMETRY", "ALIAS", "PERIODIC", "RL_REWARD", "CHECK_DEADLOCK",
  ]

  /// Generates a TLA+ module and its matching TLC configuration without writing files.
  public func translate() throws -> (module: String, config: String) {
    guard !initial.isEmpty || !initialDomains.isEmpty else { throw ContractError.missingVariables }
    guard !actions.isEmpty else { throw ContractError.missingActions }
    let variables = Set(initial.keys).union(initialDomains.keys).sorted()
    let checks = invariants.keys.sorted()
    let constraintNames = constraints.keys.sorted()
    let actionConstraintNames = actionConstraints.keys.sorted()
    let actionNames = Set(actions.map(\.name))
    var declared = Set<String>()
    var identifiers = variables
    identifiers += actions.map(\.name)
    identifiers += checks
    identifiers += constraintNames
    identifiers += actionConstraintNames
    identifiers += properties.map(\.name)
    identifiers += self.checks.map(\.name)
    if let view { identifiers.append(view.name) }
    identifiers += refinements.map(\.name)
    if !symmetricSets.isEmpty { identifiers.append("SymmetricPerms") }
    identifiers += modelValues
    for id in identifiers {
      guard id.first?.isLetter == true,
        id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "$") }),
        !Self.reserved.contains(id)
      else { throw ContractError.invalidName(id) }
      guard declared.insert(id).inserted else { throw ContractError.duplicateName(id) }
    }
    for fairness in fairness where !actionNames.contains(fairness.action) {
      throw ContractError.unknownAction(fairness.action)
    }
    func render(_ expression: ContractExpression, allowing parameters: Set<String> = [])
      throws -> String
    {
      let references = Set(
        expression.references.map { reference in
          reference.hasSuffix("'") ? String(reference.dropLast()) : reference
        })
      let allowed = Set(variables).union(modelValues)
      if let unknown = references.subtracting(allowed).subtracting(parameters).min() {
        throw ContractError.unknownVariable(unknown)
      }
      return expression.text
    }
    func quantifiedCall(_ action: ContractAction) -> String {
      guard !action.parameters.isEmpty else { return action.name }
      let bounds: [String] = action.parameters.map { (parameter: ContractActionParameter) in
        "\(parameter.name) \\in \(parameter.domain)"
      }
      let args: String = action.parameters.map(\.name).joined(separator: ", ")
      return "\\E " + bounds.joined(separator: ", ") + " : \(action.name)(\(args))"
    }
    let domainAssignments: [String] = variables.compactMap { (key: String) -> String? in
      guard let domain = initialDomains[key] else { return nil }
      return "\(key) \\in \(domain)"
    }
    var assignments: [String] = domainAssignments
    for key in variables where initialDomains[key] == nil {
      guard let value = initial[key] else {
        throw ContractError.nonconstantInitialValue(key)
      }
      guard value.references.subtracting(modelValues).subtracting(variables).isEmpty else {
        throw ContractError.nonconstantInitialValue(key)
      }
      assignments.append("\(key) = \(value.text)")
    }
    let and = " /\\ "
    let extensions = ["Integers", "Sequences", "FiniteSets", "TLC"]
    var header = "---- MODULE \(name) ----\nEXTENDS " + extensions.joined(separator: ", ")
    if !modelValues.isEmpty {
      header += "\nCONSTANTS " + modelValues.joined(separator: ", ")
    }
    var sections: [String] = [
      header,
      "VARIABLES " + variables.joined(separator: ", "),
      "Init == " + assignments.joined(separator: and),
    ]
    var stepNames: [String: String] = [:]
    sections.append(
      """
      TlaSwiftDiv(TlaSwiftArgA, TlaSwiftArgB) ==
        IF TlaSwiftArgB = 0 THEN TlaSwiftArgA \\div TlaSwiftArgB
        ELSE IF ((TlaSwiftArgA < 0) /= (TlaSwiftArgB < 0)) /\\ ((TlaSwiftArgA \\div TlaSwiftArgB) * TlaSwiftArgB /= TlaSwiftArgA) THEN (TlaSwiftArgA \\div TlaSwiftArgB) + 1
        ELSE TlaSwiftArgA \\div TlaSwiftArgB
      """)
    sections.append(
      "TlaSwiftMod(TlaSwiftArgA, TlaSwiftArgB) == TlaSwiftArgA - TlaSwiftDiv(TlaSwiftArgA, TlaSwiftArgB) * TlaSwiftArgB"
    )
    sections.append(
      """
      RECURSIVE TlaSwiftBitAnd(_, _)
      TlaSwiftBitAnd(TlaSwiftArgA, TlaSwiftArgB) ==
        IF TlaSwiftArgA = 0 \\/ TlaSwiftArgB = 0 THEN 0
        ELSE IF TlaSwiftArgA = -1 THEN TlaSwiftArgB
        ELSE IF TlaSwiftArgB = -1 THEN TlaSwiftArgA
        ELSE LET TlaSwiftArgQA == TlaSwiftArgA \\div 2  TlaSwiftArgRA == TlaSwiftArgA - 2 * TlaSwiftArgQA  TlaSwiftArgQB == TlaSwiftArgB \\div 2  TlaSwiftArgRB == TlaSwiftArgB - 2 * TlaSwiftArgQB
             IN 2 * TlaSwiftBitAnd(TlaSwiftArgQA, TlaSwiftArgQB) + IF TlaSwiftArgRA = 1 /\\ TlaSwiftArgRB = 1 THEN 1 ELSE 0
      RECURSIVE TlaSwiftBitOr(_, _)
      TlaSwiftBitOr(TlaSwiftArgA, TlaSwiftArgB) ==
        IF TlaSwiftArgA = -1 \\/ TlaSwiftArgB = -1 THEN -1
        ELSE IF TlaSwiftArgA = 0 THEN TlaSwiftArgB
        ELSE IF TlaSwiftArgB = 0 THEN TlaSwiftArgA
        ELSE LET TlaSwiftArgQA == TlaSwiftArgA \\div 2  TlaSwiftArgRA == TlaSwiftArgA - 2 * TlaSwiftArgQA  TlaSwiftArgQB == TlaSwiftArgB \\div 2  TlaSwiftArgRB == TlaSwiftArgB - 2 * TlaSwiftArgQB
             IN 2 * TlaSwiftBitOr(TlaSwiftArgQA, TlaSwiftArgQB) + IF TlaSwiftArgRA = 1 \\/ TlaSwiftArgRB = 1 THEN 1 ELSE 0
      RECURSIVE TlaSwiftBitXor(_, _)
      TlaSwiftBitXor(TlaSwiftArgA, TlaSwiftArgB) ==
        IF TlaSwiftArgA = -1 THEN (-TlaSwiftArgB) - 1
        ELSE IF TlaSwiftArgB = -1 THEN (-TlaSwiftArgA) - 1
        ELSE IF TlaSwiftArgA = 0 THEN TlaSwiftArgB
        ELSE IF TlaSwiftArgB = 0 THEN TlaSwiftArgA
        ELSE LET TlaSwiftArgQA == TlaSwiftArgA \\div 2  TlaSwiftArgRA == TlaSwiftArgA - 2 * TlaSwiftArgQA  TlaSwiftArgQB == TlaSwiftArgB \\div 2  TlaSwiftArgRB == TlaSwiftArgB - 2 * TlaSwiftArgQB
             IN 2 * TlaSwiftBitXor(TlaSwiftArgQA, TlaSwiftArgQB) + IF TlaSwiftArgRA /= TlaSwiftArgRB THEN 1 ELSE 0
      TlaSwiftBitNot(TlaSwiftArgA) == (-TlaSwiftArgA) - 1
      RECURSIVE TlaSwiftShiftLeft(_, _), TlaSwiftShiftRight(_, _)
      TlaSwiftShiftLeft(TlaSwiftArgA, TlaSwiftArgN) == IF TlaSwiftArgN < 0 THEN TlaSwiftShiftRight(TlaSwiftArgA, -TlaSwiftArgN) ELSE TlaSwiftArgA * (2^TlaSwiftArgN)
      TlaSwiftShiftRight(TlaSwiftArgA, TlaSwiftArgN) == IF TlaSwiftArgN < 0 THEN TlaSwiftShiftLeft(TlaSwiftArgA, -TlaSwiftArgN) ELSE TlaSwiftArgA \\div (2^TlaSwiftArgN)
      _TlaSwiftKeep(TlaSwiftArgA) == (TlaSwiftArgA = TlaSwiftArgA)
      """)
    sections.append(
      """
      _TlaSwift_FoldSeq(_TlaSwiftOp(_, _), _TlaSwiftBase, _TlaSwiftSeq) ==
        LET _TlaSwiftIter[_TlaSwiftI \\in 0..Len(_TlaSwiftSeq)] ==
              IF _TlaSwiftI = 0 THEN _TlaSwiftBase
              ELSE _TlaSwiftOp(_TlaSwiftSeq[_TlaSwiftI], _TlaSwiftIter[_TlaSwiftI - 1])
        IN _TlaSwiftIter[Len(_TlaSwiftSeq)]
      _TlaSwift_FoldSet(_TlaSwiftOp(_, _), _TlaSwiftBase, _TlaSwiftSet) ==
        LET _TlaSwiftIter[_TlaSwiftSubset \\in SUBSET _TlaSwiftSet] ==
              IF _TlaSwiftSubset = {} THEN _TlaSwiftBase
              ELSE LET _TlaSwiftX == CHOOSE _TlaSwiftX \\in _TlaSwiftSubset : TRUE
                   IN _TlaSwiftOp(_TlaSwiftX, _TlaSwiftIter[_TlaSwiftSubset \\ {_TlaSwiftX}])
        IN _TlaSwiftIter[_TlaSwiftSet]
      _TlaSwift_SetToSeq(_TlaSwiftSet) ==
        CHOOSE _TlaSwiftMap \\in [1..Cardinality(_TlaSwiftSet) -> _TlaSwiftSet] :
          \\A _TlaSwiftI, _TlaSwiftJ \\in DOMAIN _TlaSwiftMap :
            _TlaSwiftMap[_TlaSwiftI] = _TlaSwiftMap[_TlaSwiftJ] => _TlaSwiftI = _TlaSwiftJ
      _TlaSwift_SetToSortSeq(_TlaSwiftSet, _TlaSwiftOp(_, _)) ==
        SortSeq(_TlaSwift_SetToSeq(_TlaSwiftSet), _TlaSwiftOp)
      """)
    sections.append(contentsOf: definitions)
    if let referenceModel {
      sections.append(contentsOf: referenceModel.preamble)
    }
    for action in actions {
      if let unknown = Set(action.updates.keys).subtracting(variables).min() {
        throw ContractError.unknownVariable(unknown)
      }
      var parameterNames = Set<String>()
      for parameter in action.parameters {
        guard parameter.name.first?.isLetter == true,
          parameter.name.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "$")
          }),
          !Self.reserved.contains(parameter.name)
        else { throw ContractError.invalidName(parameter.name) }
        guard parameterNames.insert(parameter.name).inserted,
          !declared.contains(parameter.name)
        else { throw ContractError.duplicateName(parameter.name) }
      }
      var terms = [try render(action.condition, allowing: parameterNames)]
      if let referenceModel {
        var rawDefinitions: [String] = []
        for key in referenceModel.variables {
          let raw = action.updates[key] ?? ContractExpression.variable(key)
          rawDefinitions.append(
            "TlaSwiftRaw_\(key) == \(try render(raw, allowing: parameterNames))")
        }
        let arguments = referenceModel.variables.map { "TlaSwiftRaw_\($0)" }.joined(separator: ", ")
        rawDefinitions.append(
          "TlaSwiftCanonicalResult == TlaSwiftCanonical(\(arguments))")
        let assignments = referenceModel.variables.map {
          "\($0)' = TlaSwiftCanonicalResult.\($0)"
        }.joined(separator: and)
        terms.append(
          "LET " + rawDefinitions.joined(separator: "\n      ") + "\n    IN " + assignments)
      } else {
        for key in variables {
          if let value = action.updates[key] {
            terms.append("\(key)' = \(try render(value, allowing: parameterNames))")
          } else {
            terms.append("UNCHANGED \(key)")
          }
        }
      }
      let signature =
        action.parameters.isEmpty
        ? action.name
        : "\(action.name)(\(action.parameters.map(\.name).joined(separator: ", ")))"
      let hoisted = hoistLoopCalls(in: terms, declared: declared)
      if hoisted.bindings.isEmpty {
        sections.append("\(signature) == " + terms.joined(separator: and))
      } else {
        sections.append(
          "\(signature) == LET " + hoisted.bindings.joined(separator: "\n      ")
            + "\n    IN " + hoisted.terms.joined(separator: and))
      }
      if !action.parameters.isEmpty {
        var stepName = "\(action.name)Step"
        var suffix = 2
        while declared.contains(stepName) {
          stepName = "\(action.name)Step\(suffix)"
          suffix += 1
        }
        declared.insert(stepName)
        stepNames[action.name] = stepName
        sections.append("\(stepName) == \(quantifiedCall(action))")
      }
    }
    var nextParameterNames = declared
    var nextTerms: [String] = []
    for action in actions {
      if action.parameters.isEmpty {
        nextTerms.append(action.name)
        continue
      }
      var bounds: [String] = []
      var arguments: [String] = []
      for parameter in action.parameters {
        var candidate = parameter.name
        var suffix = 2
        while nextParameterNames.contains(candidate) {
          candidate = "\(parameter.name)_\(suffix)"
          suffix += 1
        }
        nextParameterNames.insert(candidate)
        bounds.append("\(candidate) \\in \(parameter.domain)")
        arguments.append(candidate)
      }
      nextTerms.append(
        "(\\E " + bounds.joined(separator: ", ") + " : \(action.name)("
          + arguments.joined(separator: ", ") + "))")
    }
    sections.append("Next == " + nextTerms.joined(separator: " \\/ "))
    var config = modelValues.map { "CONSTANT \($0) = \($0)" }
    var varsName: String?
    if properties.isEmpty && fairness.isEmpty {
      config += ["INIT Init", "NEXT Next"]
    } else {
      var generated = declared
      var suffix = 2
      func fresh(_ base: String) -> String {
        var candidate = base
        while generated.contains(candidate) {
          candidate = "\(base)\(suffix)"
          suffix += 1
        }
        generated.insert(candidate)
        return candidate
      }
      let actionVars = fresh("vars")
      varsName = actionVars
      let specName = fresh("Spec")
      sections.append("\(actionVars) == <<" + variables.joined(separator: ", ") + ">>")
      var specTerms = ["Init", "[][Next]_\(actionVars)"]
      var fairnessNames = declared
      for fairness in fairness {
        let operatorName = fairness.kind == .weak ? "WF" : "SF"
        if let action = actions.first(where: { $0.name == fairness.action }),
          !action.parameters.isEmpty
        {
          var bounds: [String] = []
          var arguments: [String] = []
          for parameter in action.parameters {
            var candidate = parameter.name
            var suffix = 2
            while fairnessNames.contains(candidate) {
              candidate = "\(parameter.name)_\(suffix)"
              suffix += 1
            }
            fairnessNames.insert(candidate)
            bounds.append("\(candidate) \\in \(parameter.domain)")
            arguments.append(candidate)
          }
          specTerms.append(
            "\\A \(bounds.joined(separator: ", ")) : \(operatorName)_\(actionVars)(\(action.name)(\(arguments.joined(separator: ", "))))"
          )
        } else {
          specTerms.append(
            "\(operatorName)_\(actionVars)(\(stepNames[fairness.action] ?? fairness.action))")
        }
      }
      sections.append("\(specName) == " + specTerms.joined(separator: and))
      config.append("SPECIFICATION \(specName)")
    }
    for property in properties {
      switch property {
      case .temporal(let name, let temporal, let condition):
        sections.append("\(name) == \(temporal.prefix)(\(try render(condition)))")
      case .leadsTo(let name, let cause, let effect):
        sections.append("\(name) == (\(try render(cause))) ~> (\(try render(effect)))")
      case .action(let name, let condition):
        sections.append("\(name) == [][\(try render(condition))]_\(varsName ?? "vars")")
      case .quantified(let name, let parameters, let domains, let body):
        let bounds = zip(parameters, domains).map { "\($0) \\in \($1)" }
          .joined(separator: ", ")
        sections.append(
          "\(name) == \\A \(bounds) : \(try render(body, allowing: Set(parameters)))")
      }
      config.append("PROPERTY \(property.name)")
    }
    for key in checks {
      sections.append("\(key) == \(try render(invariants[key]!))")
      config.append("INVARIANT \(key)")
    }
    for check in self.checks {
      var parameterNames = Set<String>()
      for parameter in check.parameters {
        guard parameter.name.first?.isLetter == true,
          parameter.name.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "$")
          }),
          !Self.reserved.contains(parameter.name)
        else { throw ContractError.invalidName(parameter.name) }
        guard parameterNames.insert(parameter.name).inserted,
          !declared.contains(parameter.name)
        else { throw ContractError.duplicateName(parameter.name) }
      }
      let body = try render(check.body, allowing: parameterNames)
      let text =
        check.parameters.isEmpty
        ? body
        : "(\\A " + check.parameters.map { "\($0.name) \\in \($0.domain)" }.joined(separator: ", ")
          + " : \(body))"
      sections.append("\(check.name) == \(text)")
      config.append("INVARIANT \(check.name)")
    }
    for key in constraintNames {
      sections.append("\(key) == \(try render(constraints[key]!))")
      config.append("CONSTRAINT \(key)")
    }
    if !classLimitNames.isEmpty {
      sections.append("ClassLimit == TLCGet(\"distinct\") <= 1000")
      config.append("CONSTRAINT ClassLimit")
    }
    for key in actionConstraintNames {
      sections.append("\(key) == \(try render(actionConstraints[key]!))")
      config.append("ACTION_CONSTRAINT \(key)")
    }
    for refinement in refinements {
      let entries = try refinement.variables.map { variable -> String in
        guard let expression = refinement.mapping[variable] else {
          throw ContractError.unknownVariable(variable)
        }
        return "\(variable) |-> \(try render(expression))"
      }
      sections.append("\(refinement.mapName) == [\(entries.joined(separator: ", "))]")
      let substitutions = refinement.variables.map {
        "\($0) <- \(refinement.mapName).\($0)"
      }.joined(separator: ", ")
      sections.append(
        "\(refinement.instanceName) == INSTANCE \(refinement.moduleName) WITH \(substitutions)")
      if let spec = refinement.spec {
        sections.append("\(refinement.name) == \(refinement.instanceName)!\(spec)")
      } else {
        let abstractVars =
          "<<"
          + refinement.variables.map { "\(refinement.mapName).\($0)" }.joined(separator: ", ")
          + ">>"
        sections.append(
          "\(refinement.name) == \(refinement.instanceName)!\(refinement.initName) /\\ [][\(refinement.instanceName)!\(refinement.nextName)]_\(abstractVars)"
        )
      }
      config.append("PROPERTY \(refinement.name)")
    }
    config += configExtras
    if let view {
      sections.append("\(view.name) == \(try render(view.condition))")
      config.append("VIEW \(view.name)")
    }
    if !symmetricSets.isEmpty {
      let permutationSets = symmetricSets.map { values in
        "Permutations({\(values.joined(separator: ", "))})"
      }
      sections.append("SymmetricPerms == " + permutationSets.joined(separator: " \\cup "))
      config.append("SYMMETRY SymmetricPerms")
    }
    config.append("CHECK_DEADLOCK " + (checksDeadlock ? "TRUE" : "FALSE"))
    sections.append("====")
    return (sections.joined(separator: "\n\n") + "\n", config.joined(separator: "\n") + "\n")
  }

  static func applyClassLimit(_ result: inout CheckResult, classLimitNames: [String]) {
    guard !classLimitNames.isEmpty && result.distinctStates >= 1000 else { return }
    let message =
      "tla-ts can't check every state of \(classLimitNames.joined(separator: " or ")): the check stopped once it had more than 1,000 states, and there may be more\n"
      + "tla-ts leaves the class out and checks the other exports: exit 75"
    result.status = .error
    result.failure = EvaluationFailure(
      code: MessageCode.general,
      message: message,
      toolMessage: message,
      trace: [],
      initialState: nil,
      exitCode: 75,
      callStack: nil)
  }

  /// Checks the generated model in memory and returns the model-check result.
  func check(
    options: CheckOptions? = nil,
    clock: Clock = Clock { floor(Date().timeIntervalSince1970 * 1000) }
  ) throws -> CheckResult {
    let output = try translate()
    let moduleName = name
    let modules = externalModules
    var checkOptions =
      options ?? CheckOptions(source: .text(output.module), config: .text(output.config))
    checkOptions.isSwiftModel = true
    checkOptions.referenceTrace = referenceTrace
    checkOptions.swiftAsyncTrace = swiftAsyncTrace
    if checkOptions.loadModule == nil {
      checkOptions.loadModule = { $0 == moduleName ? output.module : modules[$0] }
    }
    var result = try checkSequentially(checkOptions, clock.now(), clock)
    Self.applyClassLimit(&result, classLimitNames: classLimitNames)
    return result
  }
}

private func hoistLoopCalls(
  in terms: [String], declared: Set<String>
) -> (bindings: [String], terms: [String]) {
  var calls: [String] = []
  for term in terms {
    var search = term.startIndex
    while let range = term.range(of: "SwiftLoop", range: search..<term.endIndex) {
      var cursor = range.upperBound
      while cursor < term.endIndex, term[cursor].isNumber {
        cursor = term.index(after: cursor)
      }
      guard cursor > range.upperBound, cursor < term.endIndex, term[cursor] == "(" else {
        search = range.upperBound
        continue
      }
      var depth = 0
      var index = cursor
      var end = term.endIndex
      while index < term.endIndex {
        let character = term[index]
        if character == "(" { depth += 1 }
        if character == ")" {
          depth -= 1
          if depth == 0 {
            end = term.index(after: index)
            break
          }
        }
        index = term.index(after: index)
      }
      let call = String(term[range.lowerBound..<end])
      if !calls.contains(call) { calls.append(call) }
      search = end
    }
  }
  guard !calls.isEmpty else { return ([], terms) }
  var bindings: [String] = []
  var rewritten = terms
  for (offset, call) in calls.enumerated() {
    var name = "SwiftLoopCall\(offset + 1)"
    var suffix = 2
    while declared.contains(name) {
      name = "SwiftLoopCall\(offset + 1)_\(suffix)"
      suffix += 1
    }
    bindings.append("\(name) == \(call)")
    rewritten = rewritten.map { $0.replacingOccurrences(of: call, with: name) }
  }
  return (bindings, rewritten)
}
