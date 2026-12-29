/// tla-ts src/obligations/printer.ts

final class Ident {
  let rep: String
  let salt: Int
  let name: String
  let prev: Ident?

  init(rep: String, salt: Int, name: String, prev: Ident?) {
    self.rep = rep
    self.salt = salt
    self.name = name
    self.prev = prev
  }
}

final class NameEntry {
  var top: Ident?
  var count: Int
  init(top: Ident? = nil, count: Int = 0) {
    self.top = top
    self.count = count
  }
}

final class ObligationContext {
  var stack: [Ident] = []
  let entries = OrderedMap<[UInt16], NameEntry>()
  var emptyCount = 0
  var hasUnderscoreDigit = false
}

nonisolated(unsafe) private let emptyIdent = Ident(rep: "", salt: -1, name: "", prev: nil)

private func isUnderscoreDigits(_ text: String) -> Bool {
  let units = Array(text.utf16)
  if units.count < 2 || units[0] != 95 { return false }
  for unit in units.dropFirst() {
    if unit < 48 || unit > 57 { return false }
  }
  return true
}

private func materializeEmptyIdents(_ context: ObligationContext) {
  context.hasUnderscoreDigit = true
  if context.emptyCount == 0 { return }
  let emptyEntry: NameEntry
  if let existing = context.entries.get([]) {
    emptyEntry = existing
  } else {
    emptyEntry = NameEntry()
    context.entries.set([], emptyEntry)
  }
  var previous = emptyEntry.top
  for index in context.stack.indices {
    if context.stack[index] !== emptyIdent { continue }
    var salt = previous.map { $0.salt + 1 } ?? 0
    var key = salt == 0 ? "" : "_\(salt)"
    var keyEntry = key.isEmpty ? emptyEntry : context.entries.get(Array(key.utf16))
    while let existing = keyEntry, existing.count > 0 {
      salt += 1
      key = "_\(salt)"
      keyEntry = context.entries.get(Array(key.utf16))
    }
    let ident = Ident(rep: "", salt: salt, name: key, prev: previous)
    context.stack[index] = ident
    previous = ident
    if let keyEntry {
      keyEntry.count += 1
    } else {
      context.entries.set(Array(key.utf16), NameEntry(top: nil, count: 1))
    }
  }
  emptyEntry.top = previous
  context.emptyCount = 0
}

func obligationPrinterCreateContext() -> ObligationContext { ObligationContext() }

func getBoundName(_ context: ObligationContext, _ index: Int) -> String? {
  let position = context.stack.count &- index
  guard position >= 0, position < context.stack.count else { return nil }
  let ident = context.stack[position]
  if ident === emptyIdent {
    var salt = 0
    for current in context.stack.prefix(position) where current === emptyIdent { salt += 1 }
    return salt == 0 ? "" : "_\(salt)"
  }
  return ident.name
}

func pushName(_ context: ObligationContext, _ rep: String) -> String {
  if rep.isEmpty && !context.hasUnderscoreDigit {
    context.stack.append(emptyIdent)
    context.emptyCount += 1
    return ""
  }
  if !context.hasUnderscoreDigit && rep.utf16.count >= 2 && rep.utf16.first == 95
    && isUnderscoreDigits(rep)
  {
    materializeEmptyIdents(context)
  }
  if let entry = context.entries.get(Array(rep.utf16)) {
    let previous = entry.top
    if previous == nil && entry.count == 0 {
      let ident = Ident(rep: rep, salt: 0, name: rep, prev: nil)
      context.stack.append(ident)
      entry.top = ident
      entry.count = 1
      return rep
    }
    var salt = previous.map { $0.salt + 1 } ?? 0
    var key = salt == 0 ? rep : "\(rep)_\(salt)"
    var keyEntry =
      key.utf16.elementsEqual(rep.utf16) ? entry : context.entries.get(Array(key.utf16))
    while let existing = keyEntry, existing.count > 0 {
      salt += 1
      key = "\(rep)_\(salt)"
      keyEntry = context.entries.get(Array(key.utf16))
    }
    let ident = Ident(rep: rep, salt: salt, name: key, prev: previous)
    context.stack.append(ident)
    entry.top = ident
    if let keyEntry {
      keyEntry.count += 1
    } else {
      context.entries.set(Array(key.utf16), NameEntry(top: nil, count: 1))
    }
    return key
  }
  let ident = Ident(rep: rep, salt: 0, name: rep, prev: nil)
  context.stack.append(ident)
  context.entries.set(Array(rep.utf16), NameEntry(top: ident, count: 1))
  return rep
}

