/// tla-ts src/instances.ts, lines 39-59, 457-511 and 742: the types and tables
import Foundation

// These expression tables use WeakMap locks for workers and apiCheckLock for serial API checks.
nonisolated(unsafe) let contextualApplications = WeakSet<Expression>()

final class TrackedWeakMap<Key: AnyObject, Item> {
  private let lock = NSLock()
  private let entries = WeakMap<Key, Item>()
  private var _isEmpty = true

  var isEmpty: Bool {
    if !isEngineMultiThreaded() { return _isEmpty }
    lock.lock()
    defer { lock.unlock() }
    return _isEmpty
  }

  func get(_ key: Key) -> Item? { entries.get(key) }

  func has(_ key: Key) -> Bool { entries.has(key) }

  func set(_ key: Key, _ item: Item) {
    if isEngineMultiThreaded() {
      lock.lock()
      _isEmpty = false
      lock.unlock()
    } else {
      _isEmpty = false
    }
    entries.set(key, item)
  }
}

// TrackedWeakMap locks the flag and entries for workers. apiCheckLock serializes API checks.
nonisolated(unsafe) let substitutionFrames = TrackedWeakMap<Expression, [Expression]>()

final class Substitution {
  let frame: Expression
  let replacement: Expression

  init(frame: Expression, replacement: Expression) {
    self.frame = frame
    self.replacement = replacement
  }
}

// WeakMap locks worker access to these tables. apiCheckLock serializes API checks.
nonisolated(unsafe) let frameSubstitutions = WeakMap<Expression, () -> [Substitution]>()

nonisolated(unsafe) let substitutedExpressions = WeakMap<Expression, Substitution>()

nonisolated(unsafe) let syntheticIdentifiers = WeakSet<Expression>()

final class BoundSubstitutions {
  let lets = WeakMap<Expression, Instantiation>()
  let references = WeakMap<Expression, Expression>()
  /// One instantiation is a list of one.
  let calls = WeakMap<Expression, [Instantiation]>()
}

final class Instantiation {
  let params: [OperatorParam]
  let substitutions: OrderedMap<String, Expression>
  let identitySubstitutions: Set<String>
  let substitutedVariables: Set<String>
  let variableRanges: OrderedMap<String, SourceRange?>
  let enabledSubstitutions: WeakSet<Expression>
  let boundSubstitutions: BoundSubstitutions
  let instanceArguments: WeakSet<Expression>
  let instanceOperators: WeakSet<Expression>
  let getDefinition: (_ key: String) -> Definition?
  let getOuterDefinition: (_ key: String) -> Definition?
  let isSubstitutedConstant: (_ key: String) -> Bool
  let isParameterized: (_ key: String) -> Bool
  let addDefinition:
    (
      _ source: String, _ name: String, _ isExported: Bool,
      _ getCopy: @escaping (_ key: String) -> String?,
      _ create: (_ key: String) -> Definition, _ reservedKey: String?
    ) -> String
  let createName: (_ name: String) -> String
  let originalNames: OrderedMap<String, String>
  let frame: Expression?
  let isLocal: Bool

  init(
    params: [OperatorParam], substitutions: OrderedMap<String, Expression>,
    identitySubstitutions: Set<String>, substitutedVariables: Set<String>,
    variableRanges: OrderedMap<String, SourceRange?>, enabledSubstitutions: WeakSet<Expression>,
    boundSubstitutions: BoundSubstitutions, instanceArguments: WeakSet<Expression>,
    instanceOperators: WeakSet<Expression>, getDefinition: @escaping (String) -> Definition?,
    getOuterDefinition: @escaping (String) -> Definition?,
    isSubstitutedConstant: @escaping (String) -> Bool,
    isParameterized: @escaping (String) -> Bool,
    addDefinition:
      @escaping (
        String, String, Bool, @escaping (String) -> String?, (String) -> Definition, String?
      ) -> String,
    createName: @escaping (String) -> String, originalNames: OrderedMap<String, String>,
    frame: Expression? = nil, isLocal: Bool = false
  ) {
    self.params = params
    self.substitutions = substitutions
    self.identitySubstitutions = identitySubstitutions
    self.substitutedVariables = substitutedVariables
    self.variableRanges = variableRanges
    self.enabledSubstitutions = enabledSubstitutions
    self.boundSubstitutions = boundSubstitutions
    self.instanceArguments = instanceArguments
    self.instanceOperators = instanceOperators
    self.getDefinition = getDefinition
    self.getOuterDefinition = getOuterDefinition
    self.isSubstitutedConstant = isSubstitutedConstant
    self.isParameterized = isParameterized
    self.addDefinition = addDefinition
    self.createName = createName
    self.originalNames = originalNames
    self.frame = frame
    self.isLocal = isLocal
  }
}

let lambdaName = "LAMBDA"

enum RewriteMode { case normal, enabled, primed }

/// The `modes` map, shared by the rewrites of one instantiation.
final class RewriteModes {
  var rewrites: [RewriteMode: Rewrite] = [:]
}

/// A copy shares `copies`, `modes` and `selections`, as in tla-ts.
struct Rewrite {
  let instantiation: Instantiation
  let substitutedNames: Set<String>
  let copies: OrderedMap<String, String>
  let mode: RewriteMode
  let modes: RewriteModes
  let getReachedSubstitutions: (_ key: String) -> [(key: String, value: Expression)]
  let isUnchanged: (_ key: String) -> Bool
  var binding: CopyBinding? = nil
  var selections: WeakMap<Expression, Expression>
}

final class CopyBinding {
  var isReaching = false
}

let substitutionSuffix = "@SUBSTITUTION"

/// What createInstantiation returns.
struct InstantiationKeys {
  let getKey: (_ key: String, _ reservedKey: String?) -> String
  let getLocalKey: (_ key: String) -> String
  let getQualifiedKey: (_ key: String, _ reservedKey: String?) -> String
}

extension Definition {
  /// `{ ...definition }`
  func copy() -> Definition {
    let copy = Definition(
      kind: kind, name: name, body: body, isLocal: isLocal, isRecursive: isRecursive,
      location: location)
    copy.sourceName = sourceName
    copy.params = params
    copy.bodyRange = bodyRange
    copy.head = head
    copy.theoremRange = theoremRange
    copy.bounds = bounds
    copy.isSelfReferential = isSelfReferential
    copy.statement = statement
    copy.isLetSubstitute = isLetSubstitute
    copy.standardDefinition = standardDefinition
    return copy
  }
}

/// tla-ts src/subexpressions.ts, line 68
typealias Lookup = (_ name: String) -> Definition?

func bindNames(
  _ bound: [String: String], _ names: [String], _ rename: (_ name: String) -> String
) -> [String: String] {
  var result = bound
  for name in names { result[name] = rename(name) }
  return result
}
