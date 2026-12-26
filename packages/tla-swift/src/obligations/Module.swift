import Foundation

enum MutationMode {
  case use
  case hide
}

enum ModuleUnitKind {
  case constants([(name: String, shape: Int)])
  case recursives([(name: String, shape: Int)])
  case variables([String])
  case definition(
    definition: Defn, whereDefined: ObligationWhereDefined, visibility: ObligationVisibility,
    isLocal: Bool)
  case axiom(name: String?, expression: Expr)
  case theorem(name: String?, sequent: Sequent, axiomCount: Int, proof: Proof)
  case submod(Mule)
  case mutate(mode: MutationMode, usable: Usable)
  case anoninst(instance: InstanceDefinition, isLocal: Bool)
}

struct ModuleUnit {
  var kind: ModuleUnitKind
  var location: Locus?
}

struct Mule {
  var name: String
  var extendees: [String]
  var extendeeLocations: [Locus]?
  var body: [ModuleUnit]
  var isImportant: Bool
  var isStandard: Bool?
  var depth: Int?
  var location: Locus?
}
