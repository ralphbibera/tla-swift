import Foundation

func generateExpression(_ generation: ModuleGeneration, _ expression: SyntaxExpression) -> ExprNode {
  .opAppl(createNullNode(generation))
}
