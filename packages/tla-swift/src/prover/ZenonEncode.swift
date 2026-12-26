private let zenonSpace = format("@ ")

private let zenonAtoms: [ObligationBuiltin: String] = [
  .true: "T.", .false: "F.", .string: "TLA.STRING", .boolean: "(TLA.set T. F.)",
  .nat: "arith.N", .int: "arith.Z", .real: "arith.R", .infinity: "arith.Infinity",
  .any: "TLA.Any",
]

private let zenonOperators: [ObligationBuiltin: (String, Int)] = [
  .implies: ("=>", 2), .equiv: ("<=>", 2), .conj: ("/\\", 2), .disj: ("\\/", 2),
  .neg: ("-.", 1), .eq: ("=", 2), .domain: ("TLA.DOMAIN", 1), .subset: ("TLA.SUBSET", 1),
  .union: ("TLA.UNION", 1), .subseteq: ("TLA.subseteq", 2), .mem: ("TLA.in", 2),
  .setminus: ("TLA.setminus", 2), .cap: ("TLA.cap", 2), .cup: ("TLA.cup", 2),
  .plus: ("arith.add", 2), .uminus: ("arith.minus", 1), .times: ("arith.mul", 2),
  .ratio: ("arith.div", 2), .quotient: ("arith.euclidiv", 2), .remainder: ("arith.mod", 2),
  .exp: ("arith.power", 2), .lteq: ("arith.le", 2), .lt: ("arith.lt", 2),
  .range: ("arith.intrange", 2), .seq: ("TLA.Seq", 1), .len: ("TLA.Len", 1),
  .bseq: ("TLA.BSeq", 1), .cat: ("TLA.concat", 2), .append: ("TLA.Append", 2),
  .head: ("TLA.Head", 1), .tail: ("TLA.Tail", 1), .subseq: ("TLA.SubSeq", 3),
  .selectSeq: ("TLA.SelectSeq", 2), .oneArg: ("TLA.oneArg", 2), .extend: ("TLA.extend", 2),
  .print: ("TLA.Print", 2), .printT: ("TLA.PrintT", 1), .assert: ("TLA.Assert", 2),
  .javaTime: ("TLA.JavaTime", 0), .tlcGet: ("TLA.TLCGet", 1), .tlcSet: ("TLA.TLCSet", 2),
  .permutations: ("TLA.Permutations", 1), .sortSeq: ("TLA.SortSeq", 2),
  .randomElement: ("TLA.RandomElement", 1), .toString: ("TLA.ToString", 1),
]

private func zenonSuccessors(_ integer: String) throws -> String {
  let count = try getSuccessorCount(integer)
  return String(repeating: "(TLA.fapply TLA.Succ ", count: count) + "0"
    + String(repeating: ")", count: count)
}

private final class ZenonEncoder {
  let context = ObligationContext()

  func encode(_ id: Int, _ sequent: Sequent) throws -> String {
    var doc: Doc
    do {
      let hypotheses = Doc.group(try sequent.context.map { try printHyp($0) })
      let goal = try format("$goal %a", printExpr(sequent.active))
      doc = Doc.group([hypotheses, goal])
    } catch let error as TlaUnsupportedError {
      throw TlaProverError("Zenon: unsupported operator \(error.message)")
    }
    return renderDoc(.group([format(";; obligation #%s@\n", String(id)), doc]))
  }

  func adjoin(_ name: String) throws -> String {
    pushName(context, try pickle(name))
  }

  func bump() -> String { pushName(context, "") }

  func delimited(_ args: [Expr]) throws -> Doc {
    var docs: [Doc] = []
    docs.reserveCapacity(args.count)
    for arg in args { docs.append(try printExpr(arg)) }
    return formatDelimited(docs, { $0 }, separator: zenonSpace)
  }

  func nonatomic(_ name: String, _ args: [Expr]) throws -> Doc {
    try format("(%s %a)", name, delimited(args))
  }

