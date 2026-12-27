import Foundation

func syntaxLowerLocation(_ location: SyntaxSourceLocation, _ module: String) -> Location {
  if let range = location.range {
    return Location(
      module: range.module, beginLine: range.start.line, beginColumn: range.start.column,
      endLine: range.end.line, endColumn: range.end.column)
  }
  return Location(
    module: module, beginLine: location.line, beginColumn: location.column,
    endLine: location.line, endColumn: location.column)
}

func syntaxLowerRange(_ range: SyntaxSourceRange, _ module: String) -> Location {
  Location(
    module: range.module.isEmpty ? module : range.module, beginLine: range.start.line,
    beginColumn: range.start.column, endLine: range.end.line, endColumn: range.end.column)
}

func syntaxLowerDeclaration(_ declaration: SyntaxDeclaration, _ module: String)
  -> OperatorDeclaration
{
  OperatorDeclaration(
    name: Operators.canonical(declaration.name), arity: declaration.arity,
    location: syntaxLowerLocation(declaration.location, module))
}

func syntaxLowerTheoremExpression(
  _ statement: SyntaxTheoremStatement, _ module: String
) -> Expression? {
  func hasNewSymbol(_ assumeProve: SyntaxAssumeProve) -> Bool {
    assumeProve.assumptions.contains { assumption in
      switch assumption {
      case .newSymbol: return true
      case .assumeProve(let nested): return hasNewSymbol(nested)
      case .expression: return false
      }
    }
  }
  func clauses(_ assumeProve: SyntaxAssumeProve) -> [SyntaxExpression] {
    var result: [SyntaxExpression] = []
    for assumption in assumeProve.assumptions {
      switch assumption {
      case .expression(let expression): result.append(expression)
      case .newSymbol: break
      case .assumeProve(let nested): result.append(contentsOf: clauses(nested))
      }
    }
    result.append(assumeProve.conclusion)
    return result
  }
  switch statement {
  case .expression(let item): return buildSyntaxExpression(item, module)
  case .assumeProve(let assume):
    guard !hasNewSymbol(assume) else { return nil }
    return Expression(
      .conjunctionList,
      clauses(assume).map { buildSyntaxExpression($0, module) },
      at: syntaxLowerLocation(assume.location, module))
  }
}
