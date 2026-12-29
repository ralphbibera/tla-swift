/// tla-ts src/sany/xml.ts, lines 369-928

private final class SpecificationExport {
  let modules: [ModuleNode]
  let root: ModuleNode
  let options: XmlExportOptions
  let isTlc174: Bool
  var keys = Set<Int>()
  let entries = OrderedMap<Int, XmlElement>()
  var isOtherBugSet = false
  var javaStack: [JavaFrame] = []

  init(_ modules: [ModuleNode], _ root: ModuleNode, _ options: XmlExportOptions) {
    self.modules = modules
    self.root = root
    self.options = options
    self.isTlc174 = options.version == .v174
  }

  func withFrames<Result>(_ frames: [JavaFrame], _ run: () throws -> Result) throws -> Result {
    if !isTlc174 { return try run() }
    javaStack.append(contentsOf: frames)
    let result = try run()
    javaStack.removeLast(frames.count)
    return result
  }

  func getJavaException(_ exception: String, _ frames: [JavaFrame]) -> TlaJavaException {
    let trace = Array((javaStack + frames).reversed())
    let stackTrace = ([exception] + trace.map { frame in "\tat tla2sany.\(frame.at)" })
      .joined(separator: "\n")
    let unwound =
      trace
      .filter { frame in frame.failedFor != nil }
      .map { frame in
        "failed for node.toString(): \(frame.failedFor!)\n with error \n\(stackTrace)\n"
      }
      .joined()
    return setExitCode(
      TlaJavaException(stackTrace, unwound),
      XmlExportExitCode.uncaughtException)
  }

  func getNullPointerException(_ call: JavaFrame) -> TlaJavaException {
    return getJavaException(
      "java.lang.NullPointerException: Cannot invoke \"tla2sany.semantic.\(call.nullType!).export(org.w3c.dom.Document, tla2sany.xml.SymbolContext)\" because \(call.nullValue!) is null",
      [call])
  }

  func getReference(_ node: ContextNode, _ call: JavaFrame? = nil) throws -> XmlElement {
    let id: Int
    let location: SanyLocation?
    switch node {
    case .symbol(.formalParam(let symbol)):
      id = symbol.fields.id
      location = symbol.location
    case .symbol(.opDecl(let symbol)):
      id = symbol.fields.id
      location = symbol.location
    case .symbol(.opDef(let symbol)):
      id = symbol.fields.id
      location = symbol.location
    case .symbol(.thmOrAssumpDef(let symbol)):
      id = symbol.fields.id
      location = symbol.location
    case .symbol(.module(let symbol)):
      id = symbol.id
      location = symbol.location
    case .theorem(let theorem):
      id = theorem.fields.id
      location = theorem.location
    case .assume(let assume):
      id = assume.fields.id
      location = assume.location
    }
    if !keys.contains(id) {
      keys.insert(id)
      var frames: [JavaFrame] = call.map { [$0] } ?? []
      frames += getDefinitionFrames(
        node, formatSanyLocation(location.map { SanyMessageLocation.location($0) }))
      entries.set(id, try withFrames(frames, { try exportDefinition(node) }))
    }
    return createElement(getReferenceTag(node), [createText("UID", id)])
  }

  func withLevel(_ element: XmlElement, _ location: SanyLocation?, _ fields: LevelFields)
    -> XmlElement
  {
    let level = fields.levelChecked == 0 ? [] : [createText("level", fields.level)]
    let head: [XmlElement]
    if let location = location {
      head = [getLocationElement(location)] + level
    } else {
      head = level
    }
    var result = element
    result.children = head + element.children
    return result
  }

  func getParamsElement(_ params: [SymbolNode], _ isLeibnizArg: [Bool]?, _ call: JavaFrame)
    throws -> XmlElement
  {
    return try createElement(
      "params",
      params.enumerated().map { index, param in
        createElement(
          "leibnizparam",
          [try getReference(.symbol(param), call)]
            + (getItem(isLeibnizArg, index) == true ? [createElement("leibniz")] : []))
      })
  }

