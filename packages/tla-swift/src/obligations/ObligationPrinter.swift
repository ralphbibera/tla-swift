import Foundation

final class ObligationIdent {
  let rep: String
  let salt: Int
  let name: String
  let prev: ObligationIdent?

  init(rep: String, salt: Int, name: String, prev: ObligationIdent?) {
    self.rep = rep
    self.salt = salt
    self.name = name
    self.prev = prev
  }
}

final class ObligationNameEntry {
  var top: ObligationIdent?
  var count: Int
  init(top: ObligationIdent? = nil, count: Int = 0) {
    self.top = top
    self.count = count
  }
}

final class ObligationContext {
  var stack: [ObligationIdent] = []
  var entries: [String: ObligationNameEntry] = [:]
  var emptyCount = 0
  var hasUnderscoreDigit = false
}

let EMPTY_IDENT = ObligationIdent(rep: "", salt: -1, name: "", prev: nil)

private func isUnderscoreDigits(_ text: String) -> Bool {
  let characters = Array(text)
  if characters.count < 2 || characters[0] != "_" { return false }
  return characters.dropFirst().allSatisfy { $0.isNumber }
}

func createContext() -> ObligationContext { ObligationContext() }

func getBoundName(_ context: ObligationContext, _ index: Int) -> String? {
  let position = context.stack.count - index
  guard position >= 0, position < context.stack.count else { return nil }
  let ident = context.stack[position]
  if ident === EMPTY_IDENT {
    var salt = 0
    for current in context.stack.prefix(position) where current === EMPTY_IDENT { salt += 1 }
    return salt == 0 ? "" : "_\(salt)"
  }
  return ident.name
}

func pushName(_ context: ObligationContext, _ rep: String) -> String {
  if rep.isEmpty && !context.hasUnderscoreDigit {
    context.stack.append(EMPTY_IDENT)
    context.emptyCount += 1
    return ""
  }
  if !context.hasUnderscoreDigit && rep.count >= 2 && rep.hasPrefix("_") && isUnderscoreDigits(rep) {
    materializeEmptyIdents(context)
  }
  if let entry = context.entries[rep] {
    let previous = entry.top
    if previous == nil && entry.count == 0 {
      let ident = ObligationIdent(rep: rep, salt: 0, name: rep, prev: nil)
      context.stack.append(ident)
      entry.top = ident
      entry.count = 1
      return rep
    }
    var salt = previous.map { $0.salt + 1 } ?? 0
    var key = salt == 0 ? rep : "\(rep)_\(salt)"
    var keyEntry = key == rep ? entry : context.entries[key]
    while let existing = keyEntry, existing.count > 0 {
      salt += 1
      key = "\(rep)_\(salt)"
      keyEntry = context.entries[key]
    }
    let ident = ObligationIdent(rep: rep, salt: salt, name: key, prev: previous)
    context.stack.append(ident)
    entry.top = ident
    if let keyEntry {
      keyEntry.count += 1
    } else {
      context.entries[key] = ObligationNameEntry(top: nil, count: 1)
    }
    return key
  }
  let ident = ObligationIdent(rep: rep, salt: 0, name: rep, prev: nil)
  context.stack.append(ident)
  context.entries[rep] = ObligationNameEntry(top: ident, count: 1)
  return rep
}

private func materializeEmptyIdents(_ context: ObligationContext) {
  context.hasUnderscoreDigit = true
  if context.emptyCount == 0 { return }
  let emptyEntry = context.entries[""] ?? ObligationNameEntry()
  context.entries[""] = emptyEntry
  var previous = emptyEntry.top
  for index in context.stack.indices {
    if context.stack[index] !== EMPTY_IDENT { continue }
    var salt = previous.map { $0.salt + 1 } ?? 0
    var key = salt == 0 ? "" : "_\(salt)"
    var keyEntry = key.isEmpty ? emptyEntry : context.entries[key]
    while let existing = keyEntry, existing.count > 0 {
      salt += 1
      key = "_\(salt)"
      keyEntry = context.entries[key]
    }
    let ident = ObligationIdent(rep: "", salt: salt, name: key, prev: previous)
    context.stack[index] = ident
    previous = ident
    if let keyEntry {
      keyEntry.count += 1
    } else {
      context.entries[key] = ObligationNameEntry(top: nil, count: 1)
    }
  }
  emptyEntry.top = previous
  context.emptyCount = 0
}