func popNames(_ context: ObligationContext, _ count: Int) {
  for _ in 0..<max(0, count) {
    guard let ident = context.stack.popLast() else { return }
    if ident === emptyIdent {
      context.emptyCount -= 1
      continue
    }
    if let repEntry = context.entries.get(Array(ident.rep.utf16)) {
      repEntry.top = ident.prev
      if ident.name.utf16.elementsEqual(ident.rep.utf16) {
        repEntry.count -= 1
        continue
      }
    }
    context.entries.get(Array(ident.name.utf16))?.count -= 1
  }
}

private func withNames<Result>(
  _ context: ObligationContext, _ names: [String], _ body: ([String]) throws -> Result
) rethrows -> Result {
  let idents = names.map { pushName(context, $0) }
  let result = try body(idents)
  popNames(context, names.count)
  return result
}

private enum Assoc { case left, non, right }

private indirect enum Minimal {
  case atm(Doc)
  case big(Doc)
  case op(name: String, doc: Doc, low: Int, high: Int, skeleton: Skeleton)
}

private indirect enum Skeleton {
  case infix(Assoc, Minimal, Minimal)
  case prefix(Minimal)
  case postfix(Minimal)
}

private func isBelow(_ high: Int, _ expression: Minimal) -> Bool {
  switch expression {
  case .atm: return true
  case .op(_, _, let low, _, _): return high < low
  case .big: return false
  }
}

nonisolated(unsafe) private let docLParen = format("(")
nonisolated(unsafe) private let docRParen = format(")")
nonisolated(unsafe) private let docOpenH = format("@[<h>")
nonisolated(unsafe) private let docOpenB0 = format("@[<b0>")
nonisolated(unsafe) private let docClose = format("@]")

private func withParens(_ doc: Doc) -> Doc {
  [.doc(docLParen), .doc(doc), .doc(docRParen)]
}

private func printOperand(_ operand: Minimal, _ isBare: Bool) -> Doc {
  isBare ? printMinimal(operand) : withParens(printMinimal(operand))
}

private func printMinimal(_ expression: Minimal) -> Doc {
  guard case .op(let name, let doc, _, let high, let skeleton) = expression else {
    switch expression {
    case .atm(let doc), .big(let doc): return doc
    default: return []
    }
  }
  switch skeleton {
  case .prefix(let operand), .postfix(let operand):
    let sameKind: Bool
    if case .op(_, _, _, _, let innerSkeleton) = operand {
      switch (skeleton, innerSkeleton) {
      case (.prefix, .prefix), (.postfix, .postfix): sameKind = true
      default: sameKind = false
      }
    } else {
      sameKind = false
    }
    let operandDoc = printOperand(operand, isBelow(high, operand) || sameKind)
    if case .prefix = skeleton {
      return [.doc(docOpenH), .doc(doc), .doc(operandDoc), .doc(docClose)]
    }
    return [.doc(docOpenH), .doc(operandDoc), .doc(doc), .doc(docClose)]
  case .infix(let assoc, let left, let right):
    let leftSame = { () -> Bool in
      if case .op(let leftName, _, _, _, _) = left, leftName == name, assoc == .left { return true }
      return false
    }()
    let rightSame = { () -> Bool in
      if assoc == .right, case .op(_, _, _, _, .infix(let innerAssoc, _, _)) = right,
        innerAssoc == .right
      {
        return true
      }
      return false
    }()
    return [
      .doc(docOpenB0), .doc(printOperand(left, isBelow(high, left) || leftSame)), .doc(doc),
      .doc(printOperand(right, isBelow(high, right) || rightSame)), .doc(docClose),
    ]
  }
}