  func getPreCommentsElement(_ comments: [String]) -> [XmlElement] {
    let isWhitespace = { (unit: UInt32) -> Bool in
      switch unit {
      case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029,
        0x202F, 0x205F, 0x3000, 0xFEFF:
        return true
      default:
        return false
      }
    }
    let trimEnd = { (comment: String) -> String in
      var scalars = Array(comment.unicodeScalars)
      while let last = scalars.last, isWhitespace(last.value) {
        scalars.removeLast()
      }
      return String(String.UnicodeScalarView(scalars))
    }
    let text =
      comments
      .map { comment in trimEnd(comment) }
      .filter { comment in comment.utf16.count > 0 }
      .joined(separator: "\n")
    let cdata = options.isUncommented ? unboxBackslashStarComment(unboxComment(text)) : text
    return comments.count > 0
      ? [XmlElement(tag: "pre-comments", cdata: cdata, children: [])] : []
  }

  func exportDefinition(_ node: ContextNode) throws -> XmlElement {
    switch node {
    case .symbol(.formalParam(let node)):
      return withLevel(
        createElement(
          "FormalParamNode",
          [
            createText("uniquename", node.name),
            createText("arity", node.arity),
          ]),
        node.location, node.fields)
    case .symbol(.opDecl(let node)):
      return withLevel(
        createElement(
          "OpDeclNode",
          [
            createText("uniquename", node.name),
            createText("arity", node.arity),
            createText("kind", node.declKind),
          ]),
        node.location, node.fields)
    case .symbol(.opDef(let node)):
      if node.defKind == .numberedProofStep {
        throw isTlc174
          ? getJavaException(getUnsupportedKind(37), [unsupportedKindFrame])
          : setExitCode(
            TlaUnsupportedError(getUnsupportedKind(37)),
            XmlExportExitCode.uncaughtException)
      }
      if node.defKind == .moduleInstance {
        var children = [createText("uniquename", node.name)]
        if node.isLocal && !isTlc174 { children.append(createElement("local")) }
        return withLevel(createElement("ModuleInstanceKind", children), node.location, node.fields)
      }
      let params = node.params ?? []
      if node.defKind == .builtIn {
        var children = [
          createText("uniquename", node.name),
          createText("arity", node.arity),
        ]
        if node.params != nil {
          children.append(
            try getParamsElement(
              params.map { param in SymbolNode.formalParam(param) }, node.isLeibnizArg,
              JavaCalls.builtInParam))
        }
        return withLevel(createElement("BuiltInKind", children), node.location, node.fields)
      }
      let body = node.body
      let module = node.module
      if body == nil && isTlc174 { throw getNullPointerException(JavaCalls.body) }
      guard let body, let module else {
        throw TlaInvariantError("The definition of \(node.name) has no body")
      }
      var children = [
        createText("uniquename", node.name),
        createText("arity", node.arity),
      ]
      if !isTlc174 {
        children.append(
          try createElement(
            "originalOperator",
            [
              try getReference(.symbol(.opDef(node.source ?? node)), nil)
            ]))
        children.append(
          try createElement(
            "originallyDefinedInModule",
            [
              try getReference(.symbol(.module(module)), nil)
            ]))
      }
      children.append(
        try createElement(
          "body",
          [
            try exportExpression(body.asSemanticNode, JavaCalls.body)
          ]))
      if node.params != nil || !isTlc174 {
        children.append(
          try getParamsElement(
            params.map { param in SymbolNode.formalParam(param) }, node.isLeibnizArg,
            JavaCalls.param))
      }
      if !isTlc174 {
        children.append(contentsOf: getPreCommentsElement(node.preComments))
      }
      if node.inRecursive { children.append(createElement("recursive")) }
      if node.recursiveSection >= 0 && !isTlc174 {
        children.append(createText("recursiveSection", node.recursiveSection))
      }
      if node.isLocal && !isTlc174 { children.append(createElement("local")) }
      return withLevel(createElement("UserDefinedOpKind", children), node.location, node.fields)
    case .symbol(.thmOrAssumpDef(let node)):
      return withLevel(
        try createElement(
          node.isTheorem ? "TheoremDefNode" : "AssumeDef",
          [
            createText("uniquename", node.name),
            try exportExpression(node.body.asSemanticNode, JavaCalls.theoremDefinitionBody),
          ]),
        node.location, node.fields)
    case .symbol(.module(let node)):
      var children = [getLocationElement(node.location)]
      children.append(contentsOf: try exportModuleChildren(node))
      return createElement("ModuleNode", children)
    case .theorem(let node):
      var children: [XmlElement] = []
      if let definition = node.definition {
        children.append(
          try createElement(
            "definition",
            [
              try getReference(.symbol(.thmOrAssumpDef(definition)), JavaCalls.theoremDefinition)
            ]))
      }
      children.append(
        try createElement(
          "body",
          [
            try exportExpression(node.body.asSemanticNode, JavaCalls.theorem)
          ]))
      if let proof = node.proof {
        children.append(try exportExpression(proof.asSemanticNode, JavaCalls.proof))
      }
      if node.isSuffices { children.append(createElement("suffices")) }
      return withLevel(createElement("TheoremNode", children), node.location, node.fields)
    case .assume(let node):
      var children = [getLocationElement(node.location)]
      if node.body.fields.levelChecked != 0 {
        children.append(createText("level", node.body.fields.level))
      }
      if let definition = node.definition {
        children.append(
          try createElement(
            "definition",
            [
              try getReference(.symbol(.thmOrAssumpDef(definition)), JavaCalls.assumeDefinition)
            ]))
      }
      children.append(
        try createElement(
          "body",
          [
            try exportExpression(node.body.asSemanticNode, JavaCalls.assume)
          ]))
      return createElement("AssumeNode", children)
    }
  }

