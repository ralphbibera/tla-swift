import Foundation

/// TLC's `-dump` options.
struct StateDump {
  var path: String
  var dot = false
  var colorize = false
  var actionLabels = false
  var snapshot = false
  var constrained = false
  var stuttering = false
  var strict = false
  /// TLC's `-difftrace`, which labels a successor with the variables its step changes.
  var isDiffTrace = false
  /// The most characters a DOT dump keeps before the check stops with DumpLimitError.
  var maxLength: Int?

  init(path: String) {
    self.path = path
  }
}

enum TlcVersion {
  case v174
  case master
}

struct DumpLimitError: Error, CustomStringConvertible {
  let limit: Int
  let states: Int

  var description: String {
    "tla-ts can't dump a state graph within \(limit) characters: its dump passed them at \(states) states"
  }
}

struct DumpSizeError: Error, CustomStringConvertible {
  let limit: Int

  var description: String { "tla-ts can't write a dump longer than \(limit) bytes" }
}

typealias GraphRecord = [(name: String, value: Value?)]

/// One state of the search, as TLC's DOT and plain writers read it.
struct GraphState {
  /// TLC's DotStateWriter evaluates the VIEW each time it fingerprints a state.
  let level: Int
  let getFingerprint: () throws -> UInt64
  let getRecord: () throws -> GraphRecord
  let getAlias: () throws -> GraphRecord?
  let getView: () throws -> Value?

  init(
    level: Int,
    getFingerprint: @escaping () throws -> UInt64,
    getRecord: @escaping () throws -> GraphRecord,
    getAlias: @escaping () throws -> GraphRecord? = { nil },
    getView: @escaping () throws -> Value? = { nil }
  ) {
    self.level = level
    self.getFingerprint = getFingerprint
    self.getRecord = getRecord
    self.getAlias = getAlias
    self.getView = getView
  }

  /// Reads a state's variables in the module's declaration order.
  static func of(
    _ state: State, variables: [Symbol], level: Int,
    fingerprint: @escaping () throws -> UInt64
  ) -> GraphState {
    GraphState(
      level: level, getFingerprint: fingerprint,
      getRecord: {
        variables.map { ($0.name, state[$0]) }
      })
  }
}

struct GraphAction {
  let name: String
  let signature: String
  let label: String

  init(name: String, signature: String, label: String) {
    self.name = name
    self.signature = signature
    self.label = label
  }

  /// The graph label TLC builds for a next-state action.
  init(_ action: Action) {
    let base = action.definition?.name ?? action.name ?? "UnnamedAction"
    let arguments =
      action.parameters.isEmpty
      ? ""
      : "(" + action.parameters.map(\.description).joined(separator: ",") + ")"
    name = base
    signature = base + arguments
    label = action.label
  }
}

protocol StateGraphWriter {
  func addInitialState(_ state: GraphState) throws
  func addStep(_ state: GraphState, _ successor: GraphState, _ action: GraphAction?) throws
}

protocol StateWriter {
  func writeInitialState(_ state: GraphState) throws
  func writeSuccessor(
    _ state: GraphState, _ successor: GraphState, isSeen: Bool, action: GraphAction?
  ) throws
  func writeUnlabeledSuccessor(
    _ state: GraphState, _ successor: GraphState, isSeen: Bool
  ) throws
  func writeConstrained(
    _ state: GraphState, _ successor: GraphState, action: GraphAction?, constraint: String
  ) throws
  func writeStuttering(_ state: GraphState) throws
  func close() throws
}

typealias WriteFile = (String, Data) throws -> Void

private let pieceLength = 1 << 20
// Deviation from TLC: it writes a dump of any length, but Node's writeSync refuses a longer buffer.
private let maxDumpBytes = Int(Int32.max)

private enum DumpPiece {
  case text(String)
  case bytes(Data)
}

private final class DumpText {
  private var pieces: [DumpPiece] = []
  private var texts: [String] = []
  private var textLength = 0
  private var byteCount = 0

  func append(_ text: String) throws {
    texts.append(text)
    textLength += text.utf16.count
    if textLength < pieceLength { return }
    let data = Data(texts.joined().utf8)
    texts = []
    textLength = 0
    pieces.append(.bytes(data))
    byteCount += data.count
    if byteCount > maxDumpBytes { throw DumpSizeError(limit: maxDumpBytes) }
  }

  func getPieces() -> [DumpPiece] {
    pieces + [.text(texts.joined())]
  }
}