func popNames(_ context: ObligationContext, _ count: Int) {
  for _ in 0..<count {
    guard let ident = context.stack.popLast() else { return }
    if ident === EMPTY_IDENT {
      context.emptyCount -= 1
      continue
    }
    if let repEntry = context.entries[ident.rep] {
      repEntry.top = ident.prev
      if ident.name == ident.rep {
        repEntry.count -= 1
        continue
      }
    }
    context.entries[ident.name]?.count -= 1
  }
}

private func withNames<Result>(
  _ context: ObligationContext, _ names: [String], _ body: ([String]) -> Result
) -> Result {
  let idents = names.map { pushName(context, $0) }
  let result = body(idents)
  popNames(context, names.count)
  return result
}

private enum ObligationAssoc { case left, non, right }

private indirect enum ObligationMinimal {
  case atm(Doc)
  case big(Doc)
  case op(name: String, doc: Doc, low: Int, high: Int, skeleton: ObligationSkeleton)
}

private indirect enum ObligationSkeleton {
  case infix(ObligationAssoc, ObligationMinimal, ObligationMinimal)
  case prefix(ObligationMinimal)
  case postfix(ObligationMinimal)
}

private func isBelow(_ high: Int, _ expression: ObligationMinimal) -> Bool {
  switch expression {
  case .atm: return true
  case .op(_, _, let low, _, _): return high < low
  case .big: return false
  }
}

private let docLParen = format("(")
private let docRParen = format(")")
private let docOpenH = format("@[<h>")
private let docOpenB0 = format("@[<b0>")
private let docClose = format("@]")

private func withParens(_ doc: Doc) -> Doc {
  .group([docLParen, doc, docRParen])
}

private func printOperand(_ operand: ObligationMinimal, _ isBare: Bool) -> Doc {
  isBare ? printMinimal(operand) : withParens(printMinimal(operand))
}

private func printMinimal(_ expression: ObligationMinimal) -> Doc {
  guard case .op(let name, let doc, let low, let high, let skeleton) = expression else {
    switch expression {
    case .atm(let doc), .big(let doc): return doc
    default: return .group([])
    }
  }
  _ = name; _ = low
  switch skeleton {
  case .prefix(let operand), .postfix(let operand):
    let sameKind: Bool
    if case .op(_, _, _, _, let innerSkeleton) = operand {
      switch (skeleton, innerSkeleton) {
      case (.prefix, .prefix), (.postfix, .postfix): sameKind = true
      default: sameKind = false
      }
    } else { sameKind = false }
    let operandDoc = printOperand(operand, isBelow(high, operand) || sameKind)
    if case .prefix = skeleton {
      return .group([docOpenH, doc, operandDoc, docClose])
    }
    return .group([docOpenH, operandDoc, doc, docClose])
  case .infix(let assoc, let left, let right):
    let leftSame = { () -> Bool in
      if case .op(let leftName, _, _, _, _) = left, leftName == name, assoc == .left { return true }
      return false
    }()
    let rightSame = { () -> Bool in
      if assoc == .right, case .op(_, _, _, _, .infix(let innerAssoc, _, _)) = right,
        innerAssoc == .right { return true }
      return false
    }()
    return .group([
      docOpenB0, printOperand(left, isBelow(high, left) || leftSame), doc,
      printOperand(right, isBelow(high, right) || rightSame), docClose,
    ])
  }
}

private func createAtom(_ doc: Doc) -> ObligationMinimal { .atm(doc) }
private func createBig(_ doc: Doc) -> ObligationMinimal { .big(doc) }

