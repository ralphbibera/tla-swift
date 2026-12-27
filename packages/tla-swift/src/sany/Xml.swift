import Foundation

struct XmlExportOptions {
  var version: TlcVersion = .master
  var isRestricted = false
  var isUncommented = false
  var isTerse = false
}

struct XmlExportError: Error {
  let message: String
  let unwound: String
  let exitCode: Int32

  init(message: String, unwound: String = "", exitCode: Int32 = 1) {
    self.message = message
    self.unwound = unwound
    self.exitCode = exitCode
  }
}

private let xmlExportUncaughtException: Int32 = 1
private let xmlExportUnrepresentableCharacter: Int32 = 7

private struct XmlElement {
  let tag: String
  var text: String?
  var cdata: String?
  var children: [XmlElement]

  init(
    tag: String, text: String? = nil, cdata: String? = nil, children: [XmlElement] = []
  ) {
    self.tag = tag
    self.text = text
    self.cdata = cdata
    self.children = children
  }
}

private func xmlElement(_ tag: String, _ children: [XmlElement] = []) -> XmlElement {
  XmlElement(tag: tag, children: children)
}

private func xmlText(_ tag: String, _ text: String) -> XmlElement {
  XmlElement(tag: tag, text: text)
}

private func xmlText(_ tag: String, _ text: Int) -> XmlElement {
  XmlElement(tag: tag, text: String(text))
}

private func escapeXml(_ text: String) -> String {
  var result = ""
  for scalar in text.unicodeScalars {
    switch scalar.value {
    case 38: result += "&amp;"
    case 60: result += "&lt;"
    case 62: result += "&gt;"
    case 13: result += "&#13;"
    case 0x10000...0x10FFFF: result += "&#\(scalar.value);"
    default: result.unicodeScalars.append(scalar)
    }
  }
  return result
}

private func isUnrepresentableXmlCharacter(_ scalar: UnicodeScalar) -> Bool {
  let value = scalar.value
  return !(value == 0x9 || value == 0xA || value == 0xD || (0x20...0xD7FF).contains(value)
    || (0xE000...0xFFFD).contains(value) || (0x10000...0x10FFFF).contains(value))
}

private struct UnrepresentableXmlCharacter {
  let tag: String
  let character: UnicodeScalar
}

private func findUnrepresentableXmlCharacter(_ element: XmlElement) -> UnrepresentableXmlCharacter? {
  let data = element.cdata ?? element.text
  if let data, let character = data.unicodeScalars.first(where: isUnrepresentableXmlCharacter) {
    return UnrepresentableXmlCharacter(tag: element.tag, character: character)
  }
  for child in element.children {
    if let found = findUnrepresentableXmlCharacter(child) { return found }
  }
  return nil
}

private func printXmlElement(
  _ element: XmlElement, depth: Int, indentAmount: Int, lines: inout [String]
) {
  let indent = String(repeating: " ", count: depth * indentAmount)
  if let cdata = element.cdata, !cdata.isEmpty {
    let data = cdata.replacingOccurrences(of: "]]>", with: "]]]]><![CDATA[>")
    lines.append("\(indent)<\(element.tag)><![CDATA[\(data)]]></\(element.tag)>")
    return
  }
  if let text = element.text, !text.isEmpty {
    lines.append("\(indent)<\(element.tag)>\(escapeXml(text))</\(element.tag)>")
    return
  }
  if element.children.isEmpty {
    lines.append("\(indent)<\(element.tag)/>")
    return
  }
  lines.append("\(indent)<\(element.tag)>")
  for child in element.children {
    printXmlElement(child, depth: depth + 1, indentAmount: indentAmount, lines: &lines)
  }
  lines.append("\(indent)</\(element.tag)>")
}

private func getLocationElement(_ location: SanyLocation) -> XmlElement {
  xmlElement(
    "location",
    [
      xmlElement(
        "column",
        [xmlText("begin", location.beginColumn), xmlText("end", location.endColumn)]),
      xmlElement(
        "line", [xmlText("begin", location.beginLine), xmlText("end", location.endLine)]),
      xmlText("filename", location.file),
    ])
}

private enum XmlContextNode {
  case symbol(SymbolNode)
  case theorem(TheoremNode)
  case assume(AssumeNode)

  var id: Int {
    switch self {
    case .symbol(let node): return node.id
    case .theorem(let node): return node.id
    case .assume(let node): return node.id
    }
  }

  var location: SanyLocation {
    switch self {
    case .symbol(let node):
      switch node {
      case .formalParam(let node): return node.location ?? .zero
      case .opDecl(let node): return node.location
      case .opDef(let node): return node.location
      case .thmOrAssumpDef(let node): return node.location
      case .module(let node): return node.location
      }
    case .theorem(let node): return node.location
    case .assume(let node): return node.location
    }
  }
}

private func getReferenceTag(_ node: XmlContextNode) -> String {
  switch node {
  case .theorem: return "TheoremNodeRef"
  case .assume: return "AssumeNodeRef"
  case .symbol(let symbol):
    switch symbol {
    case .formalParam: return "FormalParamNodeRef"
    case .opDecl: return "OpDeclNodeRef"
    case .module: return "ModuleNodeRef"
    case .thmOrAssumpDef(let node): return node.isTheorem ? "TheoremDefRef" : "AssumeDefRef"
    case .opDef(let node):
      switch node.defKind {
      case .userDefined: return "UserDefinedOpKindRef"
      case .builtIn: return "BuiltInKindRef"
      case .moduleInstance, .numberedProofStep: return "ModuleInstanceKindRef"
      }
    }
  }
}

private struct JavaFrame {
  var at: String
  var failedFor: String? = nil
  var nullType: String? = nil
  var nullValue: String? = nil

  var isExpressionCall: Bool { nullType != nil }
}