  func exportModuleChildren(_ module: ModuleNode) throws -> [XmlElement] {
    let isExportedDecl = { (node: OpDeclNode) in
      !self.options.isRestricted || node.module === module
    }
    let isExportedDef = { (node: OpDefNode) in
      !self.options.isRestricted || node.module === module
    }
    var children: [XmlElement] = [createText("uniquename", module.name)]
    if !isTlc174 {
      let names = Array(OrderedSet(module.extendees.map { extendee in extendee.name }).items)
        .sorted()
      children.append(
        createElement("extends", names.map { name in createText("uniquename", name) }))
    }
    children.append(
      contentsOf: try getDeclarations(module, constantDeclKind)
        .filter(isExportedDecl)
        .map { declaration in
          try getReference(.symbol(.opDecl(declaration)), JavaCalls.constant)
        })
    children.append(
      contentsOf: try getDeclarations(module, variableDeclKind)
        .filter(isExportedDecl)
        .map { declaration in
          try getReference(.symbol(.opDecl(declaration)), JavaCalls.variable)
        })
    children.append(
      contentsOf: try getOpDefs(module)
        .filter(isExportedDef)
        .map { definition in
          try getReference(.symbol(.opDef(definition)), JavaCalls.definition)
        })
    for topLevel in module.topLevel {
      switch topLevel {
      case .instance, .useOrHide:
        children.append(try exportExpression(topLevel.asSemanticNode, JavaCalls.topLevel))
      case .assume(let assume):
        children.append(try getReference(.assume(assume), JavaCalls.topLevel))
      case .theorem(let theorem):
        children.append(try getReference(.theorem(theorem), JavaCalls.topLevel))
      }
    }
    for definition in module.definitions {
      if !isTlc174, case .module(let inner) = definition {
        children.append(try getReference(.symbol(.module(inner)), nil))
      }
    }
    return children
  }

  func exportSubst(_ subst: Subst, _ call: JavaFrame) throws -> XmlElement {
    return try withFrames([call]) {
      let operatorReference = try getReference(.symbol(.opDecl(subst.op)), JavaCalls.substOperator)
      let expression = try exportExpression(subst.expr.asSemanticNode, JavaCalls.substExpression)
      return createElement("Subst", [operatorReference, expression])
    }
  }

