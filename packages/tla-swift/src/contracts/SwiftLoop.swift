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
  let exitName: String?

  func rendered() -> String {
    let parameters = [indexParameter] + carried.map(\.parameter)
    let holes = parameters.map { _ in "_" }.joined(separator: ", ")
    let signature = parameters.joined(separator: ", ")
    let record = "[" + carried.map { "\($0.name) |-> \($0.parameter)" }.joined(separator: ", ") + "]"
    let exitParameter = exitName.flatMap { name in
      carried.first(where: { $0.name == name })?.parameter
    }
    let terminationText = exitParameter.map {
      "((\(termination.tlaText)) \\/ \($0) >= 2)"
    } ?? termination.tlaText
    let nextArguments =
      ([nextIndex.tlaText] + carried.map { variable in
        if let exitParameter, variable.parameter == exitParameter {
          let next = variable.next.tlaText
          return "IF (\(next)) = 1 THEN 0 ELSE (\(next))"
        }
        return variable.next.tlaText
      }).joined(separator: ", ")
    return """
      RECURSIVE \(name)(\(holes))
      \(name)(\(signature)) ==
        IF \(terminationText) THEN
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
  case set(collection: SwiftSourceExpr, elementType: SwiftSourceType)
  case arrayReverse(collection: SwiftSourceExpr, elementType: SwiftSourceType)
  case arrayIndices(collection: SwiftSourceExpr)
  case whileLoop(condition: SwiftSourceExpr)
  case enumerated(collection: SwiftSourceExpr, elementType: SwiftSourceType)
  case zip(collections: [SwiftSourceExpr], elementTypes: [SwiftSourceType])
  case dictionary(collection: SwiftSourceExpr, keyType: SwiftSourceType, valueType: SwiftSourceType)
}