private let xmlJavaCalls: [String: JavaFrame] = [
  "main": JavaFrame(at: "xml.XMLExporter.main(XMLExporter.java:145)"),
  "constant": JavaFrame(at: "semantic.ModuleNode.getSymbolElement(ModuleNode.java:1228)"),
  "variable": JavaFrame(at: "semantic.ModuleNode.getSymbolElement(ModuleNode.java:1236)"),
  "definition": JavaFrame(at: "semantic.ModuleNode.getSymbolElement(ModuleNode.java:1244)"),
  "topLevel": JavaFrame(at: "semantic.ModuleNode.getSymbolElement(ModuleNode.java:1268)"),
  "body": JavaFrame(
    at: "semantic.OpDefNode.getSymbolElement(OpDefNode.java:1392)", nullType: "ExprNode",
    nullValue: "\"this.body\""),
  "param": JavaFrame(at: "semantic.OpDefNode.getSymbolElement(OpDefNode.java:1397)"),
  "builtInParam": JavaFrame(
    at: "semantic.OpDefNode.getSymbolElement(OpDefNode.java:1413)"),
  "theoremDefinitionBody": JavaFrame(
    at: "semantic.ThmOrAssumpDefNode.getSymbolElement(ThmOrAssumpDefNode.java:663)",
    nullType: "LevelNode", nullValue: "\"this.body\""),
  "theoremDefinition": JavaFrame(
    at: "semantic.TheoremNode.getLevelElement(TheoremNode.java:439)"),
  "theorem": JavaFrame(
    at: "semantic.TheoremNode.getLevelElement(TheoremNode.java:444)", nullType: "LevelNode",
    nullValue: "the return value of \"tla2sany.semantic.TheoremNode.getTheorem()\""),
  "proof": JavaFrame(at: "semantic.TheoremNode.getLevelElement(TheoremNode.java:447)"),
  "assumeDefinition": JavaFrame(
    at: "semantic.AssumeNode.getLevelElement(AssumeNode.java:249)"),
  "assume": JavaFrame(
    at: "semantic.AssumeNode.getLevelElement(AssumeNode.java:254)", nullType: "ExprNode",
    nullValue: "the return value of \"tla2sany.semantic.AssumeNode.getAssume()\""),
  "operator": JavaFrame(
    at: "semantic.OpApplNode.getLevelElement(OpApplNode.java:1315)"),
  "operand": JavaFrame(
    at: "semantic.OpApplNode.getLevelElement(OpApplNode.java:1326)",
    nullType: "ExprOrOpArgNode", nullValue: "\"this.operands[i]\""),
  "unbound": JavaFrame(
    at: "semantic.OpApplNode.getLevelElement(OpApplNode.java:1337)"),
  "bound": JavaFrame(
    at: "semantic.OpApplNode.getLevelElement(OpApplNode.java:1347)"),
  "range": JavaFrame(
    at: "semantic.OpApplNode.getLevelElement(OpApplNode.java:1349)", nullType: "ExprNode",
    nullValue: "\"this.ranges[i]\""),
  "letBody": JavaFrame(
    at: "semantic.LetInNode.getLevelElement(LetInNode.java:301)", nullType: "ExprNode",
    nullValue: "\"this.body\""),
  "letDefinition": JavaFrame(
    at: "semantic.LetInNode.getLevelElement(LetInNode.java:303)"),
  "labelBody": JavaFrame(
    at: "semantic.LabelNode.getLevelElement(LabelNode.java:341)", nullType: "LevelNode",
    nullValue: "\"this.body\""),
  "labelParam": JavaFrame(
    at: "semantic.LabelNode.getLevelElement(LabelNode.java:343)"),
  "argument": JavaFrame(
    at: "semantic.OpArgNode.getLevelElement(OpArgNode.java:150)"),
  "exceptObject": JavaFrame(
    at: "semantic.AtNode.getLevelElement(AtNode.java:180)"),
  "exceptComponents": JavaFrame(
    at: "semantic.AtNode.getLevelElement(AtNode.java:181)"),
  "substOperator": JavaFrame(at: "semantic.Subst.export(Subst.java:258)"),
  "substExpression": JavaFrame(
    at: "semantic.Subst.export(Subst.java:259)", nullType: "ExprOrOpArgNode",
    nullValue: "\"this.expr\""),
  "instanceSubst": JavaFrame(
    at: "semantic.InstanceNode.getLevelElement(InstanceNode.java:447)"),
  "instanceParam": JavaFrame(
    at: "semantic.InstanceNode.getLevelElement(InstanceNode.java:452)"),
  "useFact": JavaFrame(
    at: "semantic.UseOrHideNode.getLevelElement(UseOrHideNode.java:175)",
    nullType: "LevelNode", nullValue: "\"this.facts[i]\""),
  "useDefinition": JavaFrame(
    at: "semantic.UseOrHideNode.getLevelElement(UseOrHideNode.java:176)"),
  "newDeclaration": JavaFrame(
    at: "semantic.NewSymbNode.getLevelElement(NewSymbNode.java:202)"),
  "newSet": JavaFrame(
    at: "semantic.NewSymbNode.getLevelElement(NewSymbNode.java:204)"),
  "assumption": JavaFrame(
    at: "semantic.AssumeProveNode.getLevelElement(AssumeProveNode.java:404)",
    nullType: "SemanticNode", nullValue: "\"assumes[i]\""),
  "goal": JavaFrame(
    at: "semantic.AssumeProveNode.getLevelElement(AssumeProveNode.java:406)",
    nullType: "ExprNode",
    nullValue: "the return value of \"tla2sany.semantic.AssumeProveNode.getProve()\""),
  "byFact": JavaFrame(
    at: "semantic.LeafProofNode.getLevelElement(LeafProofNode.java:154)",
    nullType: "LevelNode", nullValue: "\"this.facts[i]\""),
  "byDefinition": JavaFrame(
    at: "semantic.LeafProofNode.getLevelElement(LeafProofNode.java:155)"),
  "step": JavaFrame(
    at: "semantic.NonLeafProofNode.getLevelElement(NonLeafProofNode.java:228)",
    nullType: "LevelNode", nullValue: "\"this.steps[i]\""),
  "defStep": JavaFrame(
    at: "semantic.DefStepNode.getLevelElement(DefStepNode.java:99)"),
]