  func printBinder(_ name: String, _ before: Doc, _ body: Expr) throws -> Doc {
    let bound = try adjoin(name)
    let doc = try format("%a((%s) %a))", before, bound, printExpr(body))
    popNames(context, 1)
    return doc
  }

  func printBoundedChoose(_ name: String, _ domain: Expr, _ body: Expr) throws -> Doc {
    let printedDomain = try printExpr(domain)
    let bound = try adjoin(name)
    let doc = try format(
      "(t. ((%s) (/\\ (TLA.in %s %a) %a)))", bound, bound, printedDomain, printExpr(body))
    popNames(context, 1)
    return doc
  }

  func printInternal(_ builtin: ObligationBuiltin, _ args: [Expr]) throws -> Doc {
    if let atom = zenonAtoms[builtin], args.isEmpty { return text(atom) }
    if let operation = zenonOperators[builtin], operation.1 == args.count {
      return try nonatomic(operation.0, args)
    }
    if args.count == 2 {
      switch builtin {
      case .neq: return try format("(-. %a)", nonatomic("=", args))
      case .notmem: return try format("(-. %a)", nonatomic("TLA.in", args))
      case .minus:
        let uminus = applyBuiltin(.uminus, [args[1]], from: args[1])
        return try nonatomic("arith.add", [args[0], uminus])
      case .gteq: return try nonatomic("arith.le", Array(args.reversed()))
      case .gt: return try nonatomic("arith.lt", Array(args.reversed()))
      default: break
      }
    }
    if builtin == .unprimable, args.count == 1 { return try printExpr(args[0]) }
    throw getUnprintableError(builtin, args.count, "Backend.Zenon.fmt_apply")
  }

  func printApply(_ operatorExpr: Expr, _ args: [Expr]) throws -> Doc {
    switch operatorExpr.kind {
    case .ix(let index):
      let name = getBoundName(context, index)
      guard index > 0, let name else { throw TlapmBugError() }
      return args.isEmpty ? text(name) : try nonatomic(name, args)
    case .opaque(let opaqueName):
      let name = try pickle(opaqueName)
      return args.isEmpty ? text(name) : try nonatomic(name, args)
    case .internal(let builtin):
      return try printInternal(builtin, args)
    case .lambda(let params, let body):
      var names: [Doc] = []
      for param in params { names.append(format("%s ", try adjoin(param.name))) }
      let doc = try format("((%a) %a)", Doc.group(names), printExpr(body))
      popNames(context, params.count)
      return doc
    default:
      throw TlapmBugError()
    }
  }

  func printQuant(_ quantifier: String, _ bounds: [ObligationBound], _ body: Expr) throws -> Doc {
    if bounds.isEmpty { return try printExpr(body) }
    let split = try splitFirstBound(quantifier, bounds, body)
    let isForall = quantifier == "Forall"
    switch split.first.domain {
    case .noDomain:
      return try printBinder(
        split.first.name, text(isForall ? "(A. " : "(E. "), split.inner)
    case .domain(let expression):
      let domain = try printExpr(expression)
      return try printBinder(
        split.first.name,
        format("(%s %a ", isForall ? "TLA.bAll" : "TLA.bEx", domain),
        split.inner)
    case .ditto:
      throw TlapmBugError()
    }
  }

  func printOneBound(
    _ name: String, _ bounds: [ObligationBound], _ body: Expr, _ what: String
  ) throws -> Doc {
    guard bounds.count == 1 else {
      throw TlaUnsupportedError("\(what) (multiple declared constants)")
    }
    let bound = bounds[0]
    guard case .domain(let expression) = bound.domain else { throw TlapmBugError() }
    return try printBinder(
      bound.name, format("(%s %a ", name, try printExpr(expression)), body)
  }

