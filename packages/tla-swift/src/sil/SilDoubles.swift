import Foundation

#if canImport(CoreGraphics)
  import CoreGraphics
#endif

/// The floating-point operators of the library module, which run natively. A Double or a Float is
/// the text that Swift prints for its exact value as a Double, so a state holds the same bits as
/// the compiled program and reads as the number. NaN has one text, because its sign and payload
/// differ between processors.
let silDoubleOperators: [Builtin] = [
  defineOperator("SilFloatOne", 3) { arguments in
    let operation = try readText(arguments, 0)
    let value = try readDouble(arguments, 1)
    if try readInteger(arguments, 2) == 32 {
      return makeDouble(Double(try compute(operation, Float(value))))
    }
    return makeDouble(try compute(operation, value))
  },
  defineOperator("SilFloatTwo", 4) { arguments in
    let operation = try readText(arguments, 0)
    let (first, second) = (try readDouble(arguments, 1), try readDouble(arguments, 2))
    if try readInteger(arguments, 3) == 32 {
      return makeDouble(Double(try compute(operation, Float(first), Float(second))))
    }
    return makeDouble(try compute(operation, first, second))
  },
  defineOperator("SilFloatFma", 4) { arguments in
    let (factor, other) = (try readDouble(arguments, 0), try readDouble(arguments, 1))
    let start = try readDouble(arguments, 2)
    if try readInteger(arguments, 3) == 32 {
      return makeDouble(Double(Float(start).addingProduct(Float(factor), Float(other))))
    }
    return makeDouble(start.addingProduct(factor, other))
  },
  defineOperator("SilFloatLess", 2) { arguments in
    .boolean(try readDouble(arguments, 0) < readDouble(arguments, 1))
  },
  defineOperator("SilFloatSame", 2) { arguments in
    .boolean(try readDouble(arguments, 0) == readDouble(arguments, 1))
  },
  defineOperator("SilFloatOfInt", 2) { arguments in
    let value = try readInteger(arguments, 0)
    return makeDouble(
      try readInteger(arguments, 1) == 32 ? Double(Float(value)) : Double(value))
  },
  defineOperator("SilFloatOfUnsigned", 2) { arguments in
    let value = UInt64(bitPattern: Int64(try readInteger(arguments, 0)))
    return makeDouble(
      try readInteger(arguments, 1) == 32 ? Double(Float(value)) : Double(value))
  },
  defineOperator("SilFloatFits", 1) { arguments in
    .boolean(Int(exactly: try readDouble(arguments, 0).rounded(.towardZero)) != nil)
  },
  defineOperator("SilFloatWhole", 1) { arguments in
    let value = try readDouble(arguments, 0)
    guard let whole = Int(exactly: value.rounded(.towardZero)) else {
      throw try createRefusal("tla-swift can't model \(value) as an Int")
    }
    return .number(whole)
  },
  defineOperator("SilFloatBitsOf", 2) { arguments in
    let value = try readDouble(arguments, 0)
    return .number(
      try readInteger(arguments, 1) == 32
        ? Int(Int32(bitPattern: Float(value).bitPattern)) : Int(Int64(bitPattern: value.bitPattern))
    )
  },
  defineOperator("SilFloatOfBits", 2) { arguments in
    let bits = try readInteger(arguments, 0)
    return makeDouble(
      try readInteger(arguments, 1) == 32
        ? Double(Float(bitPattern: UInt32(truncatingIfNeeded: bits)))
        : Double(bitPattern: UInt64(bitPattern: Int64(bits))))
  },
  defineOperator("SilFloatPrinted", 2) { arguments in
    let value = try readDouble(arguments, 0)
    return makeText(
      try readInteger(arguments, 1) == 32 ? Float(value).description : value.description)
  },
  defineOperator("SilFloatRead", 2) { arguments in
    let text = try readText(arguments, 0)
    let value = try readInteger(arguments, 1) == 32 ? Float(text).map(Double.init) : Double(text)
    return value.map(makeDouble) ?? makeText("")
  },
  // The text of a value is searched, because the numbers can be anywhere inside it.
  defineOperator("SilFloatIsOdd", 1) { arguments in
    let text = try formatValue(getValue(arguments, 0, "SilFloatIsOdd"))
    return .boolean(text.contains("\"nan\"") || text.contains("\"-0.0\""))
  },
  defineOperator("SilRectOne", 2) { arguments in
    let operation = try readText(arguments, 0)
    let rect = try readRect(arguments, 1)
    switch operation {
    case "minX": return makeDouble(rect.minX)
    case "midX": return makeDouble(rect.midX)
    case "maxX": return makeDouble(rect.maxX)
    case "minY": return makeDouble(rect.minY)
    case "midY": return makeDouble(rect.midY)
    case "maxY": return makeDouble(rect.maxY)
    case "width": return makeDouble(rect.width)
    case "height": return makeDouble(rect.height)
    case "isEmpty": return .boolean(rect.isEmpty)
    case "isNull": return .boolean(rect.isNull)
    case "isInfinite": return .boolean(rect.isInfinite)
    case "standardized": return try makeRect(rect.standardized)
    case "integral": return try makeRect(rect.integral)
    default: throw try createRefusal("tla-swift has no CGRect operation \(operation)")
    }
  },
  defineOperator("SilRectTwo", 3) { arguments in
    let operation = try readText(arguments, 0)
    let (first, second) = (try readRect(arguments, 1), try readRect(arguments, 2))
    switch operation {
    case "union": return try makeRect(first.union(second))
    case "intersection": return try makeRect(first.intersection(second))
    case "intersects": return .boolean(first.intersects(second))
    case "contains": return .boolean(first.contains(second))
    case "same": return .boolean(first == second)
    default: throw try createRefusal("tla-swift has no CGRect operation \(operation)")
    }
  },
  defineOperator("SilRectBy", 4) { arguments in
    let operation = try readText(arguments, 0)
    let rect = try readRect(arguments, 1)
    let (x, y) = (try readDouble(arguments, 2), try readDouble(arguments, 3))
    switch operation {
    case "inset": return try makeRect(rect.insetBy(dx: x, dy: y))
    case "offset": return try makeRect(rect.offsetBy(dx: x, dy: y))
    case "contains": return .boolean(rect.contains(CGPoint(x: x, y: y)))
    default: throw try createRefusal("tla-swift has no CGRect operation \(operation)")
    }
  },
]