  func exportApplication(_ node: OpApplNode) throws -> XmlElement {
    if node.nullKind != nil && isTlc174 {
      throw getJavaException(
        getUnsupportedKind(0),
        [
          JavaCalls.`operator`
        ] + getDefinitionFrames(.symbol(node.operator), inBuiltins) + [unsupportedKindFrame])
    }
    let last = node.operands.last ?? nil
    if node.operator.name == "$Case",
      node.operands.count > 1,
      let lastOperand = last,
      case .opAppl(let lastApplication) = lastOperand,
      lastApplication.operator.name == "$Pair",
      (getItem(lastApplication.operands, 0) ?? nil) == nil
    {
      isOtherBugSet = true
    }
    let operatorReference = try getReference(.symbol(node.operator), JavaCalls.`operator`)
    let operands = try node.operands.enumerated().map { index, operand in
      if let operand = operand {
        if !(index == 0 && isOtherBugSet && isAbsent(operand.asLevelOrSymbolNode)) {
          return try exportExpression(operand.asSemanticNode, JavaCalls.operand)
        }
      }
      return isTlc174
        ? createText("StringNode", "$Other")
        : createElement("StringNode", [createText("StringValue", "$Other")])
    }
    let tupleOrs = node.tupleOrs
    let boundSymbols: [XmlElement]
    if node.unbounded == nil && node.bounded == nil {
      boundSymbols = []
    } else {
      var children: [XmlElement] = []
      if let unbounded = node.unbounded {
        for (index, symbol) in unbounded.enumerated() {
          var unboundChildren: [XmlElement] = [
            try getReference(.symbol(.formalParam(symbol)), JavaCalls.unbound)
          ]
          if getItem(tupleOrs, index) == true { unboundChildren.append(createElement("tuple")) }
          children.append(createElement("unbound", unboundChildren))
        }
      }
      if let bounded = node.bounded {
        for (index, symbols) in bounded.enumerated() {
          var boundChildren = try symbols.map { symbol in
            try getReference(.symbol(.formalParam(symbol)), JavaCalls.bound)
          }
          if getItem(tupleOrs, index) == true { boundChildren.append(createElement("tuple")) }
          boundChildren.append(
            try exportExpression(node.ranges[index].asSemanticNode, JavaCalls.range))
          children.append(createElement("bound", boundChildren))
        }
      }
      boundSymbols = [createElement("boundSymbols", children)]
    }
    return createElement(
      "OpApplNode",
      [
        createElement("operator", [operatorReference]),
        createElement("operands", operands),
      ] + boundSymbols)
  }

  func exportFact(_ fact: FactNode, _ call: JavaFrame) throws -> XmlElement {
    if case .module(let module) = fact {
      return try getReference(.symbol(.module(module)), call)
    }
    if case .opDef(let opDef) = fact {
      return try getReference(.symbol(.opDef(opDef)), call)
    }
    return try exportExpression(fact.asSemanticNode, call)
  }

  func exportExpression(_ node: SemanticNode, _ call: JavaFrame) throws -> XmlElement {
    if !isTlc174 { return try exportLevelNode(node) }
    if case .opAppl(let application) = node,
      application.nullKind == .absent,
      call.nullType != nil
    {
      throw getNullPointerException(call)
    }
    return try withFrames(
      [
        call,
        JavaFrame(
          at: semanticExport,
          failedFor: formatSanyLocation(
            node.location.map { SanyMessageLocation.location($0) })),
        JavaFrame(at: levelExport),
      ],
      { try exportLevelNode(node) })
  }