  func printNestedSequent(_ inner: Sequent) throws -> Doc {
    if inner.context.isEmpty { return try printExpr(inner.active) }
    let hyp = inner.context[0]
    let rest = Sequent(context: Array(inner.context.dropFirst()), active: inner.active)
    func printRest() throws -> Doc { try printNestedSequent(rest) }
    switch hyp.kind {
    case .fact(let expression, let visibility, _, _):
      var visibleFact = false
      if case .visible = visibility { visibleFact = true }
      let fact: Doc? = visibleFact ? try printExpr(expression) : nil
      _ = bump()
      let doc: Doc
      if let fact {
        doc = try format("(=> %a %a)", fact, printRest())
      } else {
        doc = try printRest()
      }
      popNames(context, 1)
      return doc
    case .defn:
      throw TlapmBugError()
    case .fresh(let name, _, _, let domain, let domainVisibility):
      var isVisible = false
      if case .visible = domainVisibility { isVisible = true }
      let visibleDomain: Doc? =
        domain != nil && isVisible ? try printExpr(domain!) : nil
      let boundName = try adjoin(name)
      let doc: Doc
      if let visibleDomain {
        doc = try format("(TLA.bAll %a ((%s) %a))", visibleDomain, boundName, printRest())
      } else {
        doc = try format("(A. ((%s) %a))", boundName, printRest())
      }
      popNames(context, 1)
      return doc
    case .flex(let name):
      let boundName = try adjoin(name)
      let doc = try format("(A. ((%s) (A. ((%s') %a))))", boundName, boundName, printRest())
      popNames(context, 1)
      return doc
    }
  }

  func printExpr(_ expression: Expr) throws -> Doc {
    switch expression.kind {
    case .ix, .internal, .opaque, .lambda:
      return try printApply(expression, [])
    case .apply(let operatorExpr, let args):
      return try printApply(operatorExpr, args)
    case .sequent(let inner):
      return try printNestedSequent(inner)
    case .with(let inner, _):
      return try printExpr(inner)
    case .parens(let inner, _):
      return try printExpr(inner)
    case .ifExpr(let condition, let consequent, let alternative):
      return try format(
        "(TLA.cond %a %a %a)", printExpr(condition), printExpr(consequent),
        printExpr(alternative))
    case .list(let bullet, let items):
      let isRefs: Bool
      let isOr: Bool
      switch bullet {
      case .refs: isRefs = true; isOr = false
      case .or: isRefs = false; isOr = true
      case .and: isRefs = false; isOr = false
      }
      if isRefs && items.isEmpty { throw TlapmBugError() }
      if isRefs && items.count == 1 { return try printExpr(items[0]) }
      return try format(
        "(%s %a)", isOr ? "\\/" : "/\\", delimited(items))
    case .quant(let quantifier, let bounds, let body):
      let isForall: Bool
      switch quantifier {
      case .forall: isForall = true
      case .exists: isForall = false
      }
      return try printQuant(isForall ? "Forall" : "Exists", bounds, body)
    case .tquant:
      throw TlaUnsupportedError("\\AA or \\EE")
    case .choose(let name, let domain, let body):
      if let domain {
        return try printBoundedChoose(name, domain, body)
      }
      return try printBinder(name, text("(t. "), body)
    case .setSt(let name, let domain, let body):
      return try printBinder(
        name, format("(TLA.subsetOf %a ", try printExpr(domain)), body)
    case .setOf(let element, let bounds):
      return try printOneBound("TLA.setOfAll", bounds, element, "Setof")
    case .fcn(let bounds, let body):
      return try printOneBound("TLA.Fcn", bounds, body, "Fcn")
    case .setEnum(let elements):
      if elements.isEmpty { return text("TLA.emptyset") }
      var parts: [Doc] = [text("(TLA.set")]
      for element in elements { parts.append(try format(" %a", printExpr(element))) }
      parts.append(text(")"))
      return Doc.group(parts)
    case .fcnApp(let function, let args):
      let printedFunction = try printExpr(function)
      if args.count == 1 {
        return try format(
          "(TLA.fapply %a %a)", printedFunction, printExpr(args[0]))
      }
      return try format(
        "(TLA.fapply %a (TLA.tuple %a))", printedFunction, delimited(args))
    case .arrow(let domain, let range):
      return try format(
        "(TLA.FuncSet %a %a)", printExpr(domain), printExpr(range))
    case .rect(let fields):
      return try printFields("(TLA.recordset", fields)
    case .record(let fields):
      return try printFields("(TLA.record", fields)
    case .except(let function, let specs):
      guard specs.count == 1, specs[0].trail.count == 1 else {
        throw TlaUnsupportedError("complex EXCEPT")
      }
      let point = specs[0].trail[0]
      let argument: Doc
      switch point {
      case .dot(let field): argument = text("\"\(field)\"")
      case .apply(let expression): argument = try printExpr(expression)
      }
      return try format(
        "(TLA.except %a %a %a)", printExpr(function), argument,
        printExpr(specs[0].value))
    case .dot(let inner, let field):
      return try format("(TLA.fapply %a \"%s\")", printExpr(inner), field)
    case .tuple(let elements):
      return try format("(TLA.tuple %a)", delimited(elements))
    case .product(let factors):
      if factors.count == 2 {
        return try format(
          "(TLA.prod %a %a)", printExpr(factors[0]), printExpr(factors[1]))
      }
      return try format("(TLA.Product (TLA.tuple %a))", delimited(factors))
    case .sub:
      throw TlaUnsupportedError("Sub")
    case .tsub:
      throw TlaUnsupportedError("Tsub")
    case .fair:
      throw TlaUnsupportedError("Fair")
    case .caseExpr(let arms, let other):
      var armDocs: [Doc] = []
      for arm in arms {
        armDocs.append(try format("%a %a", printExpr(arm.condition), printExpr(arm.body)))
      }
      let rendered = formatDelimited(armDocs, { $0 }, separator: zenonSpace)
      if let other {
        return try format("(TLA.CASE %a %a)@]", rendered, printExpr(other))
      }
      return format("(TLA.CASE %a )", rendered)
    case .string(let value):
      return format("\"%s\"", value)
    case .num(let integer, let fraction):
      if !fraction.isEmpty { throw TlaUnsupportedError("Real number constants") }
      return text(try zenonSuccessors(integer))
    case .bang, .letExpr, .at:
      throw TlapmBugError()
    }
  }