private func xmlCall(_ name: String) -> JavaFrame {
  xmlJavaCalls[name]!
}

private struct XmlSubstInCalls {
  let subst: JavaFrame
  let body: JavaFrame
  let from: JavaFrame
  let to: JavaFrame
}

private let xmlSubstInCalls: [Bool: XmlSubstInCalls] = [
  false: XmlSubstInCalls(
    subst: JavaFrame(at: "semantic.SubstInNode.getLevelElement(SubstInNode.java:530)"),
    body: JavaFrame(
      at: "semantic.SubstInNode.getLevelElement(SubstInNode.java:533)", nullType: "ExprNode",
      nullValue: "\"this.body\""),
    from: JavaFrame(at: "semantic.SubstInNode.getLevelElement(SubstInNode.java:536)"),
    to: JavaFrame(at: "semantic.SubstInNode.getLevelElement(SubstInNode.java:540)")),
  true: XmlSubstInCalls(
    subst: JavaFrame(at: "semantic.APSubstInNode.getLevelElement(APSubstInNode.java:460)"),
    body: JavaFrame(
      at: "semantic.APSubstInNode.getLevelElement(APSubstInNode.java:463)", nullType: "LevelNode",
      nullValue: "\"this.body\""),
    from: JavaFrame(at: "semantic.APSubstInNode.getLevelElement(APSubstInNode.java:466)"),
    to: JavaFrame(at: "semantic.APSubstInNode.getLevelElement(APSubstInNode.java:470)")),
]

private let xmlSemanticExport = "semantic.SemanticNode.export(SemanticNode.java:379)"
private let xmlLevelExport = "semantic.LevelNode.getSemanticElement(LevelNode.java:333)"
private let xmlUnsupportedKindFrame = JavaFrame(
  at: "semantic.OpDefNode.getSymbolElement(OpDefNode.java:1424)")
private let xmlInBuiltins = formatSanyLocation(.module("--TLA+ BUILTINS--"))

private enum XmlDefinitionKind {
  case symbol
  case theorem
  case assume
  case thmOrAssumpDef
}

private func getXmlDefinitionFrames(_ kind: XmlDefinitionKind, _ location: String) -> [JavaFrame] {
  let exportAt: String
  let putLine: Int
  let definitionAt: String
  switch kind {
  case .theorem:
    exportAt = "TheoremNode.export(TheoremNode.java:456)"
    putLine = 70
    definitionAt = "TheoremNode.exportDefinition(TheoremNode.java:404)"
  case .assume:
    exportAt = "AssumeNode.export(AssumeNode.java:263)"
    putLine = 80
    definitionAt = "AssumeNode.exportDefinition(AssumeNode.java:207)"
  case .thmOrAssumpDef:
    exportAt = "ThmOrAssumpDefNode.export(ThmOrAssumpDefNode.java:671)"
    putLine = 60
    definitionAt = "SymbolNode.exportDefinition(SymbolNode.java:138)"
  case .symbol:
    exportAt = "SymbolNode.export(SymbolNode.java:177)"
    putLine = 60
    definitionAt = "SymbolNode.exportDefinition(SymbolNode.java:138)"
  }
  return [
    JavaFrame(at: "semantic.\(exportAt)"),
    JavaFrame(at: "xml.SymbolContext.put(SymbolContext.java:\(putLine))"),
    JavaFrame(at: "semantic.\(definitionAt)", failedFor: location),
  ]
}

private func getXmlDefinitionKind(_ node: XmlContextNode) -> XmlDefinitionKind {
  switch node {
  case .theorem: return .theorem
  case .assume: return .assume
  case .symbol(let symbol):
    if case .thmOrAssumpDef = symbol { return .thmOrAssumpDef }
    return .symbol
  }
}

private func splitXmlLines(_ text: String) -> [String] {
  var lines = text.components(separatedBy: "\n")
  if text.contains("\r\n") {
    lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
  }
  var split: [String] = []
  for line in lines {
    let pieces = line.components(separatedBy: "\r")
    if pieces.count <= 1 {
      split.append(line)
    } else {
      split.append(contentsOf: pieces)
    }
  }
  while split.last == "" { split.removeLast() }
  return split
}

private func isXmlTrailingWhitespace(_ scalar: UnicodeScalar) -> Bool {
  let value = scalar.value
  if (0x09...0x0D).contains(value) || (0x1C...0x20).contains(value) { return true }
  switch value {
  case 0x1680, 0x2000...0x2006, 0x2008...0x200A, 0x2028, 0x2029, 0x205F, 0x3000:
    return true
  default:
    return false
  }
}

private func trimXmlTrailingWhitespace(_ text: String) -> String {
  let scalars = Array(text.unicodeScalars)
  var end = scalars.count
  while end > 0 && isXmlTrailingWhitespace(scalars[end - 1]) { end -= 1 }
  return String(String.UnicodeScalarView(scalars[0..<end]))
}

private func trimXmlEnd(_ text: String) -> String {
  let scalars = Array(text.unicodeScalars)
  var end = scalars.count
  while end > 0 && scalars[end - 1].properties.isWhitespace { end -= 1 }
  return String(String.UnicodeScalarView(scalars[0..<end]))
}

private func trimXmlJava(_ text: String) -> String {
  let scalars = Array(text.unicodeScalars)
  var start = 0
  var end = scalars.count
  while start < end && scalars[start].value <= 0x20 { start += 1 }
  while end > start && scalars[end - 1].value <= 0x20 { end -= 1 }
  return String(String.UnicodeScalarView(scalars[start..<end]))
}

