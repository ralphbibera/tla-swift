import Foundation

enum SwiftReferenceCanonical {
  private static func containsReference(
    _ type: SwiftSourceType, classes: [String: SwiftSourceClass],
    structs: [String: SwiftSourceStruct], visited: Set<String> = []
  ) -> Bool {
    switch type {
    case .named(let name):
      if classes[name] != nil { return true }
      guard !visited.contains(name), let declaration = structs[name] else { return false }
      var seen = visited
      seen.insert(name)
      return declaration.fields.contains {
        containsReference($0.type, classes: classes, structs: structs, visited: seen)
      }
    case .optional(let inner), .array(let inner), .set(let inner):
      return containsReference(inner, classes: classes, structs: structs, visited: visited)
    case .dictionary(let key, let value):
      return containsReference(key, classes: classes, structs: structs, visited: visited)
        || containsReference(value, classes: classes, structs: structs, visited: visited)
    case .tuple(let elements):
      return elements.contains {
        containsReference($0, classes: classes, structs: structs, visited: visited)
      }
    case .labeledTuple(let fields):
      return fields.contains {
        containsReference($0.type, classes: classes, structs: structs, visited: visited)
      }
    case .function(let parameters, let result):
      return parameters.contains {
        containsReference($0, classes: classes, structs: structs, visited: visited)
      } || containsReference(result, classes: classes, structs: structs, visited: visited)
    case .int, .uint, .bool, .string:
      return false
    }
  }

  private static func fieldType(
    _ field: SwiftSourceClassField, classes: [String: SwiftSourceClass]
  ) -> SwiftSourceType? {
    if let declared = field.declaredType { return declared }
    guard let initial = field.initial else { return nil }
    switch initial {
    case .integer: return .int
    case .boolean: return .bool
    case .string: return .string
    case .call(let name, let arguments) where arguments.isEmpty && classes[name] != nil:
      return .named(name)
    default: return nil
    }
  }

  private static func sequenceOfRefs(
    _ type: SwiftSourceType, expression: String, classes: [String: SwiftSourceClass],
    structs: [String: SwiftSourceStruct], depth: Int = 0
  ) -> String {
    if !containsReference(type, classes: classes, structs: structs) { return "<<>>" }
    switch type {
    case .named(let name):
      if classes[name] != nil {
        return "<< <<\"\(name)\", \(expression)>> >>"
      }
      guard let declaration = structs[name] else { return "<<>>" }
      let parts = declaration.fields.map { field in
        sequenceOfRefs(
          field.type, expression: "\(expression).\(field.name)", classes: classes,
          structs: structs, depth: depth)
      }.filter { $0 != "<<>>" }
      return parts.isEmpty ? "<<>>" : parts.joined(separator: " \\o ")
    case .optional(let inner):
      return
        "IF \(expression) = Null THEN <<>> ELSE \(sequenceOfRefs(inner, expression: expression, classes: classes, structs: structs, depth: depth))"
    case .array(let inner):
      let index = "TlaSwiftIdx\(depth)"
      return
        "TlaSwiftFlatten([\(index) \\in DOMAIN \(expression) |-> \(sequenceOfRefs(inner, expression: "\(expression)[\(index)]", classes: classes, structs: structs, depth: depth + 1))])"
    case .dictionary(_, let value):
      let key = "TlaSwiftKey\(depth)"
      return
        "TlaSwiftFlatten([\(key) \\in DOMAIN \(expression) |-> \(sequenceOfRefs(value, expression: "\(expression)[\(key)]", classes: classes, structs: structs, depth: depth + 1))])"
    case .tuple(let elements):
      let parts = elements.enumerated().map { index, element in
        sequenceOfRefs(
          element, expression: "\(expression)[\(index + 1)]", classes: classes,
          structs: structs, depth: depth)
      }.filter { $0 != "<<>>" }
      return parts.isEmpty ? "<<>>" : parts.joined(separator: " \\o ")
    case .labeledTuple(let fields):
      let parts = fields.map { field in
        sequenceOfRefs(
          field.type, expression: "\(expression).\(field.name)", classes: classes,
          structs: structs, depth: depth)
      }.filter { $0 != "<<>>" }
      return parts.isEmpty ? "<<>>" : parts.joined(separator: " \\o ")
    case .set, .function, .int, .uint, .bool, .string:
      return "<<>>"
    }
  }

