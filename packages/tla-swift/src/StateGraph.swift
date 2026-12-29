/// tla-ts src/state-graph.ts
import Foundation

struct GraphState {
  // TLC's DotStateWriter evaluates the VIEW each time it fingerprints a state.
  let getFingerprint: () throws -> UInt64
  var level: Int
  let getRecord: () throws -> StateRecord
  let getAlias: () throws -> StateRecord?
  var getView: (() throws -> Value?)? = nil
}

struct GraphAction {
  let name: String
  let signature: String
  let label: String
}

struct StateGraph {
  let addInitialState: (GraphState) throws -> Void
  let addStep: (GraphState, GraphState, GraphAction?) throws -> Void
}

final class StateWriter {
  private let _writeInitialState: (GraphState) throws -> Void
  private let _writeSuccessor: (GraphState, GraphState, Bool, GraphAction?) throws -> Void
  private let _writeUnlabeledSuccessor: (GraphState, GraphState, Bool) throws -> Void
  private let _writeConstrained: (GraphState, GraphState, GraphAction?, String) throws -> Void
  private let _writeStuttering: (GraphState) throws -> Void
  private let _close: () throws -> Void

  fileprivate init(
    writeInitialState: @escaping (GraphState) throws -> Void,
    writeSuccessor: @escaping (GraphState, GraphState, Bool, GraphAction?) throws -> Void,
    writeUnlabeledSuccessor: @escaping (GraphState, GraphState, Bool) throws -> Void,
    writeConstrained: @escaping (GraphState, GraphState, GraphAction?, String) throws -> Void,
    writeStuttering: @escaping (GraphState) throws -> Void,
    close: @escaping () throws -> Void
  ) {
    _writeInitialState = writeInitialState
    _writeSuccessor = writeSuccessor
    _writeUnlabeledSuccessor = writeUnlabeledSuccessor
    _writeConstrained = writeConstrained
    _writeStuttering = writeStuttering
    _close = close
  }

  func writeInitialState(_ state: GraphState) throws {
    try _writeInitialState(state)
  }

  func writeSuccessor(
    _ state: GraphState,
    _ successor: GraphState,
    _ isSeen: Bool,
    _ action: GraphAction?
  ) throws {
    try _writeSuccessor(state, successor, isSeen, action)
  }

  func writeUnlabeledSuccessor(
    _ state: GraphState,
    _ successor: GraphState,
    _ isSeen: Bool
  ) throws {
    try _writeUnlabeledSuccessor(state, successor, isSeen)
  }

  func writeConstrained(
    _ state: GraphState,
    _ successor: GraphState,
    _ action: GraphAction?,
    _ constraint: String
  ) throws {
    try _writeConstrained(state, successor, action, constraint)
  }

  func writeStuttering(_ state: GraphState) throws {
    try _writeStuttering(state)
  }

  func close() throws {
    try _close()
  }
}

enum DumpPiece {
  case text(String)
  case bytes([UInt8])
}

typealias WriteFile = ((String, DumpPiece) throws -> Void)?

/// `files.writeFile` takes `string | Uint8Array` in tla-ts.
func getDumpWriteFile(_ files: FileSystem) -> WriteFile {
  files.writeFile.map { writeFile in
    { path, content in
      switch content {
      case .text(let text): try writeFile(path, Array(text.utf8))
      case .bytes(let bytes): try writeFile(path, bytes)
      }
    }
  }
}

private let pieceLength = 1 << 20
// Deviation from TLC: it writes a dump of any length, but Node's writeSync refuses a longer buffer.
private let maxDumpBytes = 2_147_483_647

private final class DumpText {
  private var pieces: [[UInt8]] = []
  private var texts: [String] = []
  private var textLength = 0
  private var byteCount = 0

  func append(_ text: String) throws {
    texts.append(text)
    textLength += text.utf16.count
    if textLength < pieceLength { return }
    let piece = Array(texts.joined().utf8)
    texts = []
    textLength = 0
    pieces.append(piece)
    byteCount += piece.count
    if byteCount > maxDumpBytes { throw TlaDumpSizeError(maxDumpBytes) }
  }

  func getPieces() -> [DumpPiece] {
    pieces.map { .bytes($0) } + [.text(texts.joined())]
  }
}

private func createDumpText() -> DumpText {
  DumpText()
}