private func unboxXmlComment(_ text: String) -> String {
  guard let start = text.range(of: "(**"), let end = text.range(of: "**)", options: .backwards),
    start.lowerBound < end.lowerBound
  else { return text }
  let lines = splitXmlLines(text)
  guard let beginLine = lines.firstIndex(where: { $0.contains("(**") }),
    let endLine = lines.lastIndex(where: { $0.contains("**)") }), beginLine < endLine
  else { return text }
  return lines[(beginLine + 1)..<endLine].map { line in
    guard let begin = line.range(of: "(*"), let finish = line.range(of: "*)"),
      begin.lowerBound < finish.lowerBound
    else { return line }
    let start = line.index(begin.upperBound, offsetBy: 1, limitedBy: finish.lowerBound)
      ?? finish.lowerBound
    let slice = String(line[start..<finish.lowerBound])
    return trimXmlTrailingWhitespace(slice)
  }.joined(separator: "\n")
}

private func unboxXmlBackslashStarComment(_ text: String) -> String {
  let lines = splitXmlLines(text)
  let isCommentLine: (String) -> Bool = { trimXmlJava($0).hasPrefix("\\*") }
  if lines.filter(isCommentLine).count < lines.count / 2 { return text }
  return lines.map { line in
    guard isCommentLine(line), let range = line.range(of: "\\*") else { return line }
    let after = String(line[range.upperBound...])
    return after.hasPrefix(" ") ? String(after.dropFirst()) : after
  }.joined(separator: "\n")
}

private enum XmlExportedNode {
  case opAppl(OpApplNode)
  case numeral(NumeralNode)
  case string(StringNode)
  case decimal(DecimalNode)
  case letIn(LetInNode)
  case label(LabelNode)
  case opArg(OpArgNode)
  case at(AtNode)
  case substIn(SubstInNode)
  case instance(InstanceNode)
  case useOrHide(UseOrHideNode)
  case newSymb(NewSymbNode)
  case assumeProve(AssumeProveNode)
  case leafProof(LeafProofNode)
  case nonLeafProof(NonLeafProofNode)
  case defStep(DefStepNode)

  init(_ node: ExprNode) {
    switch node {
    case .opAppl(let node): self = .opAppl(node)
    case .numeral(let node): self = .numeral(node)
    case .string(let node): self = .string(node)
    case .decimal(let node): self = .decimal(node)
    case .letIn(let node): self = .letIn(node)
    case .label(let node): self = .label(node)
    case .at(let node): self = .at(node)
    case .substIn(let node): self = .substIn(node)
    }
  }

  init(_ node: ExprOrOpArgNode) {
    switch node {
    case .expr(let node): self.init(node)
    case .opArg(let node): self = .opArg(node)
    }
  }

  init(_ node: LevelNode) {
    switch node {
    case .expr(let node): self.init(node)
    case .assumeProve(let node): self = .assumeProve(node)
    case .newSymb(let node): self = .newSymb(node)
    }
  }

  init(_ node: ProofNode) {
    switch node {
    case .leafProof(let node): self = .leafProof(node)
    case .nonLeafProof(let node): self = .nonLeafProof(node)
    }
  }

  init(_ node: ProofPartNode) {
    switch node {
    case .proof(let node): self.init(node)
    case .defStep(let node): self = .defStep(node)
    }
  }
}

private func getXmlLevelFields(_ node: XmlExportedNode) -> LevelFields? {
  switch node {
  case .opAppl(let node): return node
  case .numeral(let node): return node
  case .string(let node): return node
  case .decimal(let node): return node
  case .letIn(let node): return node
  case .label(let node): return node
  case .opArg(let node): return node
  case .at(let node): return node
  case .substIn(let node): return node
  case .newSymb(let node): return node
  case .assumeProve(let node): return node
  case .leafProof(let node): return node
  case .nonLeafProof(let node): return node
  case .defStep(let node): return node
  case .instance, .useOrHide: return nil
  }
}

private func getXmlLocation(_ node: XmlExportedNode) -> SanyLocation? {
  switch node {
  case .opAppl(let node): return node.location
  case .numeral(let node): return node.location
  case .string(let node): return node.location
  case .decimal(let node): return node.location
  case .letIn(let node): return node.location
  case .label(let node): return node.location
  case .opArg(let node): return node.location
  case .at(let node): return node.location
  case .substIn(let node): return node.location
  case .instance(let node): return node.location
  case .useOrHide(let node): return node.location
  case .newSymb(let node): return node.location
  case .assumeProve(let node): return node.location
  case .leafProof(let node): return node.location
  case .nonLeafProof(let node): return node.location
  case .defStep(let node): return node.location
  }
}

private func xmlIsAbsent(_ node: XmlExportedNode) -> Bool {
  if case .opAppl(let node) = node, node.nullKind == .absent { return true }
  return false
}

private struct XmlExporter {
  let modules: [ModuleNode]
  let root: ModuleNode
  let options: XmlExportOptions

  private let isTlc174: Bool
  private var keys = Set<Int>()
  private var entries: [Int: XmlElement] = [:]
  private var entryOrder: [Int] = []
  private var isOtherBugSet = false
  private var javaStack: [JavaFrame] = []

  init(modules: [ModuleNode], root: ModuleNode, options: XmlExportOptions) {
    self.modules = modules
    self.root = root
    self.options = options
    self.isTlc174 = options.version == .v174
  }

  private func getJavaException(_ exception: String, _ frames: [JavaFrame]) -> XmlExportError {
    let trace = Array((javaStack + frames).reversed())
    let stackTrace = ([exception] + trace.map { "\tat tla2sany.\($0.at)" }).joined(separator: "\n")
    let unwound = trace.compactMap { frame -> String? in
      guard let failedFor = frame.failedFor else { return nil }
      return "failed for node.toString(): \(failedFor)\n with error \n\(stackTrace)\n"
    }.joined()
    return XmlExportError(
      message: stackTrace, unwound: unwound, exitCode: xmlExportUncaughtException)
  }

  private func getNullPointerException(_ call: JavaFrame) -> XmlExportError {
    getJavaException(
      "java.lang.NullPointerException: Cannot invoke \"tla2sany.semantic.\(call.nullType!).export(org.w3c.dom.Document, tla2sany.xml.SymbolContext)\" because \(call.nullValue!) is null",
      [call])
  }

