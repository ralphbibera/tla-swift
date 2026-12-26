import Foundation

/// CommunityModules' SVG operators, matching TLC's Java overrides.
enum SVG {
  private static let signatures: [String: String] = [
    "SVGElemToString":
      "public static tlc2.value.impl.Value tlc2.overrides.SVG.SVGElemToString(tlc2.value.impl.Value) throws java.lang.Exception",
    "NodeOfRingNetwork":
      "public static tlc2.value.impl.Value tlc2.overrides.SVG.ringNetwork(tlc2.value.impl.IntValue,tlc2.value.impl.IntValue,tlc2.value.impl.IntValue,tlc2.value.impl.IntValue,tlc2.value.impl.IntValue) throws java.lang.Exception",
    "PointOnLine":
      "public static tlc2.value.impl.Value tlc2.overrides.SVG.pointOnLine(tlc2.value.impl.RecordValue,tlc2.value.impl.RecordValue,tlc2.value.impl.IntValue) throws java.lang.Exception",
  ]

  static let operators: [String: Builtin] = [
    "SVGElemToString": overriding("SVGElemToString") { try elemToString($0[0]) },
    "NodeOfRingNetwork": overriding("NodeOfRingNetwork") { try ringNetwork($0) },
    "PointOnLine": overriding("PointOnLine") { try pointOnLine($0) },
  ]

  static func attach(to module: Module) {
    for symbol in module.definitions {
      guard let definition = symbol.definition, definition.module == module.name,
        let builtin = operators[symbol.name]
      else { continue }
      definition.builtin = builtin
    }
  }

  private static func overriding(_ name: String, _ run: @escaping Builtin) -> Builtin {
    let signature = signatures[name]!
    return { arguments in
      do {
        return try run(arguments)
      } catch let error as EvaluationError where !error.isFromModule {
        throw EvaluationError(Code.moduleValueJavaMethodOverride, [signature, error.message])
      }
    }
  }

  private static func valueCastError(_ value: Value, _ javaClass: String) -> EvaluationError {
    let from = value.javaClassName
    let to = "tlc2.value.impl.\(javaClass)"
    return EvaluationError(
      "class \(from) cannot be cast to class \(to) (\(from) and \(to) are in unnamed module of loader 'app')"
    )
  }

  private static func getText(_ record: Value, _ field: String) throws -> String {
    let value = try record.apply(.string(field))
    guard case .string(let text) = value else {
      throw valueCastError(value, "StringValue")
    }
    return text.text
  }

  private static func formatAttributes(_ value: Value) throws -> String {
    guard let record = try value.toRecord() else {
      throw EvaluationError("Was unable to convert element to a record: \(value.description)")
    }
    var attributes = ""
    for (name, item) in zip(record.names, record.values) {
      guard case .string(let text) = item else {
        throw valueCastError(item, "StringValue")
      }
      attributes += " \(name.text.replacingOccurrences(of: "_", with: "-"))='\(text.text)'"
    }
    return attributes
  }

  private static func functionPairs(_ value: Value) throws -> [(Value, Value)] {
    switch value {
    case .tuple(let tuple):
      return tuple.elements.enumerated().map { (.integer(Int32($0.offset + 1)), $0.element) }
    case .record(let record):
      return zip(record.names, record.values).map { (.string($0.0), $0.1) }
    case .function(let function):
      try function.normalize()
      if let interval = function.interval {
        return function.values.enumerated().map {
          (.integer(interval.low + Int32($0.offset)), $0.element)
        }
      }
      return zip(function.domain, function.values).map { ($0.0, $0.1) }
    case .lambda(let lambda):
      return try functionPairs(.function(try lambda.convert()))
    default:
      throw EvaluationError("Was unable to convert element to a tuple or (function) record: \(value.description)")
    }
  }

  private static func formatElement(_ element: Value) throws -> String {
    guard case .record = element else {
      throw EvaluationError(
        "An SVG element must be a record. Value given is of type: \(element.javaClassName)")
    }
    let name = try getText(element, "name")
    let attributes = try formatAttributes(try element.apply(.string("attrs")))
    let children = try element.apply(.string("children"))
    guard children.isFunctionLike else {
      throw EvaluationError(
        "Was unable to convert element to a tuple or (function) record: \(children.description)")
    }
    let childText = try functionPairs(children).map { try formatElement($0.1) }.joined()
    let innerText = try getText(element, "innerText")
      .replacingOccurrences(of: "<<", with: "&lt;&lt;")
      .replacingOccurrences(of: ">>", with: "&gt;&gt;")
    return "<\(name)\(attributes)>\(innerText)\(childText)</\(name)>"
  }

  private static func elemToString(_ element: Value) throws -> Value {
    .string(InternedString.get(try formatElement(element)))
  }

  private static func toCoordinate(_ value: Double) -> Int32 {
    if value.isNaN { return 0 }
    let truncated = value.rounded(.towardZero)
    if truncated <= -2_147_483_648 { return Int32.min }
    if truncated >= 2_147_483_647 { return Int32.max }
    return Int32(truncated)
  }

  private static func createPoint(_ x: Double, _ y: Double) -> Value {
    .record(
      RecordValue(
        names: [InternedString.get("x"), InternedString.get("y")],
        values: [.integer(toCoordinate(x)), .integer(toCoordinate(y))],
        isNormalized: true))
  }

  private static func getInteger(_ value: Value) throws -> Int32 {
    guard case .integer(let number) = value else {
      throw EvaluationError(
        "Cannot cast \(value.javaClassName) to tlc2.value.impl.IntValue")
    }
    return number
  }

  private static func getPoint(_ value: Value) throws -> Value {
    guard case .record = value else {
      throw EvaluationError(
        "Cannot cast \(value.javaClassName) to tlc2.value.impl.RecordValue")
    }
    return value
  }

  private static func getCoordinate(_ point: Value, _ field: String) throws -> Int32 {
    let value = try point.apply(.string(field))
    guard case .integer(let number) = value else {
      throw valueCastError(value, "IntValue")
    }
    return number
  }

  private static func ringNetwork(_ arguments: BuiltinArguments) throws -> Value {
    let cx = try getInteger(arguments[0])
    let cy = try getInteger(arguments[1])
    let radius = try getInteger(arguments[2])
    let index = try getInteger(arguments[3])
    let count = try getInteger(arguments[4])
    let angle = (2 * Double.pi / Double(count)) * Double(index)
    return createPoint(
      Double(cx) + Double(radius) * cos(angle),
      Double(cy) + Double(radius) * sin(angle))
  }

  private static func pointOnLine(_ arguments: BuiltinArguments) throws -> Value {
    let segment = try getInteger(arguments[2])
    let end = try getPoint(arguments[1])
    let start = try getPoint(arguments[0])
    let startX = try getCoordinate(start, "x")
    let startY = try getCoordinate(start, "y")
    let endX = try getCoordinate(end, "x")
    let endY = try getCoordinate(end, "y")
    if segment == 0 { throw EvaluationError("The second argument of \\div is 0.") }
    return createPoint(
      Double(startX) + (Double(endX) - Double(startX)) / Double(segment),
      Double(startY) + (Double(endY) - Double(startY)) / Double(segment))
  }
}
