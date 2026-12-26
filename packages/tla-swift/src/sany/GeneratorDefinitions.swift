import Foundation

func getDefinitionSpan(_ file: SourceFile, _ definition: SyntaxDefinition) -> TokenSpan {
  guard let range = definition.location.range else { return TokenSpan(start: 0, end: 0) }
  return getRangeSpan(file, SourceRange(
    module: range.module,
    start: SourcePosition(line: range.start.line, column: range.start.column),
    end: SourcePosition(line: range.end.line, column: range.end.column)))
}

func getDefinitionSpan(_ file: SourceFile, _ instance: SyntaxInstance) -> TokenSpan {
  let range = instance.instanceRange
  return getRangeSpan(file, SourceRange(
    module: range.module,
    start: SourcePosition(line: range.start.line, column: range.start.column),
    end: SourcePosition(line: range.end.line, column: range.end.column)))
}

func processRecursive(_ generation: ModuleGeneration, _ declarations: [SyntaxDeclaration]) {}
func processModuleDefinition(
  _ generation: ModuleGeneration, _ instance: SyntaxInstance, _ opDefs: inout [AnyDefNode],
  _ instances: inout [InstanceNode]
) {}
func processFunction(
  _ generation: ModuleGeneration, _ definition: SyntaxDefinition, _ opDefs: inout [AnyDefNode]
) {}
func processOperator(
  _ generation: ModuleGeneration, _ definition: SyntaxDefinition, _ opDefs: inout [AnyDefNode]
) {}
func checkForUndefinedRecursiveOps(_ generation: ModuleGeneration) {}