private func readText(_ arguments: ValueArray, _ index: Int) throws -> String {
  let value = try getValue(arguments, index, "SilFloat")
  guard case .string(let text) = value else {
    throw try createModuleArgumentError("\(index + 1)", "SilFloat", "string", value)
  }
  return text.text
}

private func readInteger(_ arguments: ValueArray, _ index: Int) throws -> Int {
  let value = try getValue(arguments, index, "SilFloat")
  guard case .number(let number) = value else {
    throw try createModuleArgumentError("\(index + 1)", "SilFloat", "integer", value)
  }
  return number
}

private func parseDouble(_ value: Value) throws -> Double {
  guard case .string(let text) = value, let number = Double(text.text) else {
    throw try createModuleArgumentError("number", "SilFloat", "floating-point number", value)
  }
  return number
}

private func readDouble(_ arguments: ValueArray, _ index: Int) throws -> Double {
  try parseDouble(getValue(arguments, index, "SilFloat"))
}

private func makeText(_ text: String) -> Value { .string(TlaString.get(text)) }

func silDoubleText(_ value: Double) -> String { value.isNaN ? "nan" : value.description }

private func makeDouble(_ value: Double) -> Value { makeText(silDoubleText(value)) }

private func makeDouble(_ value: CGFloat) -> Value { makeDouble(Double(value)) }