private func joinPieces(_ pieces: [DumpPiece]) throws -> Data {
  if pieces.allSatisfy({
    if case .text = $0 { return true }
    return false
  }) {
    return Data(pieces.map {
      if case .text(let text) = $0 { return text }
      return ""
    }.joined().utf8)
  }
  var encoded: [Data] = []
  var byteCount = 0
  for piece in pieces {
    let data: Data
    switch piece {
    case .text(let text): data = Data(text.utf8)
    case .bytes(let bytes): data = bytes
    }
    byteCount += data.count
    if byteCount > maxDumpBytes { throw DumpSizeError(limit: maxDumpBytes) }
    encoded.append(data)
  }
  if encoded.count == 1 { return encoded[0] }
  var bytes = Data()
  bytes.reserveCapacity(byteCount)
  for piece in encoded { bytes.append(piece) }
  return bytes
}

private let colorScheme = "paired12"

private func escapeDotString(_ text: String) -> String {
  text.replacingOccurrences(of: "\\", with: "\\\\")
    .replacingOccurrences(of: "\"", with: "\\\"")
    .trimmingCharacters(in: .whitespacesAndNewlines)
}

private func getLabelRecord(_ state: GraphState) throws -> GraphRecord {
  try state.getAlias() ?? state.getRecord()
}

private func toDotLabel(_ text: String) -> String {
  escapeDotString(text).replacingOccurrences(of: "\n", with: "\\n")
}

private func signedFingerprint(_ value: UInt64) -> Int64 {
  Int64(bitPattern: value)
}

/// The default formatting TLC's StatePrinter gives a state record.
func formatState(_ record: GraphRecord, previous: GraphRecord? = nil) throws -> String {
  let hasFormat = record.contains { $0.name == "_format" }
  let format: String
  if hasFormat, let field = record.first(where: { $0.name == "_format" })?.value {
    guard case .string(let text) = field else {
      throw EvaluationError(Code.general, [])
    }
    format = text.text
  } else {
    format = record.count == 1 ? "%s = %s\n" : "/\\ %s = %s\n"
  }
  var output = ""
  for entry in record where !(hasFormat && entry.name == "_format") {
    if let previous {
      if entry.name != "_ALIASEvalError" {
        let unchanged: Bool
        if let match = previous.first(where: { $0.name == entry.name }) {
          switch (match.value, entry.value) {
          case (nil, nil): unchanged = true
          case (.some(let left), .some(let right)):
            unchanged = (try? left.isEqual(to: right)) ?? false
          default: unchanged = false
          }
        } else {
          unchanged = entry.value == nil
        }
        if unchanged { continue }
      }
    }
    let value = entry.value?.printed ?? "null"
    if let text = formatJavaString(format, [entry.name, value]) {
      output += text
    } else {
      throw EvaluationError(Code.general, [])
    }
  }
  return output
}