private func createAtom(_ doc: Doc) -> Minimal { .atm(doc) }
private func createBig(_ doc: Doc) -> Minimal { .big(doc) }

private func isWith(_ expression: Expr) -> Bool {
  switch expression.core {
  case .lambda(_, let body): return isWith(body)
  case .sequent(let sequent): return isWith(sequent.active)
  case .with: return true
  default: return false
  }
}

struct PrinterOptions {
  var isShowingHidden: Bool = false
  var isShowingAllDefinitions: Bool = false
  var isTemporal: Bool = false
}

private func isElided(_ hyp: Hyp, _ options: PrinterOptions) -> Bool {
  if options.isShowingHidden { return false }
  switch hyp.core {
  case .defn(let hyp):
    if options.isShowingAllDefinitions { return false }
    let isUser: Bool
    if case .user = hyp.whereDefined { isUser = true } else { isUser = false }
    if hyp.visibility == .hidden || !isUser { return true }
    if case .operator(_, let body, _) = hyp.definition.core { return isWith(body) }
    return false
  case .fact(let hyp):
    return hyp.visibility == .hidden || isWith(hyp.expression)
  default: return false
  }
}

private func printShape(_ shape: Shape) -> Doc {
  if shape == 0 { return [] }
  return format(
    "@[<hov1>(%a)@]",
    formatDelimited(Array(repeating: "_", count: max(0, shape)), { text($0) }))
}

private func printParam(_ param: ProofParam) -> Doc {
  format("%s%a", param.name, printShape(param.shape))
}

private let levelNames: [ProofLevel: String] = [
  .constant: "CONSTANT", .state: "STATE", .action: "ACTION", .temporal: "TEMPORAL",
  .unknown: "UNKNOWN",
]

private final class Printer {
  let context: ObligationContext
  let hyps: [Hyp]
  let options: PrinterOptions

  init(_ hyps: [Hyp], _ options: PrinterOptions = PrinterOptions()) {
    self.context = obligationPrinterCreateContext()
    self.hyps = hyps
    self.options = options
  }

  fileprivate func printExpr(_ expression: Expr) throws -> Doc {
    try printMinimal(formatExpr(expression))
  }

  func printLambda(_ params: [ProofParam], _ body: Expr) throws -> Doc {
    try withNames(context, params.map(\.name)) { _ in
      try format(
        "@[<b2>LAMBDA @[<hv0>%a@] :@ %a@]",
        formatDelimited(params, printParam), printExpr(body))
    }
  }

  func formatBounds<Result>(
    _ bounds: [ProofBound], _ body: (Doc) throws -> Result
  ) throws -> Result {
    let domains = try bounds.map { bound -> Doc? in
      if case .domain(let expression) = bound.domain { return try printExpr(expression) }
      return nil
    }
    return try withNames(context, bounds.map(\.name)) { names in
      var chunks: [(names: [String], index: Int)] = []
      for index in bounds.indices {
        let bound = bounds[index]
        if index > 0, case .ditto = bound.domain {
          chunks[chunks.count - 1].names.append(names[index])
        } else {
          chunks.append((names: [names[index]], index: index))
        }
      }
      let boundsDoc = formatDelimited(
        chunks,
        { chunk in
          let namesDoc = formatDelimited(chunk.names, text)
          switch bounds[chunk.index].domain {
          case .noDomain: return namesDoc
          case .ditto: return format("@[<hov0>%a@ \\in ??????@]", namesDoc)
          case .domain: return format("@[<hov0>%a@ \\in %a@]", namesDoc, domains[chunk.index] ?? [])
          }
        })
      return try body(boundsDoc)
    }
  }

