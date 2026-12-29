/// tla-ts src/tlc/action-graph.ts
import Foundation

enum ActionStatistics: String {
  case basic
  case full
}

struct ActionFlow {
  var statistics: ActionStatistics
  var actions: [SpecAction]
  var initCount: Int
  var actionStats: [Double]
}

private struct ActionVertex {
  let action: SpecAction
  let isInitPredicate: Bool
}

private struct ActionFlowGraphSnapshot {
  let vertices: [ActionVertex]
  let actionStats: [Double]
}

// TLC's DotActionWriter declares p0 twice and never p1.
private let actionGraphDotHeader =
  "digraph ActionGraph {\nnodesep=0.35;\nsubgraph cluster_legend {\nlabel = \"Coverage\";\nnode [shape=point] {\nd0 [style = invis];\nd1 [style = invis];\np0 [style = invis];\np0 [style = invis];\n}\nd0 -> d1 [label=unseen, color=\"green\", style=dotted]\np0 -> p1 [label=seen]\n}\n"

private func getNameOfDefault(_ action: SpecAction) throws -> String {
  isNamedAction(action) ? action.name : "<\(try getActionLabel(action))>"
}

private func writeAction(_ vertex: ActionVertex, _ id: Int) throws -> String {
  "\(id) [shape=box,label=\"\(try getNameOfDefault(vertex.action))\(vertex.isInitPredicate ? "\",style = filled]" : "\"]")\n"
}

// TLC rounds the shortest decimal form of a double (BigDecimal#valueOf), not its binary value.
private func roundHalfUp(_ weight: Double) -> Double {
  let parts = getNumberText(weight).components(separatedBy: ".")
  let whole = parts[0]
  let fraction = parts.count > 1 ? Array(parts[1].utf8) : []
  var hundredthsBytes = Array(fraction.prefix(2))
  while hundredthsBytes.count < 2 { hundredthsBytes.append(UInt8(ascii: "0")) }
  let hundredths = Double(String(decoding: hundredthsBytes, as: UTF8.self)) ?? 0
  let roundUp = fraction.count > 2 && fraction[2] >= UInt8(ascii: "5") ? 1.0 : 0.0
  return ((Double(whole) ?? .nan) * 100 + hundredths + roundUp) / 100
}

private func writeEdges(_ snapshot: ActionFlowGraphSnapshot) throws -> String {
  let length = snapshot.vertices.count
  var text = ""
  for from in 0..<length {
    for target in 0..<length {
      let count = snapshot.actionStats[from * length + target]
      if count > 0 {
        let weight = roundHalfUp(log10(log10(count + 1) + 1))
        text += "\(from) -> \(target)[penwidth=\(try toJavaString(weight))];\n"
      } else if !snapshot.vertices[target].isInitPredicate {
        text += "\(from) -> \(target)[color=\"green\",style=dotted];\n"
      }
    }
  }
  return text
}

private func getContextLabel(_ context: [(String, Value)]) throws -> String {
  let body = try context.reversed().map { "\($0.0)->\(try formatValue($0.1))" }
    .joined(separator: ", ")
  return "[\(body)]"
}

private func getActionFlowGraphSnapshot(_ flow: ActionFlow, _ keepContexts: Bool)
  -> ActionFlowGraphSnapshot
{
  let vertices = flow.actions.enumerated().map { id, action in
    ActionVertex(action: action, isInitPredicate: id < flow.initCount && isNamedAction(action))
  }
  if keepContexts {
    return ActionFlowGraphSnapshot(vertices: vertices, actionStats: flow.actionStats)
  }
  var reduced: [ActionVertex] = []
  let definitions = OrderedMap<String?, Int>()
  let distinctIds = vertices.map { vertex -> Int in
    let definition = vertex.action.location.range.map(formatRange)
    if let known = definitions.get(definition) { return known }
    definitions.set(definition, reduced.count)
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

private func getActionFlowGraphFull(_ flow: ActionFlow) throws -> String {
  let snapshot = getActionFlowGraphSnapshot(flow, true)
  let clusters = OrderedMap<String, [Int]>()
  for (id, vertex) in snapshot.vertices.enumerated() {
    let context = try getContextLabel(vertex.action.context)
    if var cluster = clusters.get(context) {
      cluster.append(id)
      clusters.set(context, cluster)
    } else {
      clusters.set(context, [id])
    }
  }
  var text = actionGraphDotHeader
  let orderedContexts = getHashMapOrder(
    clusters.entries.map(\.key), { getJavaHashCode(TlaString.get($0)) })
  for context in orderedContexts {
    guard let ids = clusters.get(context) else { continue }
    // TLC uses Java's Math#abs, which leaves Integer.MIN_VALUE negative.
    let hash = getJavaHashCode(TlaString.get(context))
    let clusterId = hash == Int32.min ? hash : abs(hash)
    text += "subgraph cluster_\(clusterId) {\ncolor=\"white\"\nlabel=\"\(context)\"\n"
    for id in getHashMapOrder(ids, { Int32(truncatingIfNeeded: $0) }) {
      text += try writeAction(snapshot.vertices[id], id)
    }
    text += "}\n"
  }
  return "\(text)\(try writeEdges(snapshot))}"
}

private func getActionFlowGraphBasic(_ flow: ActionFlow) throws -> String {
  let snapshot = getActionFlowGraphSnapshot(flow, false)
  let vertices = try snapshot.vertices.enumerated().map { id, vertex in
    try writeAction(vertex, id)
  }.joined()
  return "\(actionGraphDotHeader)\(vertices)\(try writeEdges(snapshot))}"
}

func getActionFlowGraph(_ flow: ActionFlow) throws -> String {
  flow.statistics == .basic ? try getActionFlowGraphBasic(flow) : try getActionFlowGraphFull(flow)
}