  private func getUnsupportedKind(_ kind: Int) -> String {
    "java.lang.IllegalArgumentException: unsupported kind: \(kind) in xml export"
  }

  private mutating func getReference(
    _ node: XmlContextNode, _ call: JavaFrame? = nil
  ) throws -> XmlElement {
    if !keys.contains(node.id) {
      keys.insert(node.id)
      entryOrder.append(node.id)
      let frames = (call.map { [$0] } ?? [])
        + getXmlDefinitionFrames(
          getXmlDefinitionKind(node), formatSanyLocation(.location(node.location)))
      if isTlc174 { javaStack.append(contentsOf: frames) }
      defer { if isTlc174 { javaStack.removeLast(frames.count) } }
      entries[node.id] = try exportDefinition(node)
    }
    return xmlElement(getReferenceTag(node), [xmlText("UID", node.id)])
  }

  private func withLevel(_ element: XmlElement, _ node: LevelFields, _ location: SanyLocation?)
    -> XmlElement
  {
    let level = node.levelChecked == 0 ? [] : [xmlText("level", node.level)]
    let head: [XmlElement]
    if let location {
      head = [getLocationElement(location)] + level
    } else {
      head = level
    }
    var result = element
    result.children = head + element.children
    return result
  }

  private func withLevel(_ element: XmlElement, _ node: XmlExportedNode) -> XmlElement {
    guard let fields = getXmlLevelFields(node) else { return element }
    return withLevel(element, fields, getXmlLocation(node))
  }

  private mutating func getParamsElement(
    _ params: [SymbolNode], _ isLeibnizArg: [Bool]?, _ call: JavaFrame
  ) throws -> XmlElement {
    var children: [XmlElement] = []
    for (index, param) in params.enumerated() {
      var childrenForParam = [try getReference(.symbol(param), call)]
      if isLeibnizArg?[index] == true { childrenForParam.append(xmlElement("leibniz")) }
      children.append(xmlElement("leibnizparam", childrenForParam))
    }
    return xmlElement("params", children)
  }

  private func getPreCommentsElement(_ comments: [String]) -> [XmlElement] {
    let text = comments.map(trimXmlEnd).filter { !$0.isEmpty }.joined(separator: "\n")
    let cdata =
      options.isUncommented
      ? unboxXmlBackslashStarComment(unboxXmlComment(text)) : text
    return comments.isEmpty ? [] : [XmlElement(tag: "pre-comments", cdata: cdata)]
  }

  private mutating func exportDefinition(_ node: XmlContextNode) throws -> XmlElement {
    switch node {
    case .theorem(let node):
      var children: [XmlElement] = []
      if let definition = node.definition {
        children.append(
          xmlElement(
            "definition",
            [try getReference(.symbol(.thmOrAssumpDef(definition)), xmlCall("theoremDefinition"))]))
      }
      children.append(xmlElement("body", [try exportExpression(node.body, xmlCall("theorem"))]))
      if let proof = node.proof {
        children.append(try exportExpression(proof, xmlCall("proof")))
      }
      if node.isSuffices { children.append(xmlElement("suffices")) }
      return withLevel(xmlElement("TheoremNode", children), node, node.location)
    case .assume(let node):
      var children = [getLocationElement(node.location)]
      let bodyFields = getXmlLevelFields(XmlExportedNode(node.body))!
      if bodyFields.levelChecked != 0 { children.append(xmlText("level", bodyFields.level)) }
      if let definition = node.definition {
        children.append(
          xmlElement(
            "definition",
            [try getReference(.symbol(.thmOrAssumpDef(definition)), xmlCall("assumeDefinition"))]))
      }
      children.append(xmlElement("body", [try exportExpression(node.body, xmlCall("assume"))]))
      return xmlElement("AssumeNode", children)
    case .symbol(let symbol):
      switch symbol {
      case .formalParam(let node):
        return withLevel(
          xmlElement(
            "FormalParamNode",
            [xmlText("uniquename", node.name), xmlText("arity", node.arity)]),
          node, node.location)
      case .opDecl(let node):
        return withLevel(
          xmlElement(
            "OpDeclNode",
            [
              xmlText("uniquename", node.name), xmlText("arity", node.arity),
              xmlText("kind", node.declKind),
            ]),
          node, node.location)
      case .opDef(let node):
        if node.defKind == .numberedProofStep {
          let exception = getUnsupportedKind(37)
          if isTlc174 {
            throw getJavaException(exception, [xmlUnsupportedKindFrame])
          }
          throw XmlExportError(message: exception, exitCode: xmlExportUncaughtException)
        }
        if node.defKind == .moduleInstance {
          var children = [xmlText("uniquename", node.name)]
          if node.isLocal && !isTlc174 { children.append(xmlElement("local")) }
          return withLevel(xmlElement("ModuleInstanceKind", children), node, node.location)
        }
        let params = node.params ?? []
        if node.defKind == .builtIn {
          var children: [XmlElement] = [
            xmlText("uniquename", node.name), xmlText("arity", node.arity),
          ]
          if node.params != nil {
            children.append(
              try getParamsElement(
                params.map(SymbolNode.formalParam), node.isLeibnizArg, xmlCall("builtInParam")))
          }
          return withLevel(xmlElement("BuiltInKind", children), node, node.location)
        }
        guard let body = node.body else {
          if isTlc174 { throw getNullPointerException(xmlCall("body")) }
          throw XmlExportError(message: "The definition of \(node.name) has no body")
        }
        guard let module = node.module else {
          throw XmlExportError(message: "The definition of \(node.name) has no body")
        }
        var children: [XmlElement] = [
          xmlText("uniquename", node.name), xmlText("arity", node.arity),
        ]
        if !isTlc174 {
          let source = node.source ?? node
          children.append(
            xmlElement("originalOperator", [
              try getReference(.symbol(.opDef(source)))
            ]))
          children.append(
            xmlElement("originallyDefinedInModule", [
              try getReference(.symbol(.module(module)))
            ]))
        }
        children.append(
          xmlElement(
            "body",
            [
              try exportExpression(body, xmlCall("body"))
            ]))
        if node.params != nil || !isTlc174 {
          children.append(
            try getParamsElement(
              params.map(SymbolNode.formalParam), node.isLeibnizArg, xmlCall("param")))
        }
        if !isTlc174 { children.append(contentsOf: getPreCommentsElement(node.preComments)) }
        if node.inRecursive { children.append(xmlElement("recursive")) }
        if node.recursiveSection >= 0 && !isTlc174 {
          children.append(xmlText("recursiveSection", node.recursiveSection))
        }
        if node.isLocal && !isTlc174 { children.append(xmlElement("local")) }
        return withLevel(xmlElement("UserDefinedOpKind", children), node, node.location)
      case .thmOrAssumpDef(let node):
        let tag = node.isTheorem ? "TheoremDefNode" : "AssumeDef"
        let body = try exportExpression(node.body, xmlCall("theoremDefinitionBody"))
        return withLevel(
          xmlElement(tag, [xmlText("uniquename", node.name), body]), node, node.location)
      case .module(let node):
        return xmlElement(
          "ModuleNode", [getLocationElement(node.location)] + (try exportModuleChildren(node)))
      }
    }
  }