  func printSelector(_ selector: ProofSelector) throws -> Doc {
    switch selector {
    case .down: return format(":")
    case .left: return format("<<")
    case .right: return format(">>")
    case .at: return text("@")
    case .number(let value): return text(String(value))
    case .instance(let args):
      return format("@[<b1>(%a)@]", try formatDelimited(args, printExpr))
    case .label(let label, let args):
      if args.isEmpty { return text(label) }
      return format(
        "@[<b2>%s@,@[<b1>(%a)@]@]", label, try formatDelimited(args, printExpr))
    }
  }

  func printSelectors(_ selectors: [ProofSelector]) throws -> Doc {
    if selectors.isEmpty { return [] }
    return [.doc(format("!")), .doc(try formatDelimited(selectors, printSelector, format("!")))]
  }

  func getIndexName(_ index: Int) -> String {
    if index < 0 { return "#$$\(index.magnitude)" }
    if index == 0 { return "#$0" }
    if index <= context.stack.count, let name = getBoundName(context, index) { return name }
    let hypIndex = hyps.count - (index - context.stack.count)
    if hypIndex >= 0 && hypIndex < hyps.count {
      return getHypName(hyps[hypIndex]) ?? "??? FACT ???"
    }
    return "#$\(index)"
  }

  fileprivate func formatApply(_ operatorExpression: Expr, _ args: [Expr]) throws -> Minimal {
    if case .lambda(let params, let body) = operatorExpression.core {
      return try .op(
        name: " ", doc: format("@ "), low: 20, high: 20,
        skeleton: .infix(
          .left, createBig(printLambda(params, body)),
          createAtom(format("(%a)", formatDelimited(args, printExpr)))))
    }
    if case .bang = operatorExpression.core {
      return args.isEmpty
        ? try formatExpr(operatorExpression)
        : try createAtom(
          format(
            "@[<b2>%a@[<b1>(%a)@]@]", printExpr(operatorExpression),
            formatDelimited(args, printExpr)))
    }
    if case .internal(let builtin) = operatorExpression.core, args.count == 1 {
      if builtin == .boxFalse || builtin == .unprimable { return try formatExpr(args[0]) }
      if builtin == .irregular {
        return try createAtom(
          format("@[<h>@<1>%s%a@<1>%s@]", "<[", printExpr(args[0]), "]>"))
      }
    }
    let form: ObligationOperator
    switch operatorExpression.core {
    case .ix(let index):
      form = lookupOperator(getIndexName(index))
    case .opaque(let name):
      let found = lookupOperator(name)
      form = ObligationOperator(
        name: "?\(found.name)", low: found.low, high: found.high, fixity: found.fixity)
    case .internal(let builtin):
      form = getStandardForm(builtin)
    default:
      throw TlaProofError("Cannot print this operator")
    }
    func getOperation(_ doc: Doc, _ skeleton: Skeleton) -> Minimal {
      .op(name: form.name, doc: doc, low: form.low, high: form.high, skeleton: skeleton)
    }
    if args.isEmpty { return createAtom(text(form.name)) }
    if form.fixity == .nonfix {
      return try createAtom(
        format("@[<b2>%s@[<b1>(%a)@]@]", form.name, formatDelimited(args, printExpr)))
    }
    if form.fixity == .prefix && args.count == 1 {
      let last = form.name.utf16.last ?? 0
      let lastIsLetter = (65...90).contains(last) || (97...122).contains(last)
      return try getOperation(
        lastIsLetter ? format("%s@ ", form.name) : text(form.name),
        .prefix(formatExpr(args[0])))
    }
    if form.fixity == .postfix && args.count == 1 {
      return try getOperation(text(form.name), .postfix(formatExpr(args[0])))
    }
    if (form.fixity == .infixLeft || form.fixity == .infixNon || form.fixity == .infixRight)
      && args.count == 2
    {
      let assoc: Assoc =
        form.fixity == .infixLeft ? .left : form.fixity == .infixRight ? .right : .non
      let doc = form.name == ".." ? text(form.name) : format("@ %s ", form.name)
      return try getOperation(
        doc, .infix(assoc, formatExpr(args[0]), formatExpr(args[1])))
    }
    throw TlaProofError("Arity mismatch for operator \(form.name)")
  }

