import Foundation

/// The CommunityModules IOUtils operators that TLC overrides in Java.
enum IOUtils {
  private static let signatures: [String: String] = [
    "IOSerialize":
      "public static final tlc2.value.IValue tlc2.overrides.IOUtils.ioSerialize(tlc2.value.IValue,tlc2.value.impl.StringValue,tlc2.value.impl.BoolValue) throws java.io.IOException",
    "IODeserialize":
      "public static final tlc2.value.IValue tlc2.overrides.IOUtils.ioDeserialize(tlc2.value.impl.StringValue,tlc2.value.impl.BoolValue) throws java.io.IOException",
  ]

  static let operators: [String: Builtin] = [
    "IOSerialize": overriding("IOSerialize") { try serialize($0) },
    "IODeserialize": overriding("IODeserialize") { try deserialize($0) },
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

  private static func serialize(_ arguments: [Value]) throws -> Value {
    guard case .string(let path) = arguments[1] else {
      throw EvaluationError(
        "Cannot cast \(arguments[1].javaClassName) to tlc2.value.impl.StringValue")
    }
    guard case .bool(let compressed) = arguments[2] else {
      throw EvaluationError(
        "Cannot cast \(arguments[2].javaClassName) to tlc2.value.impl.BoolValue")
    }
    try ValueStream.writeFile(
      arguments[0], path: path.text, compress: compressed,
      checkText: ValueStream.checkLatinText)
    return .bool(true)
  }

  private static func deserialize(_ arguments: [Value]) throws -> Value {
    guard case .string(let path) = arguments[0] else {
      throw EvaluationError(
        "Cannot cast \(arguments[0].javaClassName) to tlc2.value.impl.StringValue")
    }
    guard case .bool(let compressed) = arguments[1] else {
      throw EvaluationError(
        "Cannot cast \(arguments[1].javaClassName) to tlc2.value.impl.BoolValue")
    }
    return try ValueStream.readFile(path: path.text, compress: compressed)
  }
}