/// Java's `String.format` for the two strings a state format names.
private func formatJavaString(_ format: String, _ arguments: [String]) -> String? {
  var result = ""
  let units = Array(format.utf16)
  var index = 0
  var nextArgument = 0
  var lastArgument = -1
  func appendCodeUnit(_ unit: UInt16) {
    result += String(decoding: [unit], as: UTF16.self)
  }
  while index < units.count {
    let unit = units[index]
    if unit != 37 {
      appendCodeUnit(unit)
      index += 1
      continue
    }
    index += 1
    if index >= units.count { return nil }
    var explicit: Int?
    let start = index
    while index < units.count, units[index] >= 48, units[index] <= 57 { index += 1 }
    if index < units.count, units[index] == 36, index > start {
      explicit = Int(String(decoding: units[start..<index], as: UTF16.self))
      index += 1
    } else {
      index = start
    }
    var flags = ""
    while index < units.count, units[index] == 45 || units[index] == 35 || units[index] == 43
      || units[index] == 32 || units[index] == 48 || units[index] == 40 || units[index] == 44
      || units[index] == 60
    {
      flags.append(Character(UnicodeScalar(UInt8(units[index]))))
      index += 1
    }
    var widthText = ""
    while index < units.count, units[index] >= 48, units[index] <= 57 {
      widthText.append(Character(UnicodeScalar(UInt8(units[index]))))
      index += 1
    }
    var precision: Int?
    if index < units.count, units[index] == 46 {
      index += 1
      var digits = ""
      while index < units.count, units[index] >= 48, units[index] <= 57 {
        digits.append(Character(UnicodeScalar(UInt8(units[index]))))
        index += 1
      }
      precision = Int(digits) ?? 0
    }
    guard index < units.count else { return nil }
    let conversion = Character(UnicodeScalar(UInt8(units[index])))
    index += 1
    if conversion == "n" {
      result += "\n"
      continue
    }
    if conversion == "%" {
      result += "%"
      continue
    }
    let isRelative = flags.contains("<")
    let otherFlags = flags.replacingOccurrences(of: "<", with: "")
    let argumentIndex: Int
    if isRelative {
      argumentIndex = lastArgument
    } else if let explicit {
      argumentIndex = explicit - 1
    } else {
      argumentIndex = nextArgument
      nextArgument += 1
    }
    lastArgument = argumentIndex
    let lower = Character(conversion.lowercased())
    guard lower == "s" || lower == "b" || lower == "h",
      otherFlags.isEmpty || otherFlags == "-",
      !(otherFlags == "-" && widthText.isEmpty),
      argumentIndex >= 0, argumentIndex < arguments.count
    else { return nil }
    var value: String
    switch lower {
    case "s": value = arguments[argumentIndex]
    case "b": value = "true"
    default: value = String(UInt32(bitPattern: getJavaHashCode(arguments[argumentIndex])), radix: 16)
    }
    if let precision { value = String(value.prefix(precision)) }
    let width = Int(widthText) ?? 0
    if value.count < width {
      let padding = String(repeating: " ", count: width - value.count)
      value = otherFlags == "-" ? value + padding : padding + value
    }
    result += conversion == lower ? value : value.uppercased()
  }
  return result
}

private func createPlainWriter(dump: StateDump, writeFile: WriteFile?) -> StateWriter {
  let text = DumpText()
  var stateCount = 0
  let writeState: (GraphState) throws -> Void = { state in
    stateCount += 1
    try text.append("State \(stateCount):\n\(try formatState(state.getRecord()))\n")
  }
  return PlainStateWriter(
    writeInitialState: writeState,
    writeSuccessor: { _, successor, isSeen, _ in if !isSeen { try writeState(successor) } },
    close: { try writeFile?(dump.path, try joinPieces(text.getPieces())) })
}

private final class PlainStateWriter: StateWriter {
  let writeInitial: (GraphState) throws -> Void
  let writeSuccessorStep: (GraphState, GraphState, Bool, GraphAction?) throws -> Void
  let onClose: () throws -> Void

  init(
    writeInitialState: @escaping (GraphState) throws -> Void,
    writeSuccessor: @escaping (GraphState, GraphState, Bool, GraphAction?) throws -> Void,
    close: @escaping () throws -> Void
  ) {
    writeInitial = writeInitialState
    writeSuccessorStep = writeSuccessor
    onClose = close
  }

  func writeInitialState(_ state: GraphState) throws { try writeInitial(state) }
  func writeSuccessor(
    _ state: GraphState, _ successor: GraphState, isSeen: Bool, action: GraphAction?
  ) throws {
    try writeSuccessorStep(state, successor, isSeen, action)
  }
  func writeUnlabeledSuccessor(
    _ state: GraphState, _ successor: GraphState, isSeen: Bool
  ) throws {
    try writeSuccessorStep(state, successor, isSeen, nil)
  }
  func writeConstrained(
    _ state: GraphState, _ successor: GraphState, action: GraphAction?, constraint: String
  ) throws {}
  func writeStuttering(_ state: GraphState) throws { try writeInitial(state) }
  func close() throws { try onClose() }
}

private func getGraphHeader(
  prefix: String, isColorized: Bool, version: TlcVersion
) -> String {
  [
    "\(prefix)digraph DiskGraph {\n",
    version == .v174 ? "" : "node [shape=box,style=rounded]\n",
    isColorized ? "edge [colorscheme=\"\(colorScheme)\"]\n" : "",
    "nodesep=0.35;\n",
    "subgraph cluster_graph {\n",
    "color=\"white\";\n",
  ].joined()
}

func getDotHeader(_ dump: StateDump, version: TlcVersion) -> String {
  getGraphHeader(prefix: "strict ", isColorized: dump.colorize, version: version)
}

