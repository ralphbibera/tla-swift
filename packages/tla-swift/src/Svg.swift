/// tla-ts src/svg.ts
import Foundation

private let value = "tlc2.value.impl.Value"
private let intValue = "tlc2.value.impl.IntValue"
private let recordValue = "tlc2.value.impl.RecordValue"

private func getText(_ record: Value, _ field: String) throws -> String {
  let value = try applyFunction(record, .string(TlaString.get(field)))
  guard case .string(let string) = value else {
    throw createValueCastError(value, "StringValue")
  }
  return string.text
}

private func formatAttributes(_ value: Value) throws -> String {
  guard let attributes = try toRecord(value) else {
    throw TlaEvaluationError(
      "Was unable to convert element to a record: \(try formatValue(value))")
  }
  var result = ""
  for pair in getPrintedPairs(attributes) {
    guard case .string(let string) = pair.1 else {
      throw createValueCastError(pair.1, "StringValue")
    }
    guard case .string(let name) = pair.0 else {
      throw createValueCastError(pair.0, "StringValue")
    }
    result +=
      " \(name.text.replacingOccurrences(of: "_", with: "-", options: .literal))='\(string.text)'"
  }
  return result
}

private func formatElement(_ element: Value) throws -> String {
  if getJavaClassName(element) != "RecordValue" {
    throw TlaEvaluationError(
      "An SVG element must be a record. Value given is of type: tlc2.value.impl.\(getJavaClassName(element))"
    )
  }
  let name = try getText(element, "name")
  let attributes = try formatAttributes(
    try applyFunction(element, .string(TlaString.get("attrs"))))
  let children = try applyFunction(element, .string(TlaString.get("children")))
  if !isFunctionValue(children) {
    throw TlaEvaluationError(
      "Was unable to convert element to a tuple or (function) record: \(try formatValue(children))")
  }
  var childText = ""
  for pair in getWrittenPairs(try toFiniteFunction(children)) {
    childText += try formatElement(pair.1)
  }
  var innerText = try getText(element, "innerText")
  innerText = innerText.replacingOccurrences(of: "<<", with: "&lt;&lt;", options: .literal)
  innerText = innerText.replacingOccurrences(of: ">>", with: "&gt;&gt;", options: .literal)
  return "<\(name)\(attributes)>\(innerText)\(childText)</\(name)>"
}

private func toCoordinate(_ value: Double) -> Int {
  value.isNaN ? 0 : Int(min(max(value, -2_147_483_648), 2_147_483_647))
}

private func createPoint(_ left: Double, _ top: Double) throws -> Value {
  .object(
    try createTlcRecord([
      (rankString(TlaString.get("x")), .number(toCoordinate(left))),
      (rankString(TlaString.get("y")), .number(toCoordinate(top))),
    ]))
}

private func createArgumentCastError(_ value: Value, _ javaClass: String) -> TlaEvaluationError {
  TlaEvaluationError("Cannot cast tlc2.value.impl.\(getJavaClassName(value)) to \(javaClass)")
}

private func getInteger(_ value: Value) throws -> Int {
  guard case .number(let number) = value else {
    throw createArgumentCastError(value, intValue)
  }
  return number
}

private func getPoint(_ value: Value) throws -> Value {
  if getJavaClassName(value) != "RecordValue" {
    throw createArgumentCastError(value, recordValue)
  }
  return value
}

private func getCoordinate(_ point: Value, _ field: String) throws -> Int {
  // Deviation from TLC: the Java method crashes with a NullPointerException when a point has no x or y field.
  let value = try applyFunction(point, .string(TlaString.get(field)))
  guard case .number(let number) = value else {
    throw createValueCastError(value, "IntValue")
  }
  return number
}

private func svgElemToString(_ args: ValueArray) throws -> Value {
  .string(rankString(TlaString.get(try formatElement(try getValue(args, 0, "SVGElemToString")))))
}

private func nodeOfRingNetwork(_ args: ValueArray) throws -> Value {
  func getArgument(_ index: Int) throws -> Double {
    Double(try getInteger(try getValue(args, index, "NodeOfRingNetwork")))
  }
  let count = try getArgument(4)
  let angle = ((2 * Double.pi) / count) * (try getArgument(3))
  let radius = try getArgument(2)
  let centerY = try getArgument(1)
  let centerX = try getArgument(0)
  return try createPoint(centerX + radius * cos(angle), centerY + radius * sin(angle))
}

private func pointOnLine(_ args: ValueArray) throws -> Value {
  let segment = try getInteger(try getValue(args, 2, "PointOnLine"))
  let end = try getPoint(try getValue(args, 1, "PointOnLine"))
  let start = try getPoint(try getValue(args, 0, "PointOnLine"))
  let startX = try getCoordinate(start, "x")
  let startY = try getCoordinate(start, "y")
  let endX = try getCoordinate(end, "x")
  let endY = try getCoordinate(end, "y")
  // Deviation from TLC: the Java method divides by 0 to 2147483647 and overflows on distant points, where the definition fails and doesn't overflow.
  if segment == 0 { throw TlaEvaluationError("The second argument of \\div is 0.") }
  return try createPoint(
    Double(startX) + Double(endX - startX) / Double(segment),
    Double(startY) + Double(endY - startY) / Double(segment))
}

// Builtin definitions are read-only after initialization. Overrides modify copies.
nonisolated(unsafe) let svgOperators: [Builtin] = [
  overrideWithJava(
    defineOperator("SVGElemToString", 1) { args in try svgElemToString(args) },
    "public static \(value) tlc2.overrides.SVG.SVGElemToString(\(value)) throws java.lang.Exception"
  ),
  overrideWithJava(
    defineOperator("NodeOfRingNetwork", 5) { args in try nodeOfRingNetwork(args) },
    "public static \(value) tlc2.overrides.SVG.ringNetwork(\(intValue),\(intValue),\(intValue),\(intValue),\(intValue)) throws java.lang.Exception"
  ),
  overrideWithJava(
    defineOperator("PointOnLine", 3) { args in try pointOnLine(args) },
    "public static \(value) tlc2.overrides.SVG.pointOnLine(\(recordValue),\(recordValue),\(intValue)) throws java.lang.Exception"
  ),
]
