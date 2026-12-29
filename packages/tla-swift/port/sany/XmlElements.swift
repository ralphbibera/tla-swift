/// tla-ts src/sany/xml.ts, lines 31-356
import Foundation

enum XmlExportExitCode {
  static let uncaughtException: Int = 1
  static let argsParsingFailure: Int = 1
  static let specParsingFailure: Int = 2
  static let unrepresentableCharacter: Int = 7
}

func getUnsupportedKind(_ kind: Int) -> String {
  return "java.lang.IllegalArgumentException: unsupported kind: \(kind) in xml export"
}

func createElement(_ tag: String, _ children: [XmlElement] = []) -> XmlElement {
  return XmlElement(tag: tag, children: children)
}

func createText(_ tag: String, _ text: String) -> XmlElement {
  return XmlElement(tag: tag, text: text, children: [])
}

func createText(_ tag: String, _ number: Int) -> XmlElement {
  return XmlElement(tag: tag, text: String(number), children: [])
}

private nonisolated(unsafe) let xmlEntities: OrderedMap<String, String> = OrderedMap([
  (key: "&", value: "&amp;"),
  (key: "<", value: "&lt;"),
  (key: ">", value: "&gt;"),
  (key: "\r", value: "&#13;"),
])

func escapeXml(_ text: String) -> String {
  var result = ""
  for scalar in text.unicodeScalars {
    if scalar.value >= 0x10000 {
      result += "&#\(scalar.value);"
    } else if let replacement = xmlEntities.get(String(scalar)) {
      result += replacement
    } else {
      result.unicodeScalars.append(scalar)
    }
  }
  return result
}

func findUnrepresentable(_ element: XmlElement) -> (character: String, tag: String)? {
  if let content = element.cdata ?? element.text {
    if let scalar = content.unicodeScalars.first(where: { scalar in
      let value = scalar.value
      return
        !(value == 0x9 || value == 0xA || value == 0xD || (0x20...0xD7FF).contains(value)
        || (0xE000...0xFFFD).contains(value) || (0x10000...0x10FFFF).contains(value))
    }) {
      return (character: String(scalar), tag: element.tag)
    }
  }
  for child in element.children {
    let found = findUnrepresentable(child)
    if found != nil { return found }
  }
  return nil
}

func printElement(_ element: XmlElement, _ depth: Int, _ indentAmount: Int, _ lines: inout [String])
{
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
    printElement(child, depth + 1, indentAmount, &lines)
  }
  lines.append("\(indent)</\(element.tag)>")
}

func getLocationElement(_ location: SanyLocation) -> XmlElement {
  return createElement(
    "location",
    [
      createElement(
        "column",
        [
          createText("begin", location.beginColumn),
          createText("end", location.endColumn),
        ]),
      createElement(
        "line",
        [
          createText("begin", location.beginLine),
          createText("end", location.endLine),
        ]),
      createText("filename", location.file),
    ])
}

func getReferenceTag(_ node: ContextNode) -> String {
  switch node {
  case .symbol(.formalParam):
    return "FormalParamNodeRef"
  case .symbol(.opDecl):
    return "OpDeclNodeRef"
  case .symbol(.module):
    return "ModuleNodeRef"
  case .theorem:
    return "TheoremNodeRef"
  case .assume:
    return "AssumeNodeRef"
  case .symbol(.thmOrAssumpDef(let definition)):
    return definition.isTheorem ? "TheoremDefRef" : "AssumeDefRef"
  case .symbol(.opDef(let definition)):
    return definition.defKind == .userDefined
      ? "UserDefinedOpKindRef"
      : definition.defKind == .builtIn
        ? "BuiltInKindRef"
        : "ModuleInstanceKindRef"
  }
}