  private static func rename(
    _ type: SwiftSourceType, expression: String, classes: [String: SwiftSourceClass],
    structs: [String: SwiftSourceStruct], depth: Int = 0
  ) -> String {
    if !containsReference(type, classes: classes, structs: structs) { return expression }
    switch type {
    case .named(let name):
      if classes[name] != nil {
        return "TlaSwiftNewID(\(expression), \"\(name)\", TlaSwiftPairs)"
      }
      guard let declaration = structs[name] else { return expression }
      let fields = declaration.fields.map { field in
        "\(field.name) |-> \(rename(field.type, expression: "\(expression).\(field.name)", classes: classes, structs: structs, depth: depth))"
      }
      return "[\(fields.joined(separator: ", "))]"
    case .optional(let inner):
      if case .named(let name) = inner, classes[name] != nil {
        let renamed = "TlaSwiftNewID(\(expression), \"\(name)\", TlaSwiftPairs)"
        return "IF \(expression) = Null THEN Null ELSE IF \(renamed) = 0 THEN Null ELSE \(renamed)"
      }
      return
        "IF \(expression) = Null THEN Null ELSE \(rename(inner, expression: expression, classes: classes, structs: structs, depth: depth))"
    case .array(let inner):
      let index = "TlaSwiftIdx\(depth)"
      return
        "[\(index) \\in DOMAIN \(expression) |-> \(rename(inner, expression: "\(expression)[\(index)]", classes: classes, structs: structs, depth: depth + 1))]"
    case .dictionary(let key, let value):
      let index = "TlaSwiftKey\(depth)"
      let renamedKey = rename(
        key, expression: index, classes: classes, structs: structs, depth: depth + 1)
      let renamedValue = rename(
        value, expression: "\(expression)[\(index)]", classes: classes, structs: structs,
        depth: depth + 1)
      return "[\(renamedKey) \\in DOMAIN \(expression) |-> \(renamedValue)]"
    case .tuple(let elements):
      let values = elements.enumerated().map { index, element in
        rename(
          element, expression: "\(expression)[\(index + 1)]", classes: classes,
          structs: structs, depth: depth)
      }
      return "<<\(values.joined(separator: ", "))>>"
    case .labeledTuple(let fields):
      let values = fields.map { field in
        "\(field.name) |-> \(rename(field.type, expression: "\(expression).\(field.name)", classes: classes, structs: structs, depth: depth))"
      }
      return "[\(values.joined(separator: ", "))]"
    case .set, .function:
      return expression
    case .int, .uint, .bool, .string:
      return expression
    }
  }