  private mutating func exportModuleChildren(_ module: ModuleNode) throws -> [XmlElement] {
    let isRestricted = options.isRestricted
    let isExported: (ModuleNode?) -> Bool = { node in
      !isRestricted || node === module
    }
    var children: [XmlElement] = [xmlText("uniquename", module.name)]
    if !isTlc174 {
      let names = Array(Set(module.extendees.map(\.name))).sorted()
      children.append(
        xmlElement("extends", names.map { xmlText("uniquename", $0) }))
    }
    for declaration in getDeclarations(module, CONSTANT_DECL_KIND) where isExported(declaration.module)
    {
      children.append(try getReference(.symbol(.opDecl(declaration)), xmlCall("constant")))
    }
    for declaration in getDeclarations(module, VARIABLE_DECL_KIND) where isExported(declaration.module)
    {
      children.append(try getReference(.symbol(.opDecl(declaration)), xmlCall("variable")))
    }
    for definition in getOpDefs(module) where isExported(definition.module) {
      children.append(try getReference(.symbol(.opDef(definition)), xmlCall("definition")))
    }
    for topLevel in module.topLevel {
      switch topLevel {
      case .instance(let node):
        children.append(try exportExpression(XmlExportedNode.instance(node), xmlCall("topLevel")))
      case .useOrHide(let node):
        children.append(try exportExpression(XmlExportedNode.useOrHide(node), xmlCall("topLevel")))
      case .assume(let node):
        children.append(try getReference(.assume(node), xmlCall("topLevel")))
      case .theorem(let node):
        children.append(try getReference(.theorem(node), xmlCall("topLevel")))
      }
    }
    if !isTlc174 {
      for definition in module.definitions {
        if case .symbol(.module(let inner)) = definition {
          children.append(try getReference(.symbol(.module(inner))))
        }
      }
    }
    return children
  }

  private mutating func exportSubst(_ subst: Subst, _ call: JavaFrame) throws -> XmlElement {
    if isTlc174 { javaStack.append(call) }
    defer { if isTlc174 { javaStack.removeLast() } }
    return xmlElement(
      "Subst",
      [
        try getReference(.symbol(.opDecl(subst.op)), xmlCall("substOperator")),
        try exportExpression(subst.expr, xmlCall("substExpression")),
      ])
  }

  private mutating func exportApplication(_ node: OpApplNode) throws -> XmlElement {
    if node.nullKind != nil && isTlc174 {
      throw getJavaException(
        getUnsupportedKind(0),
        [xmlCall("operator")]
          + getXmlDefinitionFrames(.symbol, xmlInBuiltins)
          + [xmlUnsupportedKindFrame])
    }
    if let last = node.operands.last, node.operator.name == "$Case", node.operands.count > 1,
      let lastOperand = last,
      case .expr(.opAppl(let lastAppl)) = lastOperand,
      lastAppl.operator.name == "$Pair",
      let firstOperand = lastAppl.operands.first, firstOperand == nil
    {
      isOtherBugSet = true
    }
    let `operator` = try getReference(.symbol(node.operator), xmlCall("operator"))
    var operands: [XmlElement] = []
    for (index, operand) in node.operands.enumerated() {
      if operand == nil
        || (index == 0 && isOtherBugSet && operand.map { xmlIsAbsent(.init($0)) } == true)
      {
        if isTlc174 {
          operands.append(xmlText("StringNode", "$Other"))
        } else {
          operands.append(xmlElement("StringNode", [xmlText("StringValue", "$Other")]))
        }
      } else if let operand {
        operands.append(try exportExpression(operand, xmlCall("operand")))
      }
    }
    var children: [XmlElement] = [
      xmlElement("operator", [`operator`]), xmlElement("operands", operands),
    ]
    if node.unbounded != nil || node.bounded != nil {
      var bound: [XmlElement] = []
      for (index, symbol) in (node.unbounded ?? []).enumerated() {
        var childrenForSymbol = [try getReference(.symbol(.formalParam(symbol)), xmlCall("unbound"))]
        if node.tupleOrs?[index] == true { childrenForSymbol.append(xmlElement("tuple")) }
        bound.append(xmlElement("unbound", childrenForSymbol))
      }
      for (index, symbols) in (node.bounded ?? []).enumerated() {
        var childrenForBound: [XmlElement] = []
        for symbol in symbols {
          childrenForBound.append(
            try getReference(.symbol(.formalParam(symbol)), xmlCall("bound")))
        }
        if node.tupleOrs?[index] == true { childrenForBound.append(xmlElement("tuple")) }
        childrenForBound.append(
          try exportExpression(.expr(node.ranges[index]), xmlCall("range")))
        bound.append(xmlElement("bound", childrenForBound))
      }
      children.append(xmlElement("boundSymbols", bound))
    }
    return xmlElement("OpApplNode", children)
  }

