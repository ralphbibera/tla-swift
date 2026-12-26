import Foundation

func processAssumption(_ generation: ModuleGeneration, _ assumption: SyntaxAssumption) {}
func processTheorem(_ generation: ModuleGeneration, _ theorem: SyntaxTheorem) {}
func generateUseOrHide(
  _ generation: ModuleGeneration, _ use: SyntaxUseOrHide
) -> TopLevelNode {
  .assume(
    AssumeNode(
      id: generation.getId(), body: .opAppl(createNullNode(generation)),
      location: generation.currentModule.location))
}