private func joinPieces(_ pieces: [DumpPiece]) throws -> DumpPiece {
  var allText = true
  for piece in pieces {
    if case .bytes = piece {
      allText = false
      break
    }
  }
  if allText {
    return .text(
      pieces.map { piece in
        if case .text(let text) = piece { return text }
        return ""
      }.joined()
    )
  }
  let encoded = pieces.map { piece -> [UInt8] in
    switch piece {
    case .text(let text): return Array(text.utf8)
    case .bytes(let bytes): return bytes
    }
  }
  var byteCount = 0
  for piece in encoded {
    byteCount += piece.count
    if byteCount > maxDumpBytes { throw TlaDumpSizeError(maxDumpBytes) }
  }
  if encoded.count == 1 { return .bytes(encoded[0]) }
  var bytes: [UInt8] = []
  bytes.reserveCapacity(byteCount)
  for piece in encoded { bytes.append(contentsOf: piece) }
  return .bytes(bytes)
}

private let colorScheme = "paired12"

private func isJsWhitespace(_ scalar: Unicode.Scalar) -> Bool {
  switch scalar.value {
  case 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x20, 0xa0, 0x1680, 0x2000...0x200a,
    0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff:
    return true
  default:
    return false
  }
}

private func trimJs(_ text: String) -> String {
  let scalars = Array(text.unicodeScalars)
  var start = 0
  while start < scalars.count && isJsWhitespace(scalars[start]) { start += 1 }
  var end = scalars.count
  while end > start && isJsWhitespace(scalars[end - 1]) { end -= 1 }
  return String(String.UnicodeScalarView(scalars[start..<end]))
}

private func escapeDotString(_ text: String) -> String {
  trimJs(
    text
      .replacingOccurrences(of: "\\", with: "\\\\", options: .literal)
      .replacingOccurrences(of: "\"", with: "\\\"", options: .literal)
  )
}

private func getLabelRecord(_ state: GraphState) throws -> StateRecord {
  if let alias = try state.getAlias() { return alias }
  return try state.getRecord()
}

private func toDotLabel(_ text: String) -> String {
  escapeDotString(text).replacingOccurrences(of: "\n", with: "\\n", options: .literal)
}

private func createPlainWriter(_ dump: StateDump, _ writeFile: WriteFile) -> StateWriter {
  let text = createDumpText()
  var stateCount = 0
  let writeState: (GraphState) throws -> Void = { state in
    stateCount += 1
    try text.append("State \(stateCount):\n\(try formatState(try state.getRecord()))\n")
  }
  let writeSuccessor: (GraphState, GraphState, Bool) throws -> Void = { _, successor, isSeen in
    if !isSeen { try writeState(successor) }
  }
  return StateWriter(
    writeInitialState: writeState,
    writeSuccessor: { state, successor, isSeen, _ in try writeSuccessor(state, successor, isSeen) },
    writeUnlabeledSuccessor: writeSuccessor,
    writeConstrained: { _, _, _, _ in },
    writeStuttering: writeState,
    close: { try writeFile?(dump.path, try joinPieces(text.getPieces())) }
  )
}

private func getGraphHeader(
  _ prefix: String,
  _ isColorized: Bool?,
  _ version: TlcVersion?
) -> String {
  [
    "\(prefix)digraph DiskGraph {\n",
    version == .v174 ? "" : "node [shape=box,style=rounded]\n",
    isColorized == true ? "edge [colorscheme=\"\(colorScheme)\"]\n" : "",
    "nodesep=0.35;\n",
    "subgraph cluster_graph {\n",
    "color=\"white\";\n",
  ].joined()
}

func getDotHeader(_ dump: StateDump, _ version: TlcVersion?) -> String {
  getGraphHeader("strict ", dump.colorize, version)
}

private final class DotWriter {
  private let dump: StateDump
  private let writeFile: WriteFile
  private let is174: Bool
  private let text = createDumpText()
  private let maxLength: Int?
  private var length: Int
  private var stateCount = 0
  private let ranks = OrderedMap<Int, OrderedSet<UInt64>>()
  private let colors = OrderedMap<String, Int>()
  // Deviation from TLC: it keys an edge by the XOR of its fingerprints, which merges distinct edges.
  private var edges = Set<String>()

