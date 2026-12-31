import Foundation

/// Rules about one state, which are checked together as if they had a file of their own.
struct SilRuleGroup {
  enum State: Hashable {
    case type(String)
    case globals
    /// Rules about plain values, which need no state.
    case values
  }
  let state: State
  var rules: [String] = []

  var title: String {
    switch state {
    case .type(let name): return "the rules about \(name)"
    case .globals: return "the rules about global variables"
    case .values: return "the rules about plain values"
    }
  }
  var names: String { rules.joined(separator: ", ") }
  /// A folder name for the files of this group.
  var folder: String {
    switch state {
    case .type(let name): return SilTranslator.identifier(name)
    case .globals: return "Globals"
    case .values: return "Values"
    }
  }
}

/// Splits the rules by the state that they are about, in the order of the file. A constraint without
/// parameters limits every state.
// Deviation from tla-ts: it searches the instances of all classes at once. Here a type is checked
// as in a file of its own, and a note names the variables that other code can change.
func groupRules(_ module: SilModule, _ tags: SilTags) -> [SilRuleGroup] {
  let candidates = callableFunctions(module)
  let memory = SilTranslator(module)
  func find(_ name: String) -> SilFunction? {
    let found = candidates.filter { SilTranslator.identifier(silWithoutArguments($0.name)) == name }
    return found.first { !$0.name.contains(".") } ?? found.first
  }
  /// The state of a rule, or nil for a constraint on all of them.
  func state(_ name: String) -> SilRuleGroup.State? {
    guard let rule = find(name) else { return .values }
    if case .contract(let contract) = tags.properties[name] {
      guard let target = find(contract.target) else { return .values }
      if target.name.contains("."), let type = silParameters(target).last?.type {
        return .type(type)
      }
      return memory.usesGlobals(rule.symbol) || memory.usesGlobals(target.symbol)
        ? .globals : .values
    }
    guard let first = silParameters(rule).first else {
      return tags.properties[name] == .constraint ? nil : .globals
    }
    guard takesPlainValues(rule, in: module) else { return .type(first.type) }
    return memory.usesGlobals(rule.symbol) || rule.name.hasSuffix("(before:)") ? .globals : .values
  }
  let states = tags.rules.map { (name: $0, state: state($0)) }
  var groups: [SilRuleGroup] = []
  for state in states.compactMap(\.state) + (tags.linearizable.map { [.type($0)] } ?? [])
  where !groups.contains(where: { $0.state == state }) {
    groups.append(SilRuleGroup(state: state))
  }
  for (index, group) in groups.enumerated() {
    let own = states.filter { $0.state == group.state }.map(\.name)
    // Only a search of the calls of a type or of the global variables can be limited.
    let isLimited = group.state != .values && !own.isEmpty
    groups[index].rules = states.filter { item in
      item.state.map { $0 == group.state } ?? isLimited
    }.map(\.name)
  }
  return groups
}

extension SilTags {
  /// The tags that matter for one group.
  func only(_ group: SilRuleGroup) -> SilTags {
    var tags = self
    tags.rules = group.rules
    tags.otherRules = Set(rules).subtracting(group.rules)
    for case .leadsTo(let target) in properties.values { tags.otherRules.insert(target) }
    tags.properties = properties.filter { group.rules.contains($0.key) }
    if let name = linearizable, group.state != .type(name) { tags.linearizable = nil }
    if group.state != .globals { tags.initial = [:] }
    return tags
  }
}