private final class DotStateWriter: StateWriter {
  let dump: StateDump
  let writeFile: WriteFile?
  let version: TlcVersion
  let is174: Bool
  let text = DumpText()
  let maxLength: Int
  var length: Int
  var stateCount = 0
  var ranks: [Int: [UInt64]] = [:]
  var colors: [String: Int] = [:]
  var edgeOrder: [String] = []
  var edges = Set<String>()

  init(dump: StateDump, writeFile: WriteFile?, version: TlcVersion, header: String) throws {
    self.dump = dump
    self.writeFile = writeFile
    self.version = version
    is174 = version == .v174
    maxLength = dump.maxLength ?? Int.max
    length = header.utf16.count
    try text.append(header)
  }

  func addLine(_ line: String) throws {
    length += line.utf16.count
    if length > maxLength { throw DumpLimitError(limit: maxLength, states: stateCount) }
    try text.append(line)
  }

  func isDuplicate(_ source: UInt64, _ target: UInt64) -> Bool {
    if !dump.strict { return false }
    let key = "\(source) \(target)"
    if edges.contains(key) { return true }
    edges.insert(key)
    edgeOrder.append(key)
    return false
  }

  func addRank(_ state: GraphState) throws {
    let fingerprint = try state.getFingerprint()
    if ranks[state.level] == nil { ranks[state.level] = [] }
    if !ranks[state.level]!.contains(fingerprint) { ranks[state.level]!.append(fingerprint) }
  }

  func getColor(_ action: GraphAction?) -> Int {
    guard let action else { return 1 }
    if let color = colors[action.name] { return color }
    let color = colors.count + 2
    colors[action.name] = color
    return color
  }

  private func getLegend() -> String {
    let names = getHashMapOrder(Array(colors.keys), getJavaHashCode)
    var text = "subgraph cluster_legend {graph[style=bold];label = \"Next State Actions\" style=\"solid\"\n"
    text += "node [ labeljust=\"l\",colorscheme=\"\(colorScheme)\",style=filled,shape=record ]\n"
    for name in names {
      let color = colors[name]!
      text += "\(name.replacingOccurrences(of: "!", with: ":")) [label=\"\(name)\",fillcolor=\(color)]\n"
    }
    text += "}"
    return text
  }

  private func getEnding() -> String {
    let orderedLevels = getHashMapOrder(Array(ranks.keys), { Int32(truncatingIfNeeded: $0) })
    var text = ""
    for level in orderedLevels {
      let fingerprints = getHashMapOrder(ranks[level]!, {
        getLongHash(signedFingerprint($0))
      })
      text += "{rank = same; "
      for fingerprint in fingerprints { text += "\(signedFingerprint(fingerprint));" }
      text += "}\n"
    }
    text += "}\n"
    if dump.colorize && colors.count > 1 { text += getLegend() }
    text += "}"
    return text
  }

  private func writeSnapshot() throws {
    guard dump.snapshot else { return }
    let path = dump.path.replacingOccurrences(of: ".dot", with: "_snapshot.dot")
    try writeFile?(path, try joinPieces(text.getPieces() + [.text(getEnding())]))
  }

  private func writeEdge(
    _ state: GraphState, _ successor: GraphState, isSeen: Bool, isLabeled: Bool,
    action: GraphAction?, constraint: String?
  ) throws {
    let target = try successor.getFingerprint()
    let source = try state.getFingerprint()
    if isDuplicate(source, target) { return }
    let color = dump.colorize ? String(getColor(action)) : "black"
    let name =
      dump.actionLabels && action != nil
      ? escapeDotString(is174 ? action!.name : action!.signature) : ""
    let label = constraint == nil ? name : "\(name)\n\(constraint!)"
    let attributes =
      isLabeled ? " [label=\"\(label)\",color=\"\(color)\",fontcolor=\"\(color)\"]" : ""
    try addLine(
      "\(signedFingerprint(source)) -> \(signedFingerprint(target))\(attributes);\n")
    if !isSeen {
      stateCount += 1
      let tooltip =
        is174 ? "" : ",tooltip=\"\(toDotLabel(try formatState(successor.getRecord())))\""
      let alias = try successor.getAlias()
      let isDiffed = dump.isDiffTrace && !is174
      // TLC diffs a successor that its ALIAS leaves as it is against the predecessor as it is.
      var previous: GraphRecord?
      if isDiffed {
        previous = alias == nil ? try state.getRecord() : try getLabelRecord(state)
      }
      let innerLabel = try formatState(alias ?? successor.getRecord(), previous: previous)
      let fill =
        constraint == nil ? "" : ",style = filled, fillcolor=lightyellow"
      try addLine(
        "\(signedFingerprint(target)) [label=\"\(toDotLabel(innerLabel))\"\(tooltip)\(fill)];\n")
    }
    try addRank(state)
    try writeSnapshot()
  }

