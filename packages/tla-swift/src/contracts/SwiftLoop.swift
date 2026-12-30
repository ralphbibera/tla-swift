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

struct SwiftLoopTurnLimit {
  let turns: Int
  let source: String
  let line: Int
}

struct SwiftLoopDefinition {
  let name: String
  let indexParameter: String
  let termination: ContractExpression
  let nextIndex: ContractExpression
  let carried: [SwiftLoopCarriedVariable]
  let exitName: String?
  let turnLimit: SwiftLoopTurnLimit?
  var terminationValues: [String: ContractExpression]? = nil
  var snapshotParameters: [String] = []

  func rendered() -> String {
    let parameters = [indexParameter] + snapshotParameters + carried.map(\.parameter)
    let holes = parameters.map { _ in "_" }.joined(separator: ", ")
    let signature = parameters.joined(separator: ", ")
    let record =
      "[" + carried.map { "\($0.name) |-> \($0.parameter)" }.joined(separator: ", ") + "]"
    let terminationRecord: String
    if let terminationValues, !terminationValues.isEmpty {
      let fields = carried.map { variable in
        let value = terminationValues[variable.name]?.tlaText ?? variable.parameter
        return "\(variable.name) |-> \(value)"
      }
      terminationRecord = "[" + fields.joined(separator: ", ") + "]"
    } else {
      terminationRecord = record
    }
    let exitParameter = exitName.flatMap { name in
      carried.first(where: { $0.name == name })?.parameter
    }
    let nextArguments =
      ([nextIndex.tlaText] + snapshotParameters
      + carried.map { variable in
        if let exitParameter, variable.parameter == exitParameter {
          let next = variable.next.tlaText
          return "IF (\(next)) = 1 THEN 0 ELSE (\(next))"
        }
        return variable.next.tlaText
      }).joined(separator: ", ")
    if let turnLimit {
      let failure =
        "Assert(FALSE, \"loop at \(turnLimit.source):\(turnLimit.line) did not end after \(turnLimit.turns) turns\")"
      let chunk = 8
      func stepName(_ step: Int, _ variable: SwiftLoopCarriedVariable) -> String {
        step == 0 ? variable.parameter : "\(variable.parameter)_swiftStep\(step)"
      }
      func mapping(_ step: Int) -> [String: String] {
        Dictionary(
          uniqueKeysWithValues: carried.map {
            ($0.parameter, stepName(step, $0))
          })
      }
      func substitute(_ text: String, _ table: [String: String]) -> String {
        var result = text
        for (from, to) in table.sorted(by: { $0.key.count > $1.key.count }) {
          let pattern = "\\b" + NSRegularExpression.escapedPattern(for: from) + "\\b"
          result = result.replacingOccurrences(
            of: pattern, with: to, options: .regularExpression)
        }
        return result
      }
      var lets: [String] = []
      for step in 1...chunk {
        let previous = mapping(step - 1)
        for variable in carried {
          var next = substitute(variable.next.tlaText, previous)
          if let exitParameter, variable.parameter == exitParameter {
            next = "IF (\(next)) = 1 THEN 0 ELSE (\(next))"
          }
          lets.append("\(stepName(step, variable)) == \(next)")
        }
      }
      func recordAt(_ step: Int) -> String {
        let table = mapping(step)
        let fields = carried.map { variable in
          "\(variable.name) |-> \(table[variable.parameter] ?? variable.parameter)"
        }
        return "[" + fields.joined(separator: ", ") + "]"
      }
      func terminationRecordAt(_ step: Int) -> String {
        guard let terminationValues, !terminationValues.isEmpty else { return recordAt(step) }
        let table = mapping(step)
        let fields = carried.map { variable in
          let raw = terminationValues[variable.name]?.tlaText ?? variable.parameter
          return "\(variable.name) |-> \(substitute(raw, table))"
        }
        return "[" + fields.joined(separator: ", ") + "]"
      }
      let chunkState = carried.map { stepName(chunk, $0) }
      let recursiveCallArgs =
        ["(\(indexParameter) + \(chunk))"] + snapshotParameters + chunkState
      let recursiveCall = "(\(name)(\(recursiveCallArgs.joined(separator: ", "))))"
      var tail = recursiveCall
      for step in stride(from: chunk - 1, through: 0, by: -1) {
        let table = mapping(step)
        let terminationStep = substitute(termination.tlaText, table)
        let exitCheck =
          exitParameter.map {
            "IF \(table[$0] ?? $0) >= 2 THEN \(recordAt(step)) ELSE "
          } ?? ""
        tail =
          "\(exitCheck)IF \(terminationStep) THEN \(terminationRecordAt(step)) ELSE IF (\(indexParameter) + \(step)) >= \(turnLimit.turns) THEN \(failure) ELSE (\(tail))"
      }
      let letBlock = "LET " + lets.joined(separator: "\n    ") + "\n  IN " + tail
      return """
        RECURSIVE \(name)(\(holes))
        \(name)(\(signature)) ==
          \(letBlock)
        """
    }
    let bodyText: String
    if let exitParameter {
      bodyText =
        "IF \(exitParameter) >= 2 THEN \(record) ELSE IF \(termination.tlaText) THEN \(terminationRecord) ELSE \(name)(\(nextArguments))"
    } else {
      bodyText =
        "IF \(termination.tlaText) THEN \(terminationRecord) ELSE \(name)(\(nextArguments))"
    }
    return """
      RECURSIVE \(name)(\(holes))
      \(name)(\(signature)) ==
        \(bodyText)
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
