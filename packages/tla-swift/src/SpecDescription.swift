/// tla-ts src/spec-description.ts

final class SpecAction {
  var name: String
  var location: SourceLocation
  var head: SourceRange?
  var body: SourceRange?
  var parameters: [(String, Value)]
  var context: [(String, Value)]
  var expression: Expression
  var scope: Scope?
  /// How a Swift program names the step.
  var programLabel: String?

  init(
    name: String, location: SourceLocation, head: SourceRange?, body: SourceRange?,
    parameters: [(String, Value)], context: [(String, Value)], expression: Expression, scope: Scope?
  ) {
    self.name = name
    self.location = location
    self.head = head
    self.body = body
    self.parameters = parameters
    self.context = context
    self.expression = expression
    self.scope = scope
  }

  func copy() -> SpecAction {
    let copy = SpecAction(
      name: name, location: location, head: head, body: body, parameters: parameters,
      context: context, expression: expression, scope: scope)
    copy.programLabel = programLabel
    return copy
  }
}

final class SpecDescription {
  var inits: [SpecAction] = []
  var actions: [SpecAction] = []
  var nextRelations: [(expression: Expression, scope: Scope?)] = []
  var temporals: [SpecAction] = []
  var isNextOverlapping = false
  var hasLiteralArgument = false
}

final class PropertyDescription {
  var invariants: [SpecAction] = []
  var impliedInits: [SpecAction] = []
  var impliedActions: [SpecAction] = []
  var impliedTemporals: [SpecAction] = []
}

final class NextItem {
  let expression: Expression
  let scope: Scope?
  let frames: [Expression]

  init(expression: Expression, scope: Scope?, frames: [Expression]) {
    self.expression = expression
    self.scope = scope
    self.frames = frames
  }
}

/// A closure that getActions is inside of, with the closures around it.
final class SplitClosure {
  let closure: Closure
  let caller: SplitClosure?

  init(closure: Closure, caller: SplitClosure?) {
    self.closure = closure
    self.caller = caller
  }
}

struct ActionLabel {
  var version: TlcVersion? = nil
  var isInitial: Bool? = nil
}

let unnamedAction = "UnnamedAction"

let builtinRange = SourceRange(
  module: "--TLA+ BUILTINS--", start: Point(line: 0, column: 0), end: Point(line: 0, column: 0))

/// tla-ts src/environment.ts
struct InstanceAction {
  let name: String
  let location: SourceLocation
  let head: SourceRange?
  let body: SourceRange?
}