  init(
    _ dump: StateDump,
    _ writeFile: WriteFile,
    _ version: TlcVersion?,
    _ header: String
  ) throws {
    self.dump = dump
    self.writeFile = writeFile
    is174 = version == .v174
    maxLength = dump.maxLength
    length = header.utf16.count
    try text.append(header)
  }

  private func addLine(_ line: String) throws {
    length += line.utf16.count
    if let maxLength, length > maxLength { throw TlaDumpLimitError(maxLength, stateCount) }
    try text.append(line)
  }

  private func isDuplicate(_ source: UInt64, _ target: UInt64) -> Bool {
    if dump.strict != true { return false }
    let key = "\(Int64(bitPattern: source)) \(Int64(bitPattern: target))"
    if edges.contains(key) { return true }
    edges.insert(key)
    return false
  }

  private func addRank(_ state: GraphState) throws {
    let rank = ranks.get(state.level) ?? OrderedSet<UInt64>()
    rank.add(try state.getFingerprint())
    ranks.set(state.level, rank)
  }

  private func getColor(_ action: GraphAction?) -> Int {
    guard let action else { return 1 }
    let color = colors.get(action.name) ?? colors.size + 2
    colors.set(action.name, color)
    return color
  }

  private func getLegend() -> String {
    let orderedNames = getHashMapOrder(colors.entries.map { $0.key }) { name in
      getJavaHashCode(TlaString.get(name))
    }
    var parts = [
      "subgraph cluster_legend {graph[style=bold];label = \"Next State Actions\" style=\"solid\"\n",
      "node [ labeljust=\"l\",colorscheme=\"\(colorScheme)\",style=filled,shape=record ]\n",
    ]
    for name in orderedNames {
      let nodeId = name.replacingOccurrences(of: "!", with: ":", options: .literal)
      let color = colors.get(name) ?? 1
      parts.append("\(nodeId) [label=\"\(name)\",fillcolor=\(color)]\n")
    }
    parts.append("}")
    return parts.joined()
  }

  private func getEnding() -> String {
    let orderedLevels = getHashMapOrder(ranks.entries.map { $0.key }) { level in
      Int32(truncatingIfNeeded: level)
    }
    var parts: [String] = []
    for level in orderedLevels {
      guard let rank = ranks.get(level) else { continue }
      let orderedFingerprints = getHashMapOrder(rank) { fingerprint in
        getLongHash(Int64(bitPattern: fingerprint))
      }
      let joined = orderedFingerprints.map { "\(Int64(bitPattern: $0));" }.joined()
      parts.append("{rank = same; \(joined)}\n")
    }
    parts.append("}\n")
    if dump.colorize == true && colors.size > 1 { parts.append(getLegend()) }
    parts.append("}")
    return parts.joined()
  }

  private func writeSnapshot() throws {
    if dump.snapshot != true { return }
    let path = dump.path.replacingOccurrences(of: ".dot", with: "_snapshot.dot", options: .literal)
    try writeFile?(path, try joinPieces(text.getPieces() + [.text(getEnding())]))
  }

  private func writeEdge(
    _ state: GraphState,
    _ successor: GraphState,
    _ isSeen: Bool,
    _ isLabeled: Bool,
    _ action: GraphAction? = nil,
    _ constraint: String? = nil
  ) throws {
    let target = try successor.getFingerprint()
    let source = try state.getFingerprint()
    if isDuplicate(source, target) { return }
    let color = dump.colorize == true ? String(getColor(action)) : "black"
    let name =
      dump.actionLabels == true
      ? (action.map { escapeDotString(is174 ? $0.name : $0.signature) } ?? "")
      : ""
    let label = constraint == nil ? name : "\(name)\n\(constraint!)"
    let attributes =
      isLabeled ? " [label=\"\(label)\",color=\"\(color)\",fontcolor=\"\(color)\"]" : ""
    try addLine("\(Int64(bitPattern: source)) -> \(Int64(bitPattern: target))\(attributes);\n")
    if !isSeen {
      stateCount += 1
      let tooltip =
        is174 ? "" : ",tooltip=\"\(toDotLabel(try formatState(try successor.getRecord())))\""
      let alias = try successor.getAlias()
      let isDiffed = dump.isDiffTrace == true && !is174
      // TLC diffs a successor that its ALIAS leaves as it is against the predecessor as it is.
      let previous: StateRecord? =
        !isDiffed ? nil : (alias == nil ? try state.getRecord() : try getLabelRecord(state))
      let innerLabel = try formatState(alias ?? successor.getRecord(), previous)
      let fill = constraint == nil ? "" : ",style = filled, fillcolor=lightyellow"
      try addLine(
        "\(Int64(bitPattern: target)) [label=\"\(toDotLabel(innerLabel))\"\(tooltip)\(fill)];\n"
      )
    }
    try addRank(state)
    try writeSnapshot()
  }

