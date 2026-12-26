import Foundation

public enum ActionStatistics: String {
  case basic
  case full
}

/// One next-state action the simulation counts.
struct ActionFlowAction {
  let name: String?
  let label: String
  let location: Location?
  let context: [(String, Value)]

  var isNamed: Bool { name != nil }
}

struct ActionFlow {
  let statistics: ActionStatistics
  let actions: [ActionFlowAction]
  let initCount: Int
  let actionStats: [Double]
}

private struct ActionVertex {
  let action: ActionFlowAction
  let isInitPredicate: Bool
}

private struct ActionFlowGraphSnapshot {
  let vertices: [ActionVertex]
  let actionStats: [Double]
}

// TLC's DotActionWriter declares p0 twice and never p1.
private let dotHeader =
  "digraph ActionGraph {\nnodesep=0.35;\nsubgraph cluster_legend {\nlabel = \"Coverage\";\nnode [shape=point] {\nd0 [style = invis];\nd1 [style = invis];\np0 [style = invis];\np0 [style = invis];\n}\nd0 -> d1 [label=unseen, color=\"green\", style=dotted]\np0 -> p1 [label=seen]\n}\n"

private func getNameOfDefault(_ action: ActionFlowAction) -> String {
  action.isNamed ? action.name! : "<\(action.label)>"
}

private func writeAction(_ vertex: ActionVertex, id: Int) -> String {
  let suffix = vertex.isInitPredicate ? "\",style = filled]" : "\"]"
  return "\(id) [shape=box,label=\"\(getNameOfDefault(vertex.action))\(suffix)\n"
}

private func shortestDouble(_ value: Double) -> String {
  var text = String(format: "%.15g", value)
  if text.hasSuffix(".0") { text.removeLast(2) }
  return text
}

/// Java's `Double#toString`, which TLC's summary uses for edge weights.
func toJavaString(_ value: Double) -> String {
  let magnitude = abs(value)
  if value == 0 { return "0.0" }
  if magnitude >= 1e-3 && magnitude < 1e7 {
    let text = shortestDouble(value)
    return text.contains(".") ? text : text + ".0"
  }
  var text = String(format: "%.15e", value)
  let parts = text.split(separator: "e")
  var mantissa = String(parts[0])
  while mantissa.hasSuffix("0") && !mantissa.hasSuffix(".0") { mantissa.removeLast() }
  if mantissa.hasSuffix(".") { mantissa += "0" }
  if !mantissa.contains(".") { mantissa += ".0" }
  var exponent = String(parts.count > 1 ? parts[1] : "0")
  if exponent.hasPrefix("+") { exponent.removeFirst() }
  if let first = exponent.first, first == "-" {
    exponent.removeFirst()
    while exponent.count > 1 && exponent.hasPrefix("0") { exponent.removeFirst() }
    exponent = "-" + exponent
  } else {
    while exponent.count > 1 && exponent.hasPrefix("0") { exponent.removeFirst() }
  }
  return "\(mantissa)E\(exponent)"
}

// TLC rounds the shortest decimal form of a double (BigDecimal#valueOf), not its binary value.
private func roundHalfUp(_ weight: Double) -> Double {
  let text = shortestDouble(weight)
  let parts = text.split(separator: ".", omittingEmptySubsequences: false)
  let whole = Int(parts.first.map(String.init) ?? "0") ?? 0
  var fraction = parts.count > 1 ? String(parts[1]) : ""
  if fraction == "0" { fraction = "" }
  while fraction.count < 2 { fraction += "0" }
  let hundredths = Int(fraction.prefix(2)) ?? 0
  let third = fraction.count > 2 ? Array(fraction)[2] : nil
  let round = third.map { $0 >= "5" } ?? false ? 1 : 0
  return Double(whole * 100 + hundredths + round) / 100
}

private func writeEdges(_ snapshot: ActionFlowGraphSnapshot) -> String {
  let length = snapshot.vertices.count
  var text = ""
  for from in 0..<length {
    for target in 0..<length {
      let count = snapshot.actionStats[from * length + target]
      if count > 0 {
        let weight = roundHalfUp(log10(log10(count + 1) + 1))
        text += "\(from) -> \(target)[penwidth=\(toJavaString(weight))];\n"
      } else if !snapshot.vertices[target].isInitPredicate {
        text += "\(from) -> \(target)[color=\"green\",style=dotted];\n"
      }
    }
  }
  return text
}

private func getContextLabel(_ context: [(String, Value)]) -> String {
  "[" + context.reversed().map { "\($0.0)->\($0.1.description)" }.joined(separator: ", ") + "]"
}

private func getActionFlowGraphSnapshot(
  _ flow: ActionFlow, contexts: String
) -> ActionFlowGraphSnapshot {
  let vertices = flow.actions.enumerated().map { id, action in
    ActionVertex(
      action: action, isInitPredicate: id < flow.initCount && action.isNamed)
  }
  if contexts == "keep" { return ActionFlowGraphSnapshot(vertices: vertices, actionStats: flow.actionStats) }
  var reduced: [ActionVertex] = []
  var definitions: [String?: Int] = [:]
  let distinctIds = vertices.map { vertex -> Int in
    let definition = vertex.action.location?.description
    if let known = definitions[definition] { return known }
    definitions[definition] = reduced.count
    reduced.append(vertex)
    return reduced.count - 1
  }
  let length = vertices.count
  var actionStats = [Double](repeating: 0, count: reduced.count * reduced.count)
  for origin in 0..<length {
    for next in 0..<length {
      actionStats[distinctIds[origin] * reduced.count + distinctIds[next]] +=
        flow.actionStats[origin * length + next]
    }
  }
  return ActionFlowGraphSnapshot(vertices: reduced, actionStats: actionStats)
}

private func getActionFlowGraphFull(_ flow: ActionFlow) -> String {
  let snapshot = getActionFlowGraphSnapshot(flow, contexts: "keep")
  var clusters: [String: [Int]] = [:]
  var clusterOrder: [String] = []
  for (id, vertex) in snapshot.vertices.enumerated() {
    let context = getContextLabel(vertex.action.context)
    if clusters[context] == nil {
      clusters[context] = []
      clusterOrder.append(context)
    }
    clusters[context]!.append(id)
  }
  var text = dotHeader
  for context in getHashMapOrder(clusterOrder, getJavaHashCode) {
    let ids = clusters[context]!
    let hash = getJavaHashCode(context)
    let absolute: Int32 = hash < 0 ? 0 &- hash : hash
    text += "subgraph cluster_\(absolute) {\ncolor=\"white\"\nlabel=\"\(context)\"\n"
    for id in getHashMapOrder(ids, { Int32(truncatingIfNeeded: $0) }) {
      text += writeAction(snapshot.vertices[id], id: id)
    }
    text += "}\n"
  }
  return text + writeEdges(snapshot) + "}"
}

private func getActionFlowGraphBasic(_ flow: ActionFlow) -> String {
  let snapshot = getActionFlowGraphSnapshot(flow, contexts: "reduce")
  let vertices = snapshot.vertices.enumerated().map { id, vertex in writeAction(vertex, id: id) }.joined()
  return dotHeader + vertices + writeEdges(snapshot) + "}"
}

func getActionFlowGraph(_ flow: ActionFlow) -> String {
  flow.statistics == .basic ? getActionFlowGraphBasic(flow) : getActionFlowGraphFull(flow)
}