  fileprivate func formatExpr(_ expression: Expr) throws -> Minimal {
    switch expression.core {
    case .ix, .opaque, .internal:
      return try formatApply(expression, [])
    case .lambda(let params, let body):
      return try createBig(printLambda(params, body))
    case .bang(let innerExpr, let selectors):
      return try createAtom([.doc(printExpr(innerExpr)), .doc(printSelectors(selectors))])
    case .apply(let op, let args):
      return try formatApply(op, args)
    case .sequent(let sequent):
      return try createBig(printSequent(sequent))
    case .with(let innerExpr, _):
      return try formatExpr(innerExpr)
    case .ifThenElse(let condition, let consequent, let alternative):
      return try createBig(
        format(
          "@[<hv2>@[<b2>IF@ %a@]@ @[<b2>THEN %a@]@ @[<b2>ELSE %a@]@]",
          printExpr(condition), printExpr(consequent), printExpr(alternative)))
    case .list(let bullet, let items):
      if bullet == .refs && items.isEmpty { return createAtom(format("TRUE")) }
      if bullet == .refs && items.count == 1 { return try formatExpr(items[0]) }
      let marker = bullet == .or ? "\\/" : "/\\"
      return try createBig(
        format(
          "@[<v0>%a@]",
          formatDelimited(
            items, { item in try format("@[<h>%s %a@]", marker, printExpr(item)) },
            format("@,"))))
    case .letIn(let definitions, let body):
      let definitionsDoc = try formatDelimited(
        definitions, printDefinition, format("@,"))
      let bodyDoc = try printExpr(body)
      popNames(context, definitions.count)
      return try createBig(
        [
          .doc(format("@[<hv0>LET @[<v0>")), .doc(definitionsDoc),
          .doc(format("@]@\nIN  %a@]", bodyDoc)),
        ])
    case .quant(let quantifier, let bounds, let body):
      return try formatBounds(bounds) { boundsDoc in
        try createBig(
          format(
            "@[<b3>%s @[<b0>%a@] :@ %a@]",
            quantifier == .forall ? "\\A" : "\\E", boundsDoc, printExpr(body)))
      }
    case .tquant(let quantifier, let names, let body):
      return try withNames(context, names) { names in
        try createBig(
          format(
            "@[<b4>%s @[<b0>%a@] : %a@]",
            quantifier == .forall ? "\\AA" : "\\EE", formatDelimited(names, text),
            printExpr(body)))
      }
    case .choose(let name, let domain, let body):
      let domainDoc = try domain.map(printExpr)
      return try withNames(context, [name]) { names in
        if let domainDoc {
          return try createBig(
            format(
              "@[<b2>CHOOSE @[<b2>%s \\in@ %a@] :@ %a@]", names[0], domainDoc,
              printExpr(body)))
        }
        return try createBig(format("@[<b2>CHOOSE %s :@ %a@]", names[0], printExpr(body)))
      }
    case .setSt(let name, let domain, let body):
      let domainDoc = try printExpr(domain)
      return try withNames(context, [name]) { names in
        try createAtom(
          format(
            "@[<b3>{@[<b2>%s \\in@ %a@] :@ %a}@]", names[0], domainDoc, printExpr(body)))
      }
    case .setOf(let element, let bounds):
      return try formatBounds(bounds) { boundsDoc in
        try createAtom(format("@[<b3>{%a :@ %a}@]", printExpr(element), boundsDoc))
      }
    case .setEnum(let elements):
      return try createAtom(
        format("@[<h>{@[<b0>%a@]}@]", formatDelimited(elements, printExpr)))
    case .arrow(let domain, let range):
      return try createAtom(
        format("@[<b3>[%a ->@ %a]@]", printExpr(domain), printExpr(range)))
    case .fcn(let bounds, let body):
      return try formatBounds(bounds) { boundsDoc in
        try createAtom(format("@[<b3>[%a |->@ %a]@]", boundsDoc, printExpr(body)))
      }
    case .fcnApp(let function, let args):
      let target = try formatExpr(function)
      let isAtomic: Bool
      if case .atm = target { isAtomic = true } else { isAtomic = false }
      return try createAtom(
        format(
          "@[<h>%s%a%s@[<b1>[%a]@]@]",
          isAtomic ? "" : "(", printMinimal(target), isAtomic ? "" : ")",
          formatDelimited(args, printExpr)))
    case .product(let factors):
      if factors.count == 1 { return try formatExpr(factors[0]) }
      if factors.isEmpty { throw TlaProofError("Expr.Fmt.fmt_expr: PRODUCT []") }
      let rest = expression.with(.product(Array(factors.dropFirst())))
      return try .op(
        name: "\\X", doc: format("@ \\X "), low: 10, high: 13,
        skeleton: .infix(.right, formatExpr(factors[0]), formatExpr(rest)))
    case .tuple(let elements):
      return try createAtom(format("@[<b2><<%a>>@]", formatDelimited(elements, printExpr)))
    case .rect(let fields):
      return try printFields(fields, ":")
    case .record(let fields):
      return try printFields(fields, "|->")
    case .except(let function, let specs):
      return try createAtom(
        format(
          "@[<b3>[%a EXCEPT@ @[<v0>%a@]]@]", printExpr(function),
          formatDelimited(
            specs,
            { spec in
              let trail = try spec.trail.map { point -> Doc in
                switch point {
                case .dot(let field): return format(".%s", field)
                case .apply(let expression): return try format("[%a]", printExpr(expression))
                }
              }
              return try format(
                "!@[<h>%a = %a@]", trail.map { DocEntry.doc($0) }, printExpr(spec.value))
            })))
    case .dot(let innerExpr, let field):
      return try .op(
        name: ".", doc: format("."), low: 16, high: 16,
        skeleton: .infix(.left, formatExpr(innerExpr), createAtom(text(field))))
    case .sub(let modal, let action, let subscriptExpr):
      return try printSub(
        expression: expression, modal: modal, action: action, subscript: subscriptExpr,
        isTsub: false)
    case .tsub(let modal, let action, let subscriptExpr):
      return try printSub(
        expression: expression, modal: modal, action: action, subscript: subscriptExpr, isTsub: true
      )
    case .fair(let fairness, let subscriptExpr, let action):
      return try createBig(
        format(
          "@[<h>%s_%a (%a)@]", fairness == .weak ? "WF" : "SF",
          withParens(printExpr(subscriptExpr)), printExpr(action)))
    case .caseOf(let arms, let other):
      return try createBig(
        format(
          "@[<v2>CASE %a%a@]",
          formatDelimited(
            arms,
            { arm in
              try format("@[<b2>%a ->@ %a@]", printExpr(arm.condition), printExpr(arm.body))
            }, format("@,[] ")),
          other.map { try format("@,[] @[<b2>OTHER ->@ %a@]", printExpr($0)) } ?? []))
    case .string(let value):
      return createAtom(format("\"%s\"", value))
    case .num(let integer, let fraction):
      return createAtom(text(fraction.isEmpty ? integer : "\(integer).\(fraction)"))
    case .at:
      return createAtom(text("@"))
    case .parens(let innerExpr, let form):
      return try formatParens(innerExpr, form)
    }
  }