  private func printFields(_ start: String, _ fields: [ObligationField]) throws -> Doc {
    var parts: [Doc] = [text(start)]
    for field in fields {
      parts.append(try format(" \"%s\" %a", field.name, printExpr(field.value)))
    }
    parts.append(text(")"))
    return Doc.group(parts)
  }

  func printHyp(_ hyp: Hyp) throws -> Doc {
    switch hyp.kind {
    case .fresh(let name, _, _, let domain, let domainVisibility):
      var isVisible = false
      if case .visible = domainVisibility { isVisible = true }
      let visibleDomain: Doc? =
        domain != nil && isVisible ? try printExpr(domain!) : nil
      let boundName = try adjoin(name)
      guard let visibleDomain else { return .group([]) }
      return try format("$hyp \"%s_in\" (TLA.in %s %a)@\n", boundName, boundName, visibleDomain)
    case .flex(let name):
      _ = try adjoin(name)
      return .group([])
    case .defn(let definition, _, let visibility, _, _):
      let name = try adjoin(definition.name)
      if case .visible = visibility {
        return format("; usable definition %s suppressed@.", name)
      }
      return .group([])
    case .fact(let expression, let visibility, _, _):
      let count = String(context.stack.count)
      var visible = false
      if case .visible = visibility { visible = true }
      var printedFact: Doc?
      var unsupported: TlaUnsupportedError?
      if visible {
        switch try printFact(context, { try printExpr(expression) }) {
        case .printed(let doc): printedFact = doc
        case .unsupported(let error): unsupported = error
        }
      }
      _ = bump()
      if let unsupported {
        return format("; omitted temporal assumption : %s @.", unsupported.message)
      }
      if let printedFact {
        return try format("$hyp \"v'%s\" %a@\n", count, printedFact)
      }
      return .group([])
    }
  }
}

func encodeZenon(_ id: Int, _ sequent: Sequent) throws -> String {
  try ZenonEncoder().encode(id, sequent)
}
