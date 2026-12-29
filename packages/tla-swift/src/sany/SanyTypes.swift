/// The interfaces of tla-ts src/sany that more than one file here reads.

// generator.ts
struct SanySpecification {
  let root: ModuleNode
  let modules: [ModuleNode]
  let messages: [SanyMessage]
}

struct SanyGenerationOptions {
  var onAnalyze: ((_ name: String) -> Void)? = nil
  var onModule: ((_ module: ModuleNode, _ messages: SanyMessageList) throws -> Void)? = nil
  var version: TlcVersion? = nil
}

// generator-expressions.ts
struct BoundSymbols {
  var bounded: [[FormalParamNode]]
  var tupleOrs: [Bool]
  var ranges: [ExprNode]
}

// levels.ts
/// The messages of one level check, which every function of the check adds to.
final class SanyMessageList {
  var items: [SanyMessage]

  init(_ items: [SanyMessage] = []) { self.items = items }
}

struct SanyLevelCheck {
  let messages: SanyMessageList
  let isTlc174: Bool
}

struct ConstraintSource {
  let levelConstraints: OrderedMap<SymbolNode, Int>
  let argLevelConstraints: OrderedMap<String, ArgLevelConstraint>
  let argLevelParams: OrderedMap<String, ArgLevelParam>
}

// parse.ts
struct ParsedSource {
  var text: String
  var module: Module
  var tokens: [Token]
}

struct SanyDependencies {
  var extendees: [String]
  var instancees: [String]
}

struct ParsedSanySource {
  var text: String
  var module: Module
  var tokens: [Token]
  var dependencies: SanyDependencies
}

struct SanyParseOptions {
  var rootFileName: String? = nil
  var rootFilePath: String? = nil
  var onParse: ((_ name: String) throws -> Void)? = nil
  var version: TlcVersion? = nil
  var rootExtendees: [String]? = nil
  var parsedSources: OrderedMap<String, ParsedSource>? = nil
}

// xml.ts
struct XmlElement {
  var tag: String
  var text: String? = nil
  var cdata: String? = nil
  var children: [XmlElement]
}

enum ContextNode {
  case symbol(SymbolNode)
  case theorem(TheoremNode)
  case assume(AssumeNode)
}

/// JavaFrame and JavaExpressionCall, which also has nullType and nullValue.
struct JavaFrame {
  var at: String
  var failedFor: String? = nil
  var nullType: String? = nil
  var nullValue: String? = nil
}

struct SubstInCalls {
  let subst: JavaFrame
  let body: JavaFrame
  let from: JavaFrame
  let to: JavaFrame
}

struct XmlExportOptions {
  var version: TlcVersion = .master
  var isRestricted = false
  var isUncommented = false
  var isTerse = false
}

// generator-definitions.ts
/// The definitions of one LET or DEFINE, to which every process function adds; nil at the top level of a module.
final class DefinitionList {
  var items: [AnyDefNode] = []
}

final class InstanceList {
  var items: [InstanceNode] = []
}