  private mutating func exportFact(_ fact: FactNode, _ call: JavaFrame) throws -> XmlElement {
    switch fact {
    case .module(let node):
      return try getReference(.symbol(.module(node)), call)
    case .opDef(let node):
      return try getReference(.symbol(.opDef(node)), call)
    case .levelNode(let node):
      return try exportExpression(node, call)
    }
  }

  private mutating func exportExpression(_ node: XmlExportedNode, _ call: JavaFrame) throws
    -> XmlElement
  {
    if !isTlc174 { return try exportLevelNode(node) }
    if case .opAppl(let app) = node, app.nullKind == .absent, call.isExpressionCall {
      throw getNullPointerException(call)
    }
    let location = getXmlLocation(node) ?? .zero
    if isTlc174 {
      javaStack.append(call)
      javaStack.append(
        JavaFrame(at: xmlSemanticExport, failedFor: formatSanyLocation(.location(location))))
      javaStack.append(JavaFrame(at: xmlLevelExport))
    }
    defer { if isTlc174 { javaStack.removeLast(3) } }
    return try exportLevelNode(node)
  }

  private mutating func exportExpression(_ node: ExprOrOpArgNode, _ call: JavaFrame) throws
    -> XmlElement
  {
    try exportExpression(XmlExportedNode(node), call)
  }

  private mutating func exportExpression(_ node: ExprNode, _ call: JavaFrame) throws -> XmlElement {
    try exportExpression(XmlExportedNode(node), call)
  }

  private mutating func exportExpression(_ node: LevelNode, _ call: JavaFrame) throws -> XmlElement {
    try exportExpression(XmlExportedNode(node), call)
  }

  private mutating func exportExpression(_ node: ProofNode, _ call: JavaFrame) throws -> XmlElement {
    try exportExpression(XmlExportedNode(node), call)
  }

  private mutating func exportExpression(_ node: ProofStepNode, _ call: JavaFrame) throws -> XmlElement {
    switch node {
    case .theorem(let theorem):
      return try getReference(.theorem(theorem), call)
    case .defStep(let node):
      return try exportExpression(XmlExportedNode.defStep(node), call)
    case .useOrHide(let node):
      return try exportExpression(XmlExportedNode.useOrHide(node), call)
    case .instance(let node):
      return try exportExpression(XmlExportedNode.instance(node), call)
    }
  }

  private mutating func exportExpression(_ node: ProofPartNode, _ call: JavaFrame) throws -> XmlElement {
    try exportExpression(XmlExportedNode(node), call)
  }

  private mutating func exportLevelNode(_ exported: XmlExportedNode) throws -> XmlElement {
    switch exported {
    case .opAppl(let node):
      return withLevel(try exportApplication(node), exported)
    case .numeral(let node):
      return withLevel(xmlElement("NumeralNode", [xmlText("IntValue", node.value)]), exported)
    case .string(let node):
      return withLevel(
        xmlElement("StringNode", [xmlText("StringValue", node.value)]), exported)
    case .decimal(let node):
      var children = [
        xmlText("mantissa", node.mantissa), xmlText("exponent", node.exponent),
      ]
      if !isTlc174 {
        children.append(xmlText("integralPart", node.integralPart))
        children.append(xmlText("fractionalPart", node.fractionalPart))
      }
      return withLevel(xmlElement("DecimalNode", children), exported)
    case .letIn(let node):
      let body = try exportExpression(node.body, xmlCall("letBody"))
      var defs: [XmlElement] = []
      for definition in node.opDefs {
        defs.append(try getReference(toXmlContextNode(definition), xmlCall("letDefinition")))
      }
      return withLevel(
        xmlElement(
          "LetInNode", [xmlElement("body", [body]), xmlElement("opDefs", defs)]), exported)
    case .label(let node):
      return withLevel(
        xmlElement(
          "LabelNode",
          [
            xmlText("uniquename", node.name), xmlText("arity", node.params.count),
            xmlElement("body", [try exportExpression(node.body, xmlCall("labelBody"))]),
            xmlElement(
              "params",
              try node.params.map { try getReference(.symbol(.formalParam($0)), xmlCall("labelParam")) }),
          ]), exported)
    case .opArg(let node):
      return withLevel(
        xmlElement(
          "OpArgNode",
          [xmlElement("argument", [try getReference(.symbol(node.op), xmlCall("argument"))])]),
        exported)
    case .at(let node):
      guard let object = node.except.operands.first.flatMap({ $0 }),
        let components = node.component.operands.first.flatMap({ $0 })
      else {
        throw XmlExportError(message: "An @ refers to an incomplete EXCEPT")
      }
      return withLevel(
        xmlElement(
          "AtNode",
          [
            try exportExpression(object, xmlCall("exceptObject")),
            try exportExpression(components, xmlCall("exceptComponents")),
          ]), exported)
    case .substIn(let node):
      let calls = xmlSubstInCalls[node.isAPSubstIn]!
      var substs: [XmlElement] = []
      for subst in node.substs {
        substs.append(try exportSubst(subst, calls.subst))
      }
      let body = try exportExpression(node.body, calls.body)
      var children = [
        xmlElement("substs", substs),
        xmlElement("body", [body]),
        xmlElement("instFrom", [
          try getReference(.symbol(.module(node.instantiatingModule)), calls.from)
        ]),
        xmlElement("instTo", [
          try getReference(.symbol(.module(node.instantiatedModule)), calls.to)
        ]),
      ]
      let tag = node.isAPSubstIn ? "APSubstInNode" : "SubstInNode"
      return withLevel(xmlElement(tag, children), exported)
    case .instance(let node):
      var substs: [XmlElement] = []
      for subst in node.substs {
        substs.append(try exportSubst(subst, xmlCall("instanceSubst")))
      }
      var params: [XmlElement] = []
      for param in node.params {
        params.append(try getReference(.symbol(.formalParam(param)), xmlCall("instanceParam")))
      }
      var children: [XmlElement] = [
        getLocationElement(node.location),
        xmlText("level", 0),
      ]
      if let name = node.name { children.append(xmlText("uniquename", name)) }
      children.append(xmlText("module", node.module.name))
      children.append(xmlElement("substs", substs))
      children.append(xmlElement("params", params))
      if node.isLocal && !isTlc174 { children.append(xmlElement("local")) }
      return xmlElement("InstanceNode", children)
    case .useOrHide(let node):
      var facts: [XmlElement] = []
      for fact in node.facts { facts.append(try exportFact(fact, xmlCall("useFact"))) }
      var defs: [XmlElement] = []
      for definition in node.defs {
        defs.append(try getReference(getXmlContextNode(definition), xmlCall("useDefinition")))
      }
      var children = [
        xmlElement("facts", facts), xmlElement("defs", defs),
      ]
      if node.isOnly { children.append(xmlElement("only")) }
      if node.isHide { children.append(xmlElement("hide")) }
      return withLevel(xmlElement("UseOrHideNode", children), exported)
    case .newSymb(let node):
      var children: [XmlElement] = [
        try getReference(.symbol(.opDecl(node.declaration)), xmlCall("newDeclaration"))
      ]
      if let set = node.set, !(isTlc174 && xmlIsAbsent(XmlExportedNode(set))) {
        children.append(try exportExpression(set, xmlCall("newSet")))
      }
      return withLevel(xmlElement("NewSymbNode", children), exported)
    case .assumeProve(let node):
      var assumptions: [XmlElement] = []
      for assumption in node.assumptions {
        assumptions.append(try exportExpression(assumption, xmlCall("assumption")))
      }
      var children = [
        xmlElement("assumes", assumptions),
        xmlElement("prove", [try exportExpression(node.goal, xmlCall("goal"))]),
      ]
      if node.isSuffices { children.append(xmlElement("suffices")) }
      if node.isBoxed { children.append(xmlElement("boxed")) }
      return withLevel(xmlElement("AssumeProveNode", children), exported)
    case .leafProof(let node):
      let isObvious = node.facts.isEmpty && node.defs.isEmpty
      let element: XmlElement
      if node.isOmitted {
        element = xmlElement("omitted")
      } else if isObvious {
        element = xmlElement("obvious")
      } else {
        var facts: [XmlElement] = []
        for fact in node.facts { facts.append(try exportFact(fact, xmlCall("byFact"))) }
        var defs: [XmlElement] = []
        for definition in node.defs {
          defs.append(try getReference(getXmlContextNode(definition), xmlCall("byDefinition")))
        }
        var children = [xmlElement("facts", facts), xmlElement("defs", defs)]
        if node.isOnly { children.append(xmlElement("only")) }
        element = xmlElement("by", children)
      }
      return withLevel(element, exported)
    case .nonLeafProof(let node):
      var children: [XmlElement] = []
      if !isTlc174 { children.append(xmlText("proofLevel", node.proofLevel)) }
      for step in node.steps {
        switch step {
        case .theorem(let theorem):
          children.append(try getReference(.theorem(theorem), xmlCall("step")))
        default:
          children.append(try exportExpression(step, xmlCall("step")))
        }
      }
      return withLevel(xmlElement("steps", children), exported)
    case .defStep(let node):
      var children: [XmlElement] = []
      for definition in node.defs {
        children.append(try getReference(.symbol(.opDef(definition)), xmlCall("defStep")))
      }
      return withLevel(xmlElement("DefStepNode", children), exported)
    }
  }

