import Foundation

final class SwiftLoopBuilder {
  private var nextIndex = 1
  private(set) var definitions: [String] = []

  func freshName() -> String {
    let name = "SwiftLoop\(nextIndex)"
    nextIndex += 1
    return name
  }

  func add(_ definition: String) {
    definitions.append(definition)
  }
}

struct SwiftLoopCarriedVariable {
  let name: String
  let parameter: String
  let next: ContractExpression
}

struct SwiftLoopDefinition {
  let name: String
  let indexParameter: String
  let termination: ContractExpression
  let nextIndex: ContractExpression
  let carried: [SwiftLoopCarriedVariable]

  func rendered() -> String {
    let parameters = [indexParameter] + carried.map(\.parameter)
    let holes = parameters.map { _ in "_" }.joined(separator: ", ")
    let signature = parameters.joined(separator: ", ")
    let record = "[" + carried.map { "\($0.name) |-> \($0.parameter)" }.joined(separator: ", ") + "]"
    let nextArguments =
      ([nextIndex.tlaText] + carried.map { $0.next.tlaText }).joined(separator: ", ")
    return """
      RECURSIVE \(name)(\(holes))
      \(name)(\(signature)) ==
        IF \(termination.tlaText) THEN
          \(record)
        ELSE
          \(name)(\(nextArguments))
      """
  }
}

enum SwiftLoopSource {
  case range(lower: SwiftSourceExpr, upper: SwiftSourceExpr, inclusive: Bool)
  case stride(
    from: SwiftSourceExpr, to: SwiftSourceExpr, through: Bool, by: SwiftSourceExpr)
  case array(collection: SwiftSourceExpr, elementType: SwiftSourceType)
  case arrayReverse(collection: SwiftSourceExpr, elementType: SwiftSourceType)
  case arrayIndices(collection: SwiftSourceExpr)
}