private func isWith(_ expression: Expr) -> Bool {
  switch expression.kind {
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

func formatObligationOptions(
  isShowingHidden: Bool = false, isShowingAllDefinitions: Bool = false, isTemporal: Bool = false
) -> PrinterOptions {
  PrinterOptions(
    isShowingHidden: isShowingHidden, isShowingAllDefinitions: isShowingAllDefinitions,
    isTemporal: isTemporal)
}

private func isElided(_ hyp: Hyp, _ options: PrinterOptions) -> Bool {
  if options.isShowingHidden { return false }
  switch hyp.kind {
  case .defn(let definition, let whereDefined, let visibility, _, _):
    if options.isShowingAllDefinitions { return false }
    let isUser: Bool
    if case .user = whereDefined { isUser = true } else { isUser = false }
    if visibility == .hidden || !isUser { return true }
    if case .operator(_, let body, _) = definition.kind { return isWith(body) }
    return false
  case .fact(let expression, let visibility, _, _):
    return visibility == .hidden || isWith(expression)
  default: return false
  }
}

private func printShape(_ shape: Shape) -> Doc {
  if shape == 0 { return .group([]) }
  return format(
    "@[<hov1>(%a)@]",
    formatDelimited(Array(repeating: "_", count: shape), { text($0) }))
}

private func printParam(_ param: ObligationParam) -> Doc {
  format("%s%a", param.name, printShape(param.shape))
}

private let obligationLevelNames: [ObligationLevel: String] = [
  .constant: "CONSTANT", .state: "STATE", .action: "ACTION", .temporal: "TEMPORAL",
  .unknown: "UNKNOWN",
]

final class ObligationPrinter {
  let context: ObligationContext
  let hyps: [Hyp]
  let options: PrinterOptions

  init(_ hyps: [Hyp], _ options: PrinterOptions = PrinterOptions()) {
    self.context = createContext()
    self.hyps = hyps
    self.options = options
  }

  fileprivate func printExpr(_ expression: Expr) -> Doc {
    printMinimal(formatExpr(expression))
  }

  func printLambda(_ params: [ObligationParam], _ body: Expr) -> Doc {
    withNames(context, params.map(\.name)) { _ in
      format(
        "@[<b2>LAMBDA @[<hv0>%a@] :@ %a@]",
        formatDelimited(params, printParam), printExpr(body))
    }
  }

  func formatBounds<Result>(
    _ bounds: [ObligationBound], _ body: (Doc) -> Result
  ) -> Result {
    let domains = bounds.map { bound -> Doc? in
      if case .domain(let expression) = bound.domain { return printExpr(expression) }
      return nil
    }
    return withNames(context, bounds.map(\.name)) { names in
      var chunks: [(names: [String], index: Int)] = []
      for index in bounds.indices {
        let bound = bounds[index]
        if index > 0, case .ditto = bound.domain {
          chunks[chunks.count - 1].names.append(names[index])
        } else {
          chunks.append((names: [names[index]], index: index))
        }
      }
      let boundsDoc = formatDelimited(chunks, { chunk in
        let namesDoc = formatDelimited(chunk.names, text)
        switch bounds[chunk.index].domain {
        case .noDomain: return namesDoc
        case .ditto: return format("@[<hov0>%a@ \\in ??????@]", namesDoc)
        case .domain: return format("@[<hov0>%a@ \\in %a@]", namesDoc, domains[chunk.index] ?? .group([]))
        }
      })
      return body(boundsDoc)
    }
  }

  func printSelector(_ selector: ObligationSelector) -> Doc {
    switch selector {
    case .down: return format(":")
    case .left: return format("<<")
    case .right: return format(">>")
    case .at: return text("@")
    case .number(let value): return text(String(value))
    case .instance(let args):
      return format("@[<b1>(%a)@]", formatDelimited(args, printExpr))
    case .label(let label, let args):
      if args.isEmpty { return text(label) }
      return format(
        "@[<b2>%s@,@[<b1>(%a)@]@]", label, formatDelimited(args, printExpr))
    }
  }

  func printSelectors(_ selectors: [ObligationSelector]) -> Doc {
    if selectors.isEmpty { return .group([]) }
    return .group([format("!"), formatDelimited(selectors, printSelector, separator: format("!"))])
  }

  func getIndexName(_ index: Int) -> String {
    if index < 0 { return "#$$\(abs(index))" }
    if index == 0 { return "#$0" }
    if index <= context.stack.count { return getBoundName(context, index) ?? "" }
    let hypIndex = hyps.count - (index - context.stack.count)
    if hypIndex >= 0 && hypIndex < hyps.count {
      return getHypName(hyps[hypIndex]) ?? "??? FACT ???"
    }
    return "#$$\(index)"
  }

  fileprivate func formatApply(_ operatorExpression: Expr, _ args: [Expr]) -> ObligationMinimal {
    if case .lambda(let params, let body) = operatorExpression.kind {
      return .op(
        name: " ", doc: format("@ "), low: 20, high: 20,
        skeleton: .infix(
          .left, createBig(printLambda(params, body)),
          createAtom(format("(%a)", formatDelimited(args, printExpr)))))
    }
    if case .bang = operatorExpression.kind {
      return args.isEmpty
        ? formatExpr(operatorExpression)
        : createAtom(
          format(
            "@[<b2>%a@[<b1>(%a)@]@]", printExpr(operatorExpression),
            formatDelimited(args, printExpr)))
    }
    if case .internal(let builtin) = operatorExpression.kind, args.count == 1 {
      if builtin == .boxFalse || builtin == .unprimable { return formatExpr(args[0]) }
      if builtin == .irregular {
        return createAtom(
          format("@[<h>@<1>%s%a@<1>%s@]", "<[", printExpr(args[0]), "]>"))
      }
    }
    let form: ObligationOperator
    switch operatorExpression.kind {
    case .ix(let index):
      form = lookupOperator(getIndexName(index))
    case .opaque(let name):
      let found = lookupOperator(name)
      form = ObligationOperator(
        name: "?\(found.name)", low: found.low, high: found.high, fixity: found.fixity)
    case .internal(let builtin):
      form = getStandardForm(builtin)
    default:
      obligationFail("Cannot print this operator")
    }
    func getOperation(_ doc: Doc, _ skeleton: ObligationSkeleton) -> ObligationMinimal {
      .op(name: form.name, doc: doc, low: form.low, high: form.high, skeleton: skeleton)
    }
    if args.isEmpty { return createAtom(text(form.name)) }
    if form.fixity == .nonfix {
      return createAtom(
        format("@[<b2>%s@[<b1>(%a)@]@]", form.name, formatDelimited(args, printExpr)))
    }
    if form.fixity == .prefix && args.count == 1 {
      let lastIsLetter = form.name.last?.isLetter ?? false
      return getOperation(
        lastIsLetter ? format("%s@ ", form.name) : text(form.name),
        .prefix(formatExpr(args[0])))
    }
    if form.fixity == .postfix && args.count == 1 {
      return getOperation(text(form.name), .postfix(formatExpr(args[0])))
    }
    if (form.fixity == .infixLeft || form.fixity == .infixNon || form.fixity == .infixRight)
      && args.count == 2
    {
      let assoc: ObligationAssoc =
        form.fixity == .infixLeft ? .left : form.fixity == .infixRight ? .right : .non
      let doc = form.name == ".." ? text(form.name) : format("@ %s ", form.name)
      return getOperation(
        doc, .infix(assoc, formatExpr(args[0]), formatExpr(args[1])))
    }
    obligationFail("Arity mismatch for operator \(form.name)")
  }

  fileprivate func formatExpr(_ expression: Expr) -> ObligationMinimal {
    switch expression.kind {
    case .ix, .opaque, .internal:
      return formatApply(expression, [])
    case .lambda(let params, let body):
      return createBig(printLambda(params, body))
    case .bang(let innerExpr, let selectors):
      return createAtom(.group([printExpr(innerExpr), printSelectors(selectors)]))
    case .apply(let op, let args):
      return formatApply(op, args)
    case .sequent(let sequent):
      return createBig(printSequent(sequent))
    case .with(let innerExpr, _):
      return formatExpr(innerExpr)
    case .ifExpr(let condition, let consequent, let alternative):
      return createBig(
        format(
          "@[<hv2>@[<b2>IF@ %a@]@ @[<b2>THEN %a@]@ @[<b2>ELSE %a@]@]",
          printExpr(condition), printExpr(consequent), printExpr(alternative)))
    case .list(let bullet, let items):
      if bullet == .refs && items.isEmpty { return createAtom(format("TRUE")) }
      if bullet == .refs && items.count == 1 { return formatExpr(items[0]) }
      let marker = bullet == .or ? "\\/" : "/\\"
      return createBig(
        format(
          "@[<v0>%a@]",
          formatDelimited(
            items, { item in format("@[<h>%s %a@]", marker, printExpr(item)) },
            separator: format("@,"))))
    case .letExpr(let definitions, let body):
      let definitionsDoc = formatDelimited(
        definitions, printDefinition, separator: format("@,"))
      let bodyDoc = printExpr(body)
      popNames(context, definitions.count)
      return createBig(
        .group([
          format("@[<hv0>LET @[<v0>"), definitionsDoc, format("@]@\nIN  %a@]", bodyDoc),
        ]))
    case .quant(let quantifier, let bounds, let body):
      return formatBounds(bounds) { boundsDoc in
        createBig(
          format(
            "@[<b3>%s @[<b0>%a@] :@ %a@]",
            quantifier == .forall ? "\\A" : "\\E", boundsDoc, printExpr(body)))
      }
    case .tquant(let quantifier, let names, let body):
      return withNames(context, names) { names in
        createBig(
          format(
            "@[<b4>%s @[<b0>%a@] : %a@]",
            quantifier == .forall ? "\\AA" : "\\EE", formatDelimited(names, text),
            printExpr(body)))
      }
    case .choose(let name, let domain, let body):
      let domainDoc = domain.map(printExpr)
      return withNames(context, [name]) { names in
        if let domainDoc {
          return createBig(
            format(
              "@[<b2>CHOOSE @[<b2>%s \\in@ %a@] :@ %a@]", names[0], domainDoc,
              printExpr(body)))
        }
        return createBig(format("@[<b2>CHOOSE %s :@ %a@]", names[0], printExpr(body)))
      }
    case .setSt(let name, let domain, let body):
      let domainDoc = printExpr(domain)
      return withNames(context, [name]) { names in
        createAtom(
          format(
            "@[<b3>{@[<b2>%s \\in@ %a@] :@ %a}@]", names[0], domainDoc, printExpr(body)))
      }
    case .setOf(let element, let bounds):
      return formatBounds(bounds) { boundsDoc in
        createAtom(format("@[<b3>{%a :@ %a}@]", printExpr(element), boundsDoc))
      }
    case .setEnum(let elements):
      return createAtom(
        format("@[<h>{@[<b0>%a@]}@]", formatDelimited(elements, printExpr)))
    case .arrow(let domain, let range):
      return createAtom(
        format("@[<b3>[%a ->@ %a]@]", printExpr(domain), printExpr(range)))
    case .fcn(let bounds, let body):
      return formatBounds(bounds) { boundsDoc in
        createAtom(format("@[<b3>[%a |->@ %a]@]", boundsDoc, printExpr(body)))
      }
    case .fcnApp(let function, let args):
      let target = formatExpr(function)
      let isAtomic: Bool
      if case .atm = target { isAtomic = true } else { isAtomic = false }
      return createAtom(
        format(
          "@[<h>%s%a%s@[<b1>[%a]@]@]",
          isAtomic ? "" : "(", printMinimal(target), isAtomic ? "" : ")",
          formatDelimited(args, printExpr)))
    case .product(let factors):
      if factors.count == 1 { return formatExpr(factors[0]) }
      if factors.isEmpty { obligationFail("Expr.Fmt.fmt_expr: PRODUCT []") }
      let rest = Expr(
        .product(Array(factors.dropFirst())), location: expression.location,
        isAtomic: expression.isAtomic)
      return .op(
        name: "\\X", doc: format("@ \\X "), low: 10, high: 13,
        skeleton: .infix(.right, formatExpr(factors[0]), formatExpr(rest)))
    case .tuple(let elements):
      return createAtom(format("@[<b2><<%a>>@]", formatDelimited(elements, printExpr)))
    case .rect(let fields):
      return printFields(fields, separator: ":")
    case .record(let fields):
      return printFields(fields, separator: "|->")
    case .except(let function, let specs):
      return createAtom(
        format(
          "@[<b3>[%a EXCEPT@ @[<v0>%a@]]@]", printExpr(function),
          formatDelimited(specs, { spec in
            let trail = spec.trail.map { point -> Doc in
              switch point {
              case .dot(let field): return format(".%s", field)
              case .apply(let expression): return format("[%a]", printExpr(expression))
              }
            }
            return format("!@[<h>%a = %a@]", formatDelimited(trail, { $0 }), printExpr(spec.value))
          })))
    case .dot(let innerExpr, let field):
      return .op(
        name: ".", doc: format("."), low: 16, high: 16,
        skeleton: .infix(.left, formatExpr(innerExpr), createAtom(text(field))))
    case .sub(let modal, let action, let subscriptExpr):
      return printSub(expression: expression, modal: modal, action: action, subscript: subscriptExpr, isTsub: false)
    case .tsub(let modal, let action, let subscriptExpr):
      return printSub(expression: expression, modal: modal, action: action, subscript: subscriptExpr, isTsub: true)
    case .fair(let fairness, let subscriptExpr, let action):
      return createBig(
        format(
          "@[<h>%s_%a (%a)@]", fairness == .weak ? "WF" : "SF",
          withParens(printExpr(subscriptExpr)), printExpr(action)))
    case .caseExpr(let arms, let other):
      return createBig(
        format(
          "@[<v2>CASE %a%a@]",
          formatDelimited(
            arms,
            { arm in
              format("@[<b2>%a ->@ %a@]", printExpr(arm.condition), printExpr(arm.body))
            }, separator: format("@,[] ")),
          other.map { format("@,[] @[<b2>OTHER ->@ %a@]", printExpr($0)) } ?? .group([])))
    case .string(let value):
      return createAtom(format("\"%s\"", value))
    case .num(let integer, let fraction):
      return createAtom(text(fraction.isEmpty ? integer : "\(integer).\(fraction)"))
    case .at:
      return createAtom(text("@"))
    case .parens(let innerExpr, let form):
      return formatParens(innerExpr, form)
    }
  }

  private func printFields(_ fields: [ObligationField], separator: String) -> ObligationMinimal {
    createAtom(
      format(
        "@[<b1>[%a]@]",
        formatDelimited(fields, { field in
          format("@[<h>%s \(separator) %a@]", field.name, printExpr(field.value))
        })))
  }

  private func printSub(
    expression: Expr, modal: ObligationModal, action: Expr, subscript subscriptExpr: Expr,
    isTsub: Bool
  ) -> ObligationMinimal {
    let isBox = modal == .box
    let open: String
    if !isTsub { open = isBox ? "[" : "<<" } else { open = isBox ? "[][" : "<><<" }
    return createAtom(
      format(
        "@[<h>%s@[<b2>%a@]%s%a@]", open, printExpr(action), isBox ? "]_" : ">>_",
        printExpr(subscriptExpr)))
  }

  private func formatParens(_ innerExpr: Expr, _ form: ObligationParenForm) -> ObligationMinimal {
    if case .syntax = form { return formatExpr(innerExpr) }
    let label: String
    let names: [String]
    switch form {
    case .nlabel(let name, let list, _):
      label = name; names = list
    case .xlabel(let name, let indices):
      label = name
      names = indices.map { entry in
        if entry.index >= 1 && entry.index <= context.stack.count {
          return getIndexName(entry.index)
        }
        return "¶\(entry.index)"
      }
    case .syntax:
      return formatExpr(innerExpr)
    }
    let inner = formatExpr(innerExpr)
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

  func printDefinition(_ definition: Defn) -> Doc {
    switch definition.kind {
    case .operator(let name, let body, _):
      return printDefinitionValue(name, body)
    case .bpragma(let name, let body, let pragmas):
      _ = pragmas
      return printDefinitionValue(name, body)
    case .instance(let name, let instance):
      return printInstanceDefinition(name, instance)
    case .recursive(let name, let shape):
      return format("@[<b2>NEW CONSTANT %s%a@]", pushName(context, name), printShape(shape))
    }
  }

  private func printDefinitionValue(_ name: String, _ body: Expr) -> Doc {
    if case .lambda(let params, let lambdaBody) = body.kind {
      let bodyDoc = withNames(context, params.map(\.name)) { _ in printExpr(lambdaBody) }
      let printedName = pushName(context, name)
      return format(
        "@[<b2>%s@[<b1>(%a)@] ==@ %a@]", printedName,
        formatDelimited(params, printParam), bodyDoc)
    }
    let bodyDoc = printExpr(body)
    return format("@[<b2>%s ==@ %a@]", pushName(context, name), bodyDoc)
  }

  private func printInstanceDefinition(_ name: String, _ instance: InstanceDefinition) -> Doc {
    let substitutionsDoc = withNames(context, instance.args) { args in
      let doc = format(
        "@[<b2>INSTANCE %s%a@]", instance.module,
        instance.substitutions.isEmpty
          ? .group([])
          : format(
            "@ WITH@ %a",
            formatDelimited(instance.substitutions, { entry in
              format("@[<b2>%s <- %a@]", entry.name, printExpr(entry.expression))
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

  func printHyp(_ hyp: Hyp) -> Doc {
    switch hyp.kind {
    case .fresh(let name, let shape, let level, let domain, let domainVisibility):
      let domainDoc = domainVisibility == .visible ? domain.map(printExpr) : nil
      let printedName = pushName(context, name)
      return .group([
        format("NEW %s %s%a", obligationLevelNames[level] ?? "UNKNOWN", printedName, printShape(shape)),
        domainDoc.map { format(" \\in %a", $0) } ?? .group([]),
      ])
    case .flex(let name):
      return format("NEW VARIABLE %s", pushName(context, name))
    case .defn(let definition, let whereDefined, _, _, _):
      let origin: Doc
      switch whereDefined {
      case .builtin: origin = format("(* builtin *)@\n")
      case .proof: origin = format("(* from proof *)@\n")
      case .user: origin = .group([])
      }
      return .group([
        options.isShowingAllDefinitions ? origin : .group([]),
        printDefinition(definition),
      ])
    case .fact(let expression, _, let time, _):
      let doc = format(
        "@[<h>%a %s@]", printExpr(expression),
        options.isTemporal && time == .now ? "(* non-[] *)" : "")
      _ = pushName(context, "")
      return doc
    }
  }

  func printSequent(_ sequent: Sequent, isTopLevel: Bool = false) -> Doc {
    let hyps = sequent.context
    if hyps.isEmpty { return printExpr(sequent.active) }
    var hypDocs: [Doc] = []
    let showHidden = options.isShowingHidden
    for hyp in hyps {
      if !showHidden, case .fact(_, let visibility, _, _) = hyp.kind, visibility == .hidden {
        if !context.hasUnderscoreDigit {
          context.stack.append(EMPTY_IDENT)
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
      switch hyp.kind {
      case .defn(_, _, let visibility, _, _), .fact(_, let visibility, _, _):
        isHidden = visibility == .hidden
      default:
        isHidden = false
      }
      hypDocs.append(.group([
        showHidden && isHidden ? format("(* hidden *)@\n") : .group([]),
        printHyp(hyp),
      ]))
    }
    let activeDoc = printExpr(sequent.active)
    if !isTopLevel { popNames(context, hyps.count) }
    if hypDocs.isEmpty { return activeDoc }
    return .group([
      format("@[<v0>ASSUME @[<v0>"),
      formatDelimited(hypDocs, { $0 }),
      format("@]@\nPROVE  %a@]", activeDoc),
    ])
  }
}

func createPrinter(_ hyps: [Hyp], _ options: PrinterOptions = PrinterOptions()) -> ObligationPrinter {
  ObligationPrinter(hyps, options)
}

func printExpression(_ hyps: [Hyp], _ expression: Expr) -> Doc {
  createPrinter(hyps).printExpr(expression)
}

func printSequent(_ sequent: Sequent, _ options: PrinterOptions = PrinterOptions()) -> Doc {
  createPrinter([], options).printSequent(sequent, isTopLevel: true)
}

func formatObligation(_ sequent: Sequent, _ options: PrinterOptions = PrinterOptions()) -> String {
  renderDoc(format("@[<b0>%a@]", printSequent(sequent, options))).trimmingCharacters(in: .newlines)
}