  func asStateWriter() -> StateWriter {
    StateWriter(
      writeInitialState: { state in
        self.stateCount += 1
        let fingerprint = try state.getFingerprint()
        let label = toDotLabel(try formatState(try getLabelRecord(state)))
        try self.addLine("\(Int64(bitPattern: fingerprint)) [label=\"\(label)\",style = filled]\n")
        try self.addRank(state)
        try self.writeSnapshot()
      },
      writeSuccessor: { state, successor, isSeen, action in
        try self.writeEdge(state, successor, isSeen, true, action)
      },
      writeUnlabeledSuccessor: { state, successor, isSeen in
        try self.writeEdge(state, successor, isSeen, false)
      },
      writeConstrained: { state, successor, action, constraint in
        try self.writeEdge(state, successor, false, true, action, constraint)
      },
      writeStuttering: { state in
        if !(self.is174 || self.dump.stuttering == true) { return }
        let target = try state.getFingerprint()
        let source = try state.getFingerprint()
        if self.isDuplicate(source, target) { return }
        let style = self.is174 ? "" : ",color=\"lightgray\""
        try self.addLine(
          "\(Int64(bitPattern: source)) -> \(Int64(bitPattern: target)) [style=\"dashed\"\(style)];\n"
        )
        try self.addRank(state)
        try self.writeSnapshot()
      },
      close: {
        if let maxLength = self.maxLength, self.length > maxLength { return }
        try self.writeFile?(
          self.dump.path,
          try joinPieces(self.text.getPieces() + [.text(self.getEnding())])
        )
      }
    )
  }
}

private func createDotWriter(
  _ dump: StateDump,
  _ writeFile: WriteFile,
  _ version: TlcVersion?,
  _ header: String
) throws -> StateWriter {
  try DotWriter(dump, writeFile, version, header).asStateWriter()
}

func createGraphWriter(_ graph: StateGraph, _ writer: StateWriter?) -> StateWriter {
  StateWriter(
    writeInitialState: { state in
      try graph.addInitialState(state)
      try writer?.writeInitialState(state)
    },
    writeSuccessor: { state, successor, isSeen, action in
      try graph.addStep(state, successor, action)
      try writer?.writeSuccessor(state, successor, isSeen, action)
    },
    writeUnlabeledSuccessor: { state, successor, isSeen in
      try graph.addStep(state, successor, nil)
      try writer?.writeUnlabeledSuccessor(state, successor, isSeen)
    },
    writeConstrained: { state, successor, action, constraint in
      try writer?.writeConstrained(state, successor, action, constraint)
    },
    writeStuttering: { state in
      try writer?.writeStuttering(state)
    },
    close: {
      try writer?.close()
    }
  )
}

func createStateWriter(
  _ dump: StateDump,
  _ writeFile: WriteFile,
  _ version: TlcVersion?
) throws -> StateWriter {
  dump.dot == true
    ? try createDotWriter(dump, writeFile, version, getDotHeader(dump, version))
    : createPlainWriter(dump, writeFile)
}

final class LivenessWriter {
  private let _writeInitialState: (GraphState, Int) throws -> Void
  private let _writeSuccessor: (GraphState, Int, GraphState, Int, String, Bool, Bool) throws -> Void

  fileprivate init(
    writeInitialState: @escaping (GraphState, Int) throws -> Void,
    writeSuccessor: @escaping (GraphState, Int, GraphState, Int, String, Bool, Bool) throws -> Void
  ) {
    _writeInitialState = writeInitialState
    _writeSuccessor = writeSuccessor
  }

  func writeInitialState(_ state: GraphState, _ tableauNode: Int) throws {
    try _writeInitialState(state, tableauNode)
  }