enum JavaCalls {
  static let main = JavaFrame(at: "xml.XMLExporter.main(XMLExporter.java:145)")
  static let constant = JavaFrame(at: "semantic.ModuleNode.getSymbolElement(ModuleNode.java:1228)")
  static let variable = JavaFrame(at: "semantic.ModuleNode.getSymbolElement(ModuleNode.java:1236)")
  static let definition = JavaFrame(
    at: "semantic.ModuleNode.getSymbolElement(ModuleNode.java:1244)")
  static let topLevel = JavaFrame(at: "semantic.ModuleNode.getSymbolElement(ModuleNode.java:1268)")
  static let body = JavaFrame(
    at: "semantic.OpDefNode.getSymbolElement(OpDefNode.java:1392)",
    nullType: "ExprNode",
    nullValue: "\"this.body\"")
  static let param = JavaFrame(at: "semantic.OpDefNode.getSymbolElement(OpDefNode.java:1397)")
  static let builtInParam = JavaFrame(
    at: "semantic.OpDefNode.getSymbolElement(OpDefNode.java:1413)")
  static let theoremDefinitionBody = JavaFrame(
    at: "semantic.ThmOrAssumpDefNode.getSymbolElement(ThmOrAssumpDefNode.java:663)",
    nullType: "LevelNode",
    nullValue: "\"this.body\"")
  static let theoremDefinition = JavaFrame(
    at: "semantic.TheoremNode.getLevelElement(TheoremNode.java:439)")
  static let theorem = JavaFrame(
    at: "semantic.TheoremNode.getLevelElement(TheoremNode.java:444)",
    nullType: "LevelNode",
    nullValue: "the return value of \"tla2sany.semantic.TheoremNode.getTheorem()\"")
  static let proof = JavaFrame(at: "semantic.TheoremNode.getLevelElement(TheoremNode.java:447)")
  static let assumeDefinition = JavaFrame(
    at: "semantic.AssumeNode.getLevelElement(AssumeNode.java:249)")
  static let assume = JavaFrame(
    at: "semantic.AssumeNode.getLevelElement(AssumeNode.java:254)",
    nullType: "ExprNode",
    nullValue: "the return value of \"tla2sany.semantic.AssumeNode.getAssume()\"")
  static let `operator` = JavaFrame(
    at: "semantic.OpApplNode.getLevelElement(OpApplNode.java:1315)")
  static let operand = JavaFrame(
    at: "semantic.OpApplNode.getLevelElement(OpApplNode.java:1326)",
    nullType: "ExprOrOpArgNode",
    nullValue: "\"this.operands[i]\"")
  static let unbound = JavaFrame(at: "semantic.OpApplNode.getLevelElement(OpApplNode.java:1337)")
  static let bound = JavaFrame(at: "semantic.OpApplNode.getLevelElement(OpApplNode.java:1347)")
  static let range = JavaFrame(
    at: "semantic.OpApplNode.getLevelElement(OpApplNode.java:1349)",
    nullType: "ExprNode",
    nullValue: "\"this.ranges[i]\"")
  static let letBody = JavaFrame(
    at: "semantic.LetInNode.getLevelElement(LetInNode.java:301)",
    nullType: "ExprNode",
    nullValue: "\"this.body\"")
  static let letDefinition = JavaFrame(
    at: "semantic.LetInNode.getLevelElement(LetInNode.java:303)")
  static let labelBody = JavaFrame(
    at: "semantic.LabelNode.getLevelElement(LabelNode.java:341)",
    nullType: "LevelNode",
    nullValue: "\"this.body\"")
  static let labelParam = JavaFrame(
    at: "semantic.LabelNode.getLevelElement(LabelNode.java:343)")
  static let argument = JavaFrame(at: "semantic.OpArgNode.getLevelElement(OpArgNode.java:150)")
  static let exceptObject = JavaFrame(at: "semantic.AtNode.getLevelElement(AtNode.java:180)")
  static let exceptComponents = JavaFrame(at: "semantic.AtNode.getLevelElement(AtNode.java:181)")
  static let substOperator = JavaFrame(at: "semantic.Subst.export(Subst.java:258)")
  static let substExpression = JavaFrame(
    at: "semantic.Subst.export(Subst.java:259)",
    nullType: "ExprOrOpArgNode",
    nullValue: "\"this.expr\"")
  static let instanceSubst = JavaFrame(
    at: "semantic.InstanceNode.getLevelElement(InstanceNode.java:447)")
  static let instanceParam = JavaFrame(
    at: "semantic.InstanceNode.getLevelElement(InstanceNode.java:452)")
  static let useFact = JavaFrame(
    at: "semantic.UseOrHideNode.getLevelElement(UseOrHideNode.java:175)",
    nullType: "LevelNode",
    nullValue: "\"this.facts[i]\"")
  static let useDefinition = JavaFrame(
    at: "semantic.UseOrHideNode.getLevelElement(UseOrHideNode.java:176)")
  static let newDeclaration = JavaFrame(
    at: "semantic.NewSymbNode.getLevelElement(NewSymbNode.java:202)")
  static let newSet = JavaFrame(at: "semantic.NewSymbNode.getLevelElement(NewSymbNode.java:204)")
  static let assumption = JavaFrame(
    at: "semantic.AssumeProveNode.getLevelElement(AssumeProveNode.java:404)",
    nullType: "SemanticNode",
    nullValue: "\"assumes[i]\"")
  static let goal = JavaFrame(
    at: "semantic.AssumeProveNode.getLevelElement(AssumeProveNode.java:406)",
    nullType: "ExprNode",
    nullValue: "the return value of \"tla2sany.semantic.AssumeProveNode.getProve()\"")
  static let byFact = JavaFrame(
    at: "semantic.LeafProofNode.getLevelElement(LeafProofNode.java:154)",
    nullType: "LevelNode",
    nullValue: "\"this.facts[i]\"")
  static let byDefinition = JavaFrame(
    at: "semantic.LeafProofNode.getLevelElement(LeafProofNode.java:155)")
  static let step = JavaFrame(
    at: "semantic.NonLeafProofNode.getLevelElement(NonLeafProofNode.java:228)",
    nullType: "LevelNode",
    nullValue: "\"this.steps[i]\"")
  static let defStep = JavaFrame(at: "semantic.DefStepNode.getLevelElement(DefStepNode.java:99)")
}