  func exportLevelNode(_ node: SemanticNode) throws -> XmlElement {
    switch node {
    case .opAppl(let node):
      return withLevel(
        try exportApplication(node), node.location, node.fields)
    case .numeral(let node):
      return withLevel(
        createElement("NumeralNode", [createText("IntValue", node.value)]),
        node.location, node.fields)
    case .string(let node):
      return withLevel(
        createElement("StringNode", [createText("StringValue", node.value)]),
        node.location, node.fields)
    case .decimal(let node):
      var children = [
        createText("mantissa", node.mantissa),
        createText("exponent", node.exponent),
      ]
      if !isTlc174 {
        children.append(createText("integralPart", node.integralPart))
        children.append(createText("fractionalPart", node.fractionalPart))
      }
      return withLevel(createElement("DecimalNode", children), node.location, node.fields)
    case .letIn(let node):
      let body = try exportExpression(node.body.asSemanticNode, JavaCalls.letBody)
      return withLevel(
        try createElement(
          "LetInNode",
          [
            createElement("body", [body]),
            createElement(
              "opDefs",
              try node.opDefs.map { definition in
                try getReference(.symbol(definition.asSymbolNode), JavaCalls.letDefinition)
              }),
          ]),
        node.location, node.fields)
    case .label(let node):
      return withLevel(
        try createElement(
          "LabelNode",
          [
            createText("uniquename", node.name),
            createText("arity", node.params.count),
            try createElement(
              "body",
              [
                try exportExpression(node.body.asSemanticNode, JavaCalls.labelBody)
              ]),
            try createElement(
              "params",
              node.params.map { param in
                try getReference(.symbol(.formalParam(param)), JavaCalls.labelParam)
              }),
          ]),
        node.location, node.fields)
    case .opArg(let node):
      return withLevel(
        try createElement(
          "OpArgNode",
          [
            try createElement(
              "argument",
              [
                try getReference(.symbol(node.op), JavaCalls.argument)
              ])
          ]),
        node.location, node.fields)
    case .at(let node):
      guard let object = getItem(node.except.operands, 0) ?? nil,
        let components = getItem(node.component.operands, 0) ?? nil
      else {
        throw TlaInvariantError("An @ refers to an incomplete EXCEPT")
      }
      return withLevel(
        try createElement(
          "AtNode",
          [
            try exportExpression(object.asSemanticNode, JavaCalls.exceptObject),
            try exportExpression(components.asSemanticNode, JavaCalls.exceptComponents),
          ]),
        node.location, node.fields)
    case .substIn(let node), .apSubstIn(let node):
      let calls = substInCalls[node.kind]!
      let substs = try node.substs.map { subst in
        try exportSubst(subst, calls.subst)
      }
      let body = try exportExpression(node.body.asSemanticNode, calls.body)
      var children: [XmlElement] = []
      children.append(createElement("substs", substs))
      children.append(createElement("body", [body]))
      children.append(
        try createElement(
          "instFrom",
          [
            try getReference(.symbol(.module(node.instantiatingModule)), calls.from)
          ]))
      children.append(
        try createElement(
          "instTo",
          [
            try getReference(.symbol(.module(node.instantiatedModule)), calls.to)
          ]))
      return withLevel(
        createElement(node.kind == .substIn ? "SubstInNode" : "APSubstInNode", children),
        node.location, node.fields)
    case .instance(let node):
      let substs = try node.substs.map { subst in
        try exportSubst(subst, JavaCalls.instanceSubst)
      }
      let params = try node.params.map { param in
        try getReference(.symbol(.formalParam(param)), JavaCalls.instanceParam)
      }
      var children = [
        getLocationElement(node.location),
        createText("level", 0),
      ]
      if let name = node.name { children.append(createText("uniquename", name)) }
      children.append(createText("module", node.module.name))
      children.append(createElement("substs", substs))
      children.append(createElement("params", params))
      if node.isLocal && !isTlc174 { children.append(createElement("local")) }
      return createElement("InstanceNode", children)
    case .useOrHide(let node):
      let facts = try node.facts.map { fact in
        try exportFact(fact, JavaCalls.useFact)
      }
      let defs: [XmlElement] = try node.defs.map { definition in
        switch definition {
        case .opDef(let opDef):
          return try getReference(.symbol(.opDef(opDef)), JavaCalls.useDefinition)
        case .thmOrAssumpDef(let def):
          return try getReference(.symbol(.thmOrAssumpDef(def)), JavaCalls.useDefinition)
        case .module(let module):
          return try getReference(.symbol(.module(module)), JavaCalls.useDefinition)
        }
      }
      var children = [
        createElement("facts", facts),
        createElement("defs", defs),
      ]
      if node.isOnly { children.append(createElement("only")) }
      if node.isHide { children.append(createElement("hide")) }
      return withLevel(createElement("UseOrHideNode", children), node.location, node.fields)
    case .newSymb(let node):
      var children = [
        try getReference(.symbol(.opDecl(node.declaration)), JavaCalls.newDeclaration)
      ]
      if let set = node.set, !(isTlc174 && isAbsent(set.asLevelOrSymbolNode)) {
        children.append(try exportExpression(set.asSemanticNode, JavaCalls.newSet))
      }
      return withLevel(createElement("NewSymbNode", children), node.location, node.fields)
    case .assumeProve(let node):
      var children = [
        try createElement(
          "assumes",
          try node.assumptions.map { assumption in
            try exportExpression(assumption.asSemanticNode, JavaCalls.assumption)
          }),
        try createElement(
          "prove",
          [
            try exportExpression(node.goal.asSemanticNode, JavaCalls.goal)
          ]),
      ]
      if node.isSuffices { children.append(createElement("suffices")) }
      if node.isBoxed { children.append(createElement("boxed")) }
      return withLevel(createElement("AssumeProveNode", children), node.location, node.fields)
    case .leafProof(let node):
      let isObvious = node.facts.isEmpty && node.defs.isEmpty
      let element: XmlElement
      if node.isOmitted {
        element = createElement("omitted")
      } else if isObvious {
        element = createElement("obvious")
      } else {
        let facts = try node.facts.map { fact in
          try exportFact(fact, JavaCalls.byFact)
        }
        let defs: [XmlElement] = try node.defs.map { definition in
          switch definition {
          case .opDef(let opDef):
            return try getReference(.symbol(.opDef(opDef)), JavaCalls.byDefinition)
          case .thmOrAssumpDef(let def):
            return try getReference(.symbol(.thmOrAssumpDef(def)), JavaCalls.byDefinition)
          case .module(let module):
            return try getReference(.symbol(.module(module)), JavaCalls.byDefinition)
          }
        }
        var children = [
          createElement("facts", facts),
          createElement("defs", defs),
        ]
        if node.isOnly { children.append(createElement("only")) }
        element = createElement("by", children)
      }
      return withLevel(element, node.location, node.fields)
    case .nonLeafProof(let node):
      var children: [XmlElement] = []
      if !isTlc174 { children.append(createText("proofLevel", node.proofLevel)) }
      for step in node.steps {
        if case .theorem(let theorem) = step {
          children.append(try getReference(.theorem(theorem), JavaCalls.step))
        } else {
          children.append(try exportExpression(step.asSemanticNode, JavaCalls.step))
        }
      }
      return withLevel(createElement("steps", children), node.location, node.fields)
    case .defStep(let node):
      return withLevel(
        try createElement(
          "DefStepNode",
          try node.defs.map { definition in
            try getReference(.symbol(.opDef(definition)), JavaCalls.defStep)
          }),
        node.location, node.fields)
    case .formalParam, .opDecl, .opDef, .thmOrAssumpDef, .module, .assume, .theorem:
      throw TlaInvariantError("Unexpected node in level export")
    }
  }
}