  func writeSuccessor(
    _ state: GraphState,
    _ tableauNode: Int,
    _ successor: GraphState,
    _ successorNode: Int,
    _ actionChecks: String,
    _ isSeen: Bool,
    _ isDotted: Bool
  ) throws {
    try _writeSuccessor(
      state, tableauNode, successor, successorNode, actionChecks, isSeen, isDotted)
  }
}

final class LivenessDump {
  private let _createWriter: (Bool) throws -> LivenessWriter
  private let _close: () throws -> Void

  fileprivate init(
    createWriter: @escaping (Bool) throws -> LivenessWriter,
    close: @escaping () throws -> Void
  ) {
    _createWriter = createWriter
    _close = close
  }

  func createWriter(_ isTableau: Bool) throws -> LivenessWriter {
    try _createWriter(isTableau)
  }

  func close() throws {
    try _close()
  }
}

private final class LivenessDumpState {
  private let dump: StateDump
  private let writeFile: WriteFile
  private let version: TlcVersion?
  private let path: String
  private let header: String
  private var graphs: [DumpPiece] = []
  private var closers: [() throws -> Void] = []

  init(_ dump: StateDump, _ writeFile: WriteFile, _ version: TlcVersion?) {
    self.dump = dump
    self.writeFile = writeFile
    self.version = version
    path = dump.path.replacingOccurrences(of: ".dot", with: "_liveness.dot", options: .literal)
    header = getGraphHeader("", false, version)
  }

  func createWriter(_ isTableau: Bool) throws -> LivenessWriter {
    let position = graphs.count
    graphs.append(.text(header))
    try writeFile?(path, .text(header))
    let setGraph: WriteFile = { [weak self] _, graph in
      self?.graphs[position] = graph
    }
    if !isTableau {
      let writer = try createDotWriter(
        StateDump(path: path, isDiffTrace: dump.isDiffTrace),
        setGraph,
        version,
        header
      )
      closers.append(writer.close)
      return LivenessWriter(
        writeInitialState: { state, _ in try writer.writeInitialState(state) },
        writeSuccessor: { state, _, successor, _, _, isSeen, _ in
          try writer.writeUnlabeledSuccessor(state, successor, isSeen)
        }
      )
    }
    let text = createDumpText()
    try text.append(header)
    closers.append { [weak self] in
      guard let self else { return }
      try setGraph?(self.path, try joinPieces(text.getPieces() + [.text("}\n}")]))
    }
    let getNode: (GraphState, Int) throws -> String = { state, tableauNode in
      "\"\(Int64(bitPattern: try state.getFingerprint())).\(tableauNode)\""
    }
    let getLabel: (GraphState, Int) throws -> String = { state, tableauNode in
      let formatted = toDotLabel(try formatState(try state.getRecord()))
      return "\(formatted)\n#\(Int64(bitPattern: try state.getFingerprint())).\(tableauNode)#"
    }
    return LivenessWriter(
      writeInitialState: { state, tableauNode in
        try text.append(
          "\(try getNode(state, tableauNode)) [style = filled] [label=\"\(try getLabel(state, tableauNode))\"]\n"
        )
      },
      writeSuccessor: {
        state, tableauNode, successor, successorNode, actionChecks, isSeen, isDotted in
        let target = try getNode(successor, successorNode)
        let style = isDotted ? " [style=\"dotted\"]" : ""
        let label = actionChecks == "" ? "" : " [label=\"\(actionChecks)\"]"
        try text.append("\(try getNode(state, tableauNode)) -> \(target)\(style)\(label);\n")
        if !isSeen {
          try text.append("\(target) [label=\"\(try getLabel(successor, successorNode))\"];\n")
        }
      }
    )
  }

  func close() throws {
    if graphs.isEmpty { return }
    for close in closers { try close() }
    // Deviation from TLC: the writers of its branches overwrite one another in the file, which leaves the tail of an earlier branch's graph past the end of a later one's.
    var parts: [DumpPiece] = []
    for (index, graph) in graphs.enumerated() {
      if index > 0 { parts.append(.text("\n")) }
      parts.append(graph)
    }
    try writeFile?(path, try joinPieces(parts))
  }
}

func createLivenessDump(
  _ dump: StateDump,
  _ writeFile: WriteFile,
  _ version: TlcVersion?
) -> LivenessDump {
  let state = LivenessDumpState(dump, writeFile, version)
  return LivenessDump(
    createWriter: state.createWriter,
    close: state.close
  )
}