  func writeInitialState(_ state: GraphState) throws {
    stateCount += 1
    let fingerprint = try state.getFingerprint()
    let label = toDotLabel(try formatState(getLabelRecord(state)))
    try addLine("\(signedFingerprint(fingerprint)) [label=\"\(label)\",style = filled]\n")
    try addRank(state)
    try writeSnapshot()
  }

  func writeSuccessor(
    _ state: GraphState, _ successor: GraphState, isSeen: Bool, action: GraphAction?
  ) throws {
    try writeEdge(state, successor, isSeen: isSeen, isLabeled: true, action: action, constraint: nil)
  }

  func writeUnlabeledSuccessor(
    _ state: GraphState, _ successor: GraphState, isSeen: Bool
  ) throws {
    try writeEdge(
      state, successor, isSeen: isSeen, isLabeled: false, action: nil, constraint: nil)
  }

  func writeConstrained(
    _ state: GraphState, _ successor: GraphState, action: GraphAction?, constraint: String
  ) throws {
    try writeEdge(
      state, successor, isSeen: false, isLabeled: true, action: action, constraint: constraint)
  }

  func writeStuttering(_ state: GraphState) throws {
    if !(is174 || dump.stuttering) { return }
    let target = try state.getFingerprint()
    let source = try state.getFingerprint()
    if isDuplicate(source, target) { return }
    try addLine(
      "\(signedFingerprint(source)) -> \(signedFingerprint(target)) [style=\"dashed\"\(is174 ? "" : ",color=\"lightgray\"")];\n")
    try addRank(state)
    try writeSnapshot()
  }

  func close() throws {
    if length > maxLength { return }
    try writeFile?(dump.path, try joinPieces(text.getPieces() + [.text(getEnding())]))
  }
}

private func createDotWriter(
  dump: StateDump, writeFile: WriteFile?, version: TlcVersion, header: String
) throws -> StateWriter {
  try DotStateWriter(dump: dump, writeFile: writeFile, version: version, header: header)
}

final class GraphWriter: StateWriter {
  let graph: StateGraphWriter
  let writer: StateWriter?

  init(graph: StateGraphWriter, writer: StateWriter?) {
    self.graph = graph
    self.writer = writer
  }

  func writeInitialState(_ state: GraphState) throws {
    try graph.addInitialState(state)
    try writer?.writeInitialState(state)
  }

  func writeSuccessor(
    _ state: GraphState, _ successor: GraphState, isSeen: Bool, action: GraphAction?
  ) throws {
    try graph.addStep(state, successor, action)
    try writer?.writeSuccessor(state, successor, isSeen: isSeen, action: action)
  }

  func writeUnlabeledSuccessor(
    _ state: GraphState, _ successor: GraphState, isSeen: Bool
  ) throws {
    try graph.addStep(state, successor, nil)
    try writer?.writeUnlabeledSuccessor(state, successor, isSeen: isSeen)
  }

  func writeConstrained(
    _ state: GraphState, _ successor: GraphState, action: GraphAction?, constraint: String
  ) throws {
    try writer?.writeConstrained(state, successor, action: action, constraint: constraint)
  }

  func writeStuttering(_ state: GraphState) throws {
    try writer?.writeStuttering(state)
  }

  func close() throws {
    try writer?.close()
  }
}

func createGraphWriter(
  graph: StateGraphWriter, writer: StateWriter?
) -> StateWriter {
  GraphWriter(graph: graph, writer: writer)
}

func createStateWriter(
  dump: StateDump, writeFile: WriteFile?, version: TlcVersion
) throws -> StateWriter {
  if dump.dot {
    return try createDotWriter(
      dump: dump, writeFile: writeFile, version: version,
      header: getDotHeader(dump, version: version))
  }
  return createPlainWriter(dump: dump, writeFile: writeFile)
}

protocol LivenessWriter {
  func writeInitialState(_ state: GraphState, tableauNode: Int) throws
  func writeSuccessor(
    _ state: GraphState, _ tableauNode: Int, _ successor: GraphState, _ successorNode: Int,
    _ actionChecks: String, _ isSeen: Bool, _ isDotted: Bool
  ) throws
}