func exportSpecification(
  _ modules: [ModuleNode], _ root: ModuleNode, _ options: XmlExportOptions
) throws -> XmlElement {
  let export = SpecificationExport(modules, root, options)
  let moduleReferences = try (options.isRestricted ? [root] : modules).map { module in
    try export.getReference(.symbol(.module(module)), JavaCalls.main)
  }
  let capacity = getHashMapCapacity(export.entries.size)
  let entries = try ArraySort.sort(export.entries.entries) { left, right in
    getHashMapBucket(Int32(left.key), capacity) - getHashMapBucket(Int32(right.key), capacity)
  }
  let context = createElement(
    "context",
    entries.map { pair in
      createElement("entry", [createText("UID", pair.key), pair.value])
    })
  return createElement(
    "modules",
    [
      createText("RootModule", root.name),
      context,
    ] + moduleReferences)
}

func exportSanyXml(
  _ specification: SanySpecification, _ options: XmlExportOptions = XmlExportOptions()
) throws -> String {
  let document = try exportSpecification(specification.modules, specification.root, options)
  let unrepresentable = findUnrepresentable(document)
  if let unrepresentable {
    let codePoint = unrepresentable.character.unicodeScalars.first?.value ?? 0
    let hex = String(codePoint, radix: 16, uppercase: true)
    let codePointText = String(repeating: "0", count: max(0, 4 - hex.count)) + hex
    throw setExitCode(
      TlaUnsupportedError(
        "The spec contains the character U+\(codePointText) in the \(unrepresentable.tag) element. XML 1.0 cannot represent that character in character data, not even as a numeric character reference, so the spec cannot be exported until the character is removed from it."
      ),
      XmlExportExitCode.unrepresentableCharacter)
  }
  var lines = ["<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?>"]
  printElement(document, 0, options.isTerse ? 0 : 2, &lines)
  return options.isTerse ? lines.joined() : lines.joined(separator: "\n") + "\n"
}