  mutating func exportSpecificationDocument() throws -> XmlElement {
    var moduleReferences: [XmlElement] = []
    for module in options.isRestricted ? [root] : modules {
      moduleReferences.append(try getReference(.symbol(.module(module)), xmlCall("main")))
    }
    let capacity = getHashMapCapacity(entries.count)
    let orderedEntries = entryOrder.enumerated().sorted { left, right in
      let leftBucket = getHashMapBucket(Int32(left.element), capacity)
      let rightBucket = getHashMapBucket(Int32(right.element), capacity)
      if leftBucket != rightBucket { return leftBucket < rightBucket }
      return left.offset < right.offset
    }
    let context = xmlElement(
      "context",
      orderedEntries.map { _, id in
        xmlElement("entry", [xmlText("UID", id), entries[id]!])
      })
    return xmlElement(
      "modules",
      [xmlText("RootModule", root.name), context] + moduleReferences)
  }
}

private func getXmlContextNode(_ node: ProofDefNode) -> XmlContextNode {
  switch node {
  case .opDef(let node): return .symbol(.opDef(node))
  case .thmOrAssumpDef(let node): return .symbol(.thmOrAssumpDef(node))
  case .module(let node): return .symbol(.module(node))
  }
}

private func toXmlContextNode(_ definition: AnyDefNode) -> XmlContextNode {
  switch definition {
  case .opDef(let node): return .symbol(.opDef(node))
  case .thmOrAssumpDef(let node): return .symbol(.thmOrAssumpDef(node))
  }
}

func exportSanyXml(
  _ specification: SanySpecification,
  options: XmlExportOptions = XmlExportOptions()
) throws -> String {
  var exporter = XmlExporter(
    modules: specification.modules, root: specification.root, options: options)
  let document = try exporter.exportSpecificationDocument()
  if let unrepresentable = findUnrepresentableXmlCharacter(document) {
    let codePoint = String(unrepresentable.character.value, radix: 16, uppercase: true)
    let padded = String(repeating: "0", count: max(0, 4 - codePoint.count)) + codePoint
    throw XmlExportError(
      message:
        "The spec contains the character U+\(padded) in the \(unrepresentable.tag) element. XML 1.0 cannot represent that character in character data, not even as a numeric character reference, so the spec cannot be exported until the character is removed from it.",
      exitCode: xmlExportUnrepresentableCharacter)
  }
  var lines = ["<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?>"]
  printXmlElement(document, depth: 0, indentAmount: options.isTerse ? 0 : 2, lines: &lines)
  return options.isTerse ? lines.joined() : lines.joined(separator: "\n") + "\n"
}