let substInCalls: [SubstInKind: SubstInCalls] = [
  .substIn: SubstInCalls(
    subst: JavaFrame(at: "semantic.SubstInNode.getLevelElement(SubstInNode.java:530)"),
    body: JavaFrame(
      at: "semantic.SubstInNode.getLevelElement(SubstInNode.java:533)",
      nullType: "ExprNode",
      nullValue: "\"this.body\""),
    from: JavaFrame(at: "semantic.SubstInNode.getLevelElement(SubstInNode.java:536)"),
    to: JavaFrame(at: "semantic.SubstInNode.getLevelElement(SubstInNode.java:540)")),
  .apSubstIn: SubstInCalls(
    subst: JavaFrame(at: "semantic.APSubstInNode.getLevelElement(APSubstInNode.java:460)"),
    body: JavaFrame(
      at: "semantic.APSubstInNode.getLevelElement(APSubstInNode.java:463)",
      nullType: "LevelNode",
      nullValue: "\"this.body\""),
    from: JavaFrame(at: "semantic.APSubstInNode.getLevelElement(APSubstInNode.java:466)"),
    to: JavaFrame(at: "semantic.APSubstInNode.getLevelElement(APSubstInNode.java:470)")),
]

let semanticExport = "semantic.SemanticNode.export(SemanticNode.java:379)"
let levelExport = "semantic.LevelNode.getSemanticElement(LevelNode.java:333)"
let unsupportedKindFrame = JavaFrame(
  at: "semantic.OpDefNode.getSymbolElement(OpDefNode.java:1424)")
let inBuiltins = formatSanyLocation(SanyMessageLocation.module("--TLA+ BUILTINS--"))