  private func printFields(_ fields: [ProofField], _ separator: String) throws -> Minimal {
    try createAtom(
      format(
        "@[<b1>[%a]@]",
        formatDelimited(
          fields,
          { field in
            try format("@[<h>%s \(separator) %a@]", field.name, printExpr(field.value))
          })))
  }

  private func printSub(
    expression: Expr, modal: Modal, action: Expr, subscript subscriptExpr: Expr,
    isTsub: Bool
  ) throws -> Minimal {
    let isBox = modal == .box
    let open: String
    if !isTsub { open = isBox ? "[" : "<<" } else { open = isBox ? "[][" : "<><<" }
    return try createAtom(
      format(
        "@[<h>%s@[<b2>%a@]%s%a@]", open, printExpr(action), isBox ? "]_" : ">>_",
        printExpr(subscriptExpr)))
  }

  private func formatParens(_ innerExpr: Expr, _ form: ParenForm) throws -> Minimal {
    let label: String
    let names: [String]
    switch form {
    case .nlabel(let name, let list, _):
      label = name
      names = list
    case .xlabel(let name, let indices):
      label = name
      names = indices.map { entry in
        if entry.index >= 1 && entry.index <= context.stack.count {
          return getIndexName(entry.index)
        }
        return "¶\(entry.index)"
      }
    case .syntax:
      return try formatExpr(innerExpr)
    }
    let inner = try formatExpr(innerExpr)
    if names.isEmpty {
      let pattern: String
      if case .op = inner { pattern = "%s::(%a)" } else { pattern = "%s::%a" }
      return createAtom(format(pattern, label, printMinimal(inner)))
    }
    let namesDoc = formatDelimited(names, text)
    let pattern: String
    switch inner {
    case .atm: pattern = "%s(%a)::%a"
    case .big: pattern = "%s(%a)::(%a)"
    case .op: pattern = "(%s(%a):: %a)"
    }
    return createAtom(format(pattern, label, namesDoc, printMinimal(inner)))
  }