private func getPart(_ value: Value, _ name: String) throws -> Value {
  if case .object(let object) = value, object.kind == .function {
    let function = object.asFunction
    let index = try findSortedIndex(function.domain, .string(TlaString.get(name)))
    if index >= 0, index < function.range.length { return function.range[index] }
  }
  throw try createModuleArgumentError("CGRect", "SilRect", "record with the field \(name)", value)
}

private func readRect(_ arguments: ValueArray, _ index: Int) throws -> CGRect {
  let rect = try getValue(arguments, index, "SilRect")
  let (origin, size) = (try getPart(rect, "origin"), try getPart(rect, "size"))
  return CGRect(
    x: try parseDouble(getPart(origin, "x")), y: try parseDouble(getPart(origin, "y")),
    width: try parseDouble(getPart(size, "width")),
    height: try parseDouble(getPart(size, "height")))
}

private func makeRect(_ rect: CGRect) throws -> Value {
  func pair(_ first: (String, CGFloat), _ second: (String, CGFloat)) throws -> Value {
    .object(
      try createRecord([
        (TlaString.get(first.0), makeDouble(first.1)),
        (TlaString.get(second.0), makeDouble(second.1)),
      ]))
  }
  return .object(
    try createRecord([
      (TlaString.get("origin"), try pair(("x", rect.origin.x), ("y", rect.origin.y))),
      (
        TlaString.get("size"),
        try pair(("width", rect.size.width), ("height", rect.size.height))
      ),
    ]))
}

private func compute(_ operation: String, _ value: Double) throws -> Double {
  switch operation {
  case "neg": return -value
  case "abs": return abs(value)
  case "floor": return value.rounded(.down)
  case "ceil": return value.rounded(.up)
  case "trunc": return value.rounded(.towardZero)
  case "round": return value.rounded()
  case "even": return value.rounded(.toNearestOrEven)
  case "sqrt": return value.squareRoot()
  case "narrow": return Double(Float(value))
  case "sin": return sin(value)
  case "cos": return cos(value)
  case "tan": return tan(value)
  case "asin": return asin(value)
  case "acos": return acos(value)
  case "atan": return atan(value)
  case "sinh": return sinh(value)
  case "cosh": return cosh(value)
  case "tanh": return tanh(value)
  case "exp": return exp(value)
  case "exp2": return exp2(value)
  case "log": return log(value)
  case "log2": return log2(value)
  case "log10": return log10(value)
  case "log1p": return log1p(value)
  case "expm1": return expm1(value)
  case "cbrt": return cbrt(value)
  default: throw try createRefusal("tla-swift has no floating-point operation \(operation)")
  }
}

private func compute(_ operation: String, _ value: Float) throws -> Float {
  switch operation {
  case "neg": return -value
  case "abs": return abs(value)
  case "floor": return value.rounded(.down)
  case "ceil": return value.rounded(.up)
  case "trunc": return value.rounded(.towardZero)
  case "round": return value.rounded()
  case "even": return value.rounded(.toNearestOrEven)
  case "sqrt": return value.squareRoot()
  default: throw try createRefusal("tla-swift has no Float operation \(operation)")
  }
}

private func compute(_ operation: String, _ first: Double, _ second: Double) throws -> Double {
  switch operation {
  case "add": return first + second
  case "sub": return first - second
  case "mul": return first * second
  case "div": return first / second
  case "fmod": return fmod(first, second)
  case "remainder": return remainder(first, second)
  case "pow": return pow(first, second)
  case "hypot": return hypot(first, second)
  case "atan2": return atan2(first, second)
  default: throw try createRefusal("tla-swift has no floating-point operation \(operation)")
  }
}

private func compute(_ operation: String, _ first: Float, _ second: Float) throws -> Float {
  switch operation {
  case "add": return first + second
  case "sub": return first - second
  case "mul": return first * second
  case "div": return first / second
  case "fmod": return first.truncatingRemainder(dividingBy: second)
  case "remainder": return first.remainder(dividingBy: second)
  default: throw try createRefusal("tla-swift has no Float operation \(operation)")
  }
}