func getDefinitionFrames(_ node: ContextNode, _ location: String) -> [JavaFrame] {
  let exportAt: String
  let putLine: Int
  let definitionAt: String
  switch node {
  case .theorem:
    exportAt = "TheoremNode.export(TheoremNode.java:456)"
    putLine = 70
    definitionAt = "TheoremNode.exportDefinition(TheoremNode.java:404)"
  case .assume:
    exportAt = "AssumeNode.export(AssumeNode.java:263)"
    putLine = 80
    definitionAt = "AssumeNode.exportDefinition(AssumeNode.java:207)"
  case .symbol(let symbol):
    if case .thmOrAssumpDef = symbol {
      exportAt = "ThmOrAssumpDefNode.export(ThmOrAssumpDefNode.java:671)"
    } else {
      exportAt = "SymbolNode.export(SymbolNode.java:177)"
    }
    putLine = 60
    definitionAt = "SymbolNode.exportDefinition(SymbolNode.java:138)"
  }
  return [
    JavaFrame(at: "semantic.\(exportAt)"),
    JavaFrame(at: "xml.SymbolContext.put(SymbolContext.java:\(putLine))"),
    JavaFrame(at: "semantic.\(definitionAt)", failedFor: location),
  ]
}

func splitLines(_ text: String) -> [String] {
  let units = Array(text.utf16)
  var lines: [String] = []
  var start = 0
  for index in 0..<units.count {
    if units[index] == 0x0A {
      let end = index > start && units[index - 1] == 0x0D ? index - 1 : index
      lines.append(String(decoding: units[start..<end], as: UTF16.self))
      start = index + 1
    }
  }
  lines.append(String(decoding: units[start..<units.count], as: UTF16.self))
  while lines.last == "" {
    lines.removeLast()
  }
  return lines
}

// eslint-disable-next-line no-control-regex
func unboxComment(_ text: String) -> String {
  let start = text.range(of: "(**")?.lowerBound.utf16Offset(in: text) ?? -1
  let end = text.range(of: "**)", options: .backwards)?.lowerBound.utf16Offset(in: text) ?? -1
  if start < 0 || end <= start { return text }
  let lines = splitLines(text)
  let beginLine = lines.firstIndex(where: { $0.contains("(**") }) ?? -1
  let endLine = lines.lastIndex(where: { $0.contains("**)") }) ?? -1
  if beginLine < 0 || beginLine >= endLine { return text }
  return lines[(beginLine + 1)..<endLine].map { line in
    let begin = line.range(of: "(*")?.lowerBound.utf16Offset(in: line) ?? -1
    let finish = line.range(of: "*)")?.lowerBound.utf16Offset(in: line) ?? -1
    if begin < 0 || finish <= begin { return line }
    let units = Array(line.utf16)
    let sliceStart = begin + 3
    let sliceEnd = max(sliceStart, finish)
    let slice = Array(units[min(sliceStart, units.count)..<min(sliceEnd, units.count)])
    var trimmedEnd = slice.count
    while trimmedEnd > 0 {
      let unit = slice[trimmedEnd - 1]
      let isWhitespace =
        (0x09...0x0D).contains(unit) || (0x1C...0x20).contains(unit) || unit == 0x1680
        || (0x2000...0x2006).contains(unit) || (0x2008...0x200A).contains(unit)
        || unit == 0x2028 || unit == 0x2029 || unit == 0x205F || unit == 0x3000
      if !isWhitespace { break }
      trimmedEnd -= 1
    }
    return String(decoding: slice[0..<trimmedEnd], as: UTF16.self)
  }.joined(separator: "\n")
}

func unboxBackslashStarComment(_ text: String) -> String {
  let lines = splitLines(text)
  let isCommentLine: (String) -> Bool = { line in
    let trimmed = trimJava(Array(line.utf16))
    return trimmed.count >= 2 && trimmed[0] == 0x5C && trimmed[1] == 0x2A
  }
  if lines.filter(isCommentLine).count < lines.count / 2 { return text }
  return lines.map { line in
    if !isCommentLine(line) { return line }
    let units = Array(line.utf16)
    let start = (line.range(of: "\\*")?.lowerBound.utf16Offset(in: line) ?? -1) + 2
    let sliceStart = start < units.count && units[start] == 0x20 ? start + 1 : start
    return String(decoding: Array(units.dropFirst(sliceStart)), as: UTF16.self)
  }.joined(separator: "\n")
}