  func printDefinition(_ definition: Defn) throws -> Doc {
    switch definition.core {
    case .operator(let name, let body, _):
      return try printDefinitionValue(name, body)
    case .bpragma(let name, let body, _):
      return try printDefinitionValue(name, body)
    case .instance(let name, let instance):
      return try printInstanceDefinition(name, instance)
    case .recursive(let name, let shape):
      return format("@[<b2>NEW CONSTANT %s%a@]", pushName(context, name), printShape(shape))
    }
  }

  private func printDefinitionValue(_ name: String, _ body: Expr) throws -> Doc {
    if case .lambda(let params, let lambdaBody) = body.core {
      let bodyDoc = try withNames(context, params.map(\.name)) { _ in try printExpr(lambdaBody) }
      let printedName = pushName(context, name)
      return format(
        "@[<b2>%s@[<b1>(%a)@] ==@ %a@]", printedName,
        formatDelimited(params, printParam), bodyDoc)
    }
    let bodyDoc = try printExpr(body)
    return format("@[<b2>%s ==@ %a@]", pushName(context, name), bodyDoc)
  }

  private func printInstanceDefinition(_ name: String, _ instance: InstanceDefinition) throws -> Doc
  {
    let substitutionsDoc = try withNames(context, instance.args) { args in
      let doc = try format(
        "@[<b2>INSTANCE %s%a@]", instance.module,
        instance.substitutions.isEmpty
          ? []
          : format(
            "@ WITH@ %a",
            formatDelimited(
              instance.substitutions,
              { entry in
                try format("@[<b2>%s <- %a@]", entry.name, printExpr(entry.expression))
              })))
      return (doc: doc, args: args)
    }
    let printedName = pushName(context, name)
    let head: Doc =
      instance.args.isEmpty
      ? text(printedName)
      : format("%s (@[<b0>%a@])", printedName, formatDelimited(substitutionsDoc.args, text))
    return format("@[<b2>%a == %a@]", head, substitutionsDoc.doc)
  }