protocol LivenessDump {
  func createWriter(isTableau: Bool) throws -> LivenessWriter
  func close() throws
}

private final class LivenessDumpImpl: LivenessDump {
  let dump: StateDump
  let writeFile: WriteFile?
  let version: TlcVersion
  let path: String
  let header: String
  var graphs: [DumpPiece] = []
  var closers: [() throws -> Void] = []

  init(dump: StateDump, writeFile: WriteFile?, version: TlcVersion) {
    self.dump = dump
    self.writeFile = writeFile
    self.version = version
    path = dump.path.replacingOccurrences(of: ".dot", with: "_liveness.dot")
    header = getGraphHeader(prefix: "", isColorized: false, version: version)
  }

  func createWriter(isTableau: Bool) throws -> LivenessWriter {
    let position = graphs.count
    graphs.append(.text(header))
    try writeFile?(path, Data(header.utf8))
    if !isTableau {
      let setGraph: WriteFile = { _, data in self.graphs[position] = .bytes(data) }
      var livenessDump = dump
      livenessDump.dot = true
      livenessDump.isDiffTrace = dump.isDiffTrace
      livenessDump.path = path
      let writer = try DotStateWriter(
        dump: livenessDump, writeFile: setGraph, version: version, header: header)
      closers.append(writer.close)
      return NonTableauLivenessWriter(writer: writer)
    }
    let text = DumpText()
    try text.append(header)
    closers.append {
      self.graphs[position] = .text(try joinPieces(text.getPieces() + [.text("}\n}")]).toString())
    }
    return TableauLivenessWriter(text: text)
  }

  func close() throws {
    if graphs.isEmpty { return }
    for close in closers { try close() }
    var pieces: [DumpPiece] = []
    for (index, graph) in graphs.enumerated() {
      if index == 0 { pieces.append(graph) } else {
        pieces.append(.text("\n"))
        pieces.append(graph)
      }
    }
    try writeFile?(path, try joinPieces(pieces))
  }
}

private extension Data {
  func toString() -> String { String(decoding: self, as: UTF8.self) }
}

private final class NonTableauLivenessWriter: LivenessWriter {
  let writer: StateWriter

  init(writer: StateWriter) { self.writer = writer }

  func writeInitialState(_ state: GraphState, tableauNode: Int) throws {
    try writer.writeInitialState(state)
  }

  func writeSuccessor(
    _ state: GraphState, _ tableauNode: Int, _ successor: GraphState, _ successorNode: Int,
    _ actionChecks: String, _ isSeen: Bool, _ isDotted: Bool
  ) throws {
    try writer.writeUnlabeledSuccessor(state, successor, isSeen: isSeen)
  }
}

private final class TableauLivenessWriter: LivenessWriter {
  let text: DumpText

  init(text: DumpText) { self.text = text }

  private func getNode(_ state: GraphState, _ tableauNode: Int) throws -> String {
    "\"\(signedFingerprint(try state.getFingerprint())).\(tableauNode)\""
  }

  private func getLabel(_ state: GraphState, _ tableauNode: Int) throws -> String {
    "\(toDotLabel(try formatState(state.getRecord())))\n#\(signedFingerprint(try state.getFingerprint())).\(tableauNode)#"
  }

  func writeInitialState(_ state: GraphState, tableauNode: Int) throws {
    try text.append(
      "\(try getNode(state, tableauNode)) [style = filled] [label=\"\(try getLabel(state, tableauNode))\"]\n")
  }

  func writeSuccessor(
    _ state: GraphState, _ tableauNode: Int, _ successor: GraphState, _ successorNode: Int,
    _ actionChecks: String, _ isSeen: Bool, _ isDotted: Bool
  ) throws {
    let target = try getNode(successor, successorNode)
    try text.append(
      "\(try getNode(state, tableauNode)) -> \(target)\(isDotted ? " [style=\"dotted\"]" : "")\(actionChecks.isEmpty ? "" : " [label=\"\(actionChecks)\"]");\n")
    if !isSeen {
      try text.append("\(target) [label=\"\(try getLabel(successor, successorNode))\"];\n")
    }
  }
}

func createLivenessDump(
  dump: StateDump, writeFile: WriteFile?, version: TlcVersion
) -> LivenessDump {
  LivenessDumpImpl(dump: dump, writeFile: writeFile, version: version)
}