  static func model(
    variableOrder: [String], variableTypes: [String: SwiftSourceType],
    heapVariables: [String: String], classes: [String: SwiftSourceClass],
    structs: [String: SwiftSourceStruct]
  ) -> ContractReferenceModel {
    let heapNames = Set(heapVariables.values)
    let classNames = classes.keys.sorted()
    var preamble: [String] = []
    let rawParameters = variableOrder.map { "TlaSwiftRaw_\($0)" }
    let buildSignature =
      (["TlaSwiftQueue", "TlaSwiftSeen", "TlaSwiftOrder", "TlaSwiftPairs", "TlaSwiftHeaps"]
      + rawParameters)
      .joined(separator: ", ")
    let buildRecursiveArgs =
      (["TlaSwiftRest", "TlaSwiftSeen", "TlaSwiftOrder", "TlaSwiftPairs", "TlaSwiftHeaps"]
        + rawParameters)
    let placeholders = Array(repeating: "_", count: 5 + rawParameters.count).joined(separator: ", ")
    preamble.append("RECURSIVE TlaSwiftFlatten(_), TlaSwiftBuild(\(placeholders))")
    preamble.append(
      """
      TlaSwiftFlatten(TlaSwiftSeq) ==
        IF TlaSwiftSeq = <<>> THEN <<>>
        ELSE Head(TlaSwiftSeq) \\o TlaSwiftFlatten(Tail(TlaSwiftSeq))
      """)
    preamble.append(
      """
      TlaSwiftNewID(TlaSwiftOldId, TlaSwiftTag, TlaSwiftPairs) ==
        IF \\E TlaSwiftP \\in TlaSwiftPairs : TlaSwiftP[1] = TlaSwiftTag /\\ TlaSwiftP[2] = TlaSwiftOldId
        THEN (CHOOSE TlaSwiftP \\in TlaSwiftPairs : TlaSwiftP[1] = TlaSwiftTag /\\ TlaSwiftP[2] = TlaSwiftOldId)[3]
        ELSE 0
      """)
    preamble.append(
      """
      TlaSwiftClassCount(TlaSwiftTag, TlaSwiftPairs) == Cardinality({TlaSwiftP \\in TlaSwiftPairs : TlaSwiftP[1] = TlaSwiftTag})
      """)
    preamble.append(
      """
      TlaSwiftRefFor(TlaSwiftNewId, TlaSwiftTag, TlaSwiftPairs) == CHOOSE TlaSwiftP \\in TlaSwiftPairs : TlaSwiftP[1] = TlaSwiftTag /\\ TlaSwiftP[3] = TlaSwiftNewId
      """)

    var refCases: [String] = []
    for className in classNames {
      guard let declaration = classes[className] else { continue }
      let idExpression = "TlaSwiftHeaps[\"\(className)\"][TlaSwiftRef[2]]"
      let parts = declaration.fields.compactMap { field -> String? in
        guard !field.isWeak, let type = fieldType(field, classes: classes),
          containsReference(type, classes: classes, structs: structs)
        else { return nil }
        return sequenceOfRefs(
          type, expression: "\(idExpression).\(field.name)", classes: classes,
          structs: structs)
      }.filter { $0 != "<<>>" }
      let body = parts.isEmpty ? "<<>>" : parts.joined(separator: " \\o ")
      refCases.append("TlaSwiftRef[1] = \"\(className)\" -> \(body)")
    }
    let refsBody = refCases.isEmpty ? "<<>>" : "CASE " + refCases.joined(separator: " [] ")
    preamble.append(
      """
      TlaSwiftRefs(TlaSwiftRef, TlaSwiftHeaps) ==
        \(refsBody)
      """)

    func heapValueExpression(_ className: String) -> String {
      guard let declaration = classes[className], let heapName = heapVariables[className] else {
        return "TlaSwiftRaw_\(className)"
      }
      let oldHeap = "TlaSwiftRaw_\(heapName)"
      let oldID = "(TlaSwiftRefFor(TlaSwiftIndex, \"\(className)\", TlaSwiftPairs))[2]"
      let fields = declaration.fields.map { field -> String in
        let type = fieldType(field, classes: classes) ?? .int
        let oldExpression = "\(oldHeap)[\(oldID)].\(field.name)"
        return
          "\(field.name) |-> \(rename(type, expression: oldExpression, classes: classes, structs: structs))"
      }
      return
        "[TlaSwiftIndex \\in 1..TlaSwiftClassCount(\"\(className)\", TlaSwiftPairs) |-> [\(fields.joined(separator: ", "))]]"
    }
    func canonicalValueExpression(_ name: String) -> String {
      if let className = classNames.first(where: { heapVariables[$0] == name }) {
        return heapValueExpression(className)
      }
      guard let type = variableTypes[name] else { return "TlaSwiftRaw_\(name)" }
      return rename(
        type, expression: "TlaSwiftRaw_\(name)", classes: classes, structs: structs)
    }
    let recordFields = variableOrder.map { "\($0) |-> \(canonicalValueExpression($0))" }
      .joined(separator: ", ")
    let newPair =
      "<<TlaSwiftRef[1], TlaSwiftRef[2], Cardinality({TlaSwiftP \\in TlaSwiftPairs : TlaSwiftP[1] = TlaSwiftRef[1]}) + 1>>"
    preamble.append(
      """
      TlaSwiftBuild(\(buildSignature)) ==
        IF TlaSwiftQueue = <<>>
        THEN [\(recordFields)]
        ELSE LET TlaSwiftRef == Head(TlaSwiftQueue)
                 TlaSwiftRest == Tail(TlaSwiftQueue)
             IN IF TlaSwiftRef \\in TlaSwiftSeen
                THEN TlaSwiftBuild(\(buildRecursiveArgs.joined(separator: ", ")))
                ELSE TlaSwiftBuild(TlaSwiftRest \\o TlaSwiftRefs(TlaSwiftRef, TlaSwiftHeaps), TlaSwiftSeen \\cup {TlaSwiftRef}, Append(TlaSwiftOrder, TlaSwiftRef), TlaSwiftPairs \\cup {\(newPair)}, TlaSwiftHeaps, \(rawParameters.joined(separator: ", ")))
      """)

    var wrapperDefinitions: [String] = []
    if !classNames.isEmpty {
      var heapValue = "TlaSwiftRaw_\(heapVariables[classNames.last!] ?? "")"
      for name in classNames.dropLast().reversed() {
        heapValue =
          "IF TlaSwiftTag = \"\(name)\" THEN TlaSwiftRaw_\(heapVariables[name] ?? "") ELSE \(heapValue)"
      }
      if classNames.count == 1 {
        heapValue = "TlaSwiftRaw_\(heapVariables[classNames[0]] ?? "")"
      }
      wrapperDefinitions.append(
        "TlaSwiftHeaps == [TlaSwiftTag \\in {\"\(classNames.joined(separator: "\", \""))\"} |-> \(heapValue)]"
      )
    } else {
      wrapperDefinitions.append("TlaSwiftHeaps == [TlaSwiftTag \\in {} |-> TlaSwiftTag]")
    }
    let rootParts = variableOrder.compactMap { name -> String? in
      guard !heapNames.contains(name), let type = variableTypes[name] else { return nil }
      let refs = sequenceOfRefs(
        type, expression: "TlaSwiftRaw_\(name)", classes: classes, structs: structs)
      return refs == "<<>>" ? nil : refs
    }
    let roots =
      rootParts.isEmpty ? "<<>>" : rootParts.map { "(\($0))" }.joined(separator: " \\o ")
    wrapperDefinitions.append("TlaSwiftRoots == \(roots)")
    let wrapperSignature = rawParameters.joined(separator: ", ")
    let buildCallArgs =
      (["TlaSwiftRoots", "{}", "<<>>", "{}", "TlaSwiftHeaps"] + rawParameters).joined(
        separator: ", ")
    preamble.append(
      """
      TlaSwiftCanonical(\(wrapperSignature)) ==
        LET \(wrapperDefinitions.joined(separator: "\n    "))
        IN TlaSwiftBuild(\(buildCallArgs))
      """)
    return ContractReferenceModel(variables: variableOrder, preamble: preamble)
  }
}