  func printHyp(_ hyp: Hyp) throws -> Doc {
    switch hyp.core {
    case .fresh(let fresh):
      let domainDoc = try fresh.domainVisibility == .visible ? fresh.domain.map(printExpr) : nil
      let printedName = pushName(context, fresh.name)
      return [
        .doc(
          format(
            "NEW %s %s%a", levelNames[fresh.level] ?? "UNKNOWN", printedName,
            printShape(fresh.shape))),
        .doc(domainDoc.map { format(" \\in %a", $0) } ?? []),
      ]
    case .flex(let name):
      return format("NEW VARIABLE %s", pushName(context, name))
    case .defn(let defn):
      let origin: Doc
      switch defn.whereDefined {
      case .builtin: origin = format("(* builtin *)@\n")
      case .proof: origin = format("(* from proof *)@\n")
      case .user: origin = []
      }
      return [
        .doc(options.isShowingAllDefinitions ? origin : []),
        .doc(try printDefinition(defn.definition)),
      ]
    case .fact(let fact):
      let doc = try format(
        "@[<h>%a %s@]", printExpr(fact.expression),
        options.isTemporal && fact.time == .now ? "(* non-[] *)" : "")
      _ = pushName(context, "")
      return doc
    }
  }

  func printSequent(_ sequent: Sequent, _ isTopLevel: Bool = false) throws -> Doc {
    let hyps = sequent.context
    if hyps.isEmpty { return try printExpr(sequent.active) }
    var hypDocs: [Doc] = []
    let showHidden = options.isShowingHidden
    for hyp in hyps {
      if !showHidden, case .fact(let fact) = hyp.core, fact.visibility == .hidden {
        if !context.hasUnderscoreDigit {
          context.stack.append(emptyIdent)
          context.emptyCount += 1
        } else {
          _ = pushName(context, "")
        }
        continue
      }
      if isElided(hyp, options) {
        _ = pushName(context, getHypName(hyp) ?? "")
        continue
      }
      let isHidden: Bool
      switch hyp.core {
      case .defn(let defn): isHidden = defn.visibility == .hidden
      case .fact(let fact): isHidden = fact.visibility == .hidden
      default:
        isHidden = false
      }
      hypDocs.append([
        .doc(showHidden && isHidden ? format("(* hidden *)@\n") : []),
        .doc(try printHyp(hyp)),
      ])
    }
    let activeDoc = try printExpr(sequent.active)
    if !isTopLevel { popNames(context, hyps.count) }
    if hypDocs.isEmpty { return activeDoc }
    return [
      .doc(format("@[<v0>ASSUME @[<v0>")),
      .doc(formatDelimited(hypDocs, { $0 })),
      .doc(format("@]@\nPROVE  %a@]", activeDoc)),
    ]
  }
}

private func createPrinter(_ hyps: [Hyp], _ options: PrinterOptions = PrinterOptions()) -> Printer {
  Printer(hyps, options)
}

func printExpression(_ hyps: [Hyp], _ expression: Expr) throws -> Doc {
  try createPrinter(hyps).printExpr(expression)
}

func printSequent(_ sequent: Sequent, _ options: PrinterOptions = PrinterOptions()) throws -> Doc {
  try createPrinter([], options).printSequent(sequent, true)
}

func formatObligation(_ sequent: Sequent, _ options: PrinterOptions = PrinterOptions()) throws
  -> String
{
  let rendered = renderDoc(try format("@[<b0>%a@]", printSequent(sequent, options)))
  let units = Array(rendered.utf16)
  var end = units.count
  while end > 0 {
    switch units[end - 1] {
    case 9...13, 32, 160, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF:
      end -= 1
    default:
      return String(decoding: units[..<end], as: UTF16.self)
    }
  }
  return ""
}
