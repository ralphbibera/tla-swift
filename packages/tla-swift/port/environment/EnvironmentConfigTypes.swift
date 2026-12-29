/// tla-ts src/environment-config.ts, lines 34-86, and the state that the functions inside applyConfig share

struct CopySource {
  let source: String
  let prefix: Int
  let getCopy: (_ key: String) -> String?
  /// Shared by every copy of one LET.
  let letCopies: SharedList<Definition>?
}

struct ConfigName {
  let name: String
  var module: String? = nil
}

struct ConfigRow {
  let args: [ConfigValue]
  let value: ConfigValue
}

struct ConfigTable {
  let name: String
  let module: String?
  var rows: [ConfigRow]
}

/// The maps are shared: applyConfig changes definitions and builtins in place.
struct LinkedSpecification {
  let root: LinkedModule
  let rootKeys: OrderedMap<String, String>
  let moduleSymbols: OrderedMap<String, any Symbols>
  let definitions: OrderedMap<String, Definition>
  let assumptions: [Assumption]
  let builtins: OrderedMap<String, Builtin>
  let copySources: OrderedMap<String, CopySource>
  let exportedCopies: OrderedSet<String>
  let standardAliasBodies: [Expression]
  let operatorConstants: OrderedMap<String, Value>
  let javaValues: [(body: Expression, value: Value)]
  let order: TlcOrder
}

struct AppliedConfig {
  let constants: OrderedMap<String, Value>
  let bodyValues: WeakMap<Expression, Value>
  let substitutions: OrderedMap<String, String>
  let overriddenOperatorConstants: OrderedMap<String, Declaration>
  let configuredDefinitions: OrderedMap<String, Definition>
}

/// The constants of applyConfig that its inner functions read, filled in the order of the TypeScript.
final class ConfigApplication {
  let config: ModelConfig
  let linked: LinkedSpecification
  var declaredConstants = OrderedSet<String>()
  var plainKeys = OrderedSet<String>()
  let tables = OrderedMap<String, ConfigTable>()
  var lastSubstitutions: [ConfigSubstitution] = []
  var overrides = OrderedMap<String, String>()
  let constants = OrderedMap<String, Value>()
  let bodyValues = WeakMap<Expression, Value>()
  let configuredDefinitions = OrderedMap<String, Definition>()
  var constantOrder = OrderedSet<String>()
  var values = OrderedMap<String, ConstantAssignment>()
  let substitutions = OrderedMap<String, String>()
  let rootSubstituted = OrderedSet<String>()
  var rootOverridden = OrderedSet<String>()

  init(_ config: ModelConfig, _ linked: LinkedSpecification) {
    self.config = config
    self.linked = linked
  }
}
