/// tla-ts src/liveness.ts, lines 82-118, and the two tables that getLevel shares between its calls

struct TheoremReference {
  let name: String
  let range: SourceRange
}

struct ExpandedExpression {
  let expression: Expression
  let scope: Scope?
  let name: String?
  let path: [String]
  let frames: [Expression]
  let theorem: TheoremReference?
  let argumentFreeDefinition: Definition?
  let substitutions: [Expression]
  let predicate: Expression
}

struct TemporalProperty {
  let expression: Expression
  let scope: Scope?
  let name: String
}

struct ExpandedSubstitutions {
  let expression: Expression
  let scope: Scope?
}

struct Expansion {
  var name: String? = nil
  var path: [String] = []
  var expanding: Set<ObjectIdentifier> = []
  var isSubstituted = false
  var frames: [Expression] = []
  var substitutions: [ExpandedSubstitutions] = []
}

/// The `Map<object, number>` called bindingLevels. lookupScope makes a new Closure at each lookup, so an
/// operator is known by its body and its scope. The table keeps its keys alive.
final class BindingLevels {
  private struct Key: Hashable {
    let object: ObjectIdentifier
    let scope: ObjectIdentifier?
  }

  private var levels: [Key: (level: Int, object: AnyObject, scope: Scope?)] = [:]

  func get(_ object: AnyObject, _ scope: Scope?) -> Int? {
    levels[Key(object: ObjectIdentifier(object), scope: scope.map { ObjectIdentifier($0) })]?.level
  }

  func set(_ object: AnyObject, _ scope: Scope?, _ level: Int) {
    let key = Key(object: ObjectIdentifier(object), scope: scope.map { ObjectIdentifier($0) })
    levels[key] = (level, object, scope)
  }
}

/// The `Set<Definition>` called calledDefinitions: shared, in the order in which they came.
final class CalledDefinitions {
  private(set) var items: [Definition] = []
  private var known: Set<ObjectIdentifier> = []

  func add(_ definition: Definition) {
    if known.insert(ObjectIdentifier(definition)).inserted { items.append(definition) }
  }
}
