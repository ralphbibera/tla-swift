/// tla-ts src/prover/zenon/encode.ts

private let zenonSpace: Doc = format("@ ")

private let zenonAtoms: [ProofBuiltin: String] = [
  .true: "T.",
  .false: "F.",
  .string: "TLA.STRING",
  .boolean: "(TLA.set T. F.)",
  .nat: "arith.N",
  .int: "arith.Z",
  .real: "arith.R",
  .infinity: "arith.Infinity",
  .any: "TLA.Any",
]

private let zenonOperators: [ProofBuiltin: (name: String, arity: Int)] = [
  .implies: ("=>", 2),
  .equiv: ("<=>", 2),
  .conj: ("/\\", 2),
  .disj: ("\\/", 2),
  .neg: ("-.", 1),
  .eq: ("=", 2),
  .domain: ("TLA.DOMAIN", 1),
  .subset: ("TLA.SUBSET", 1),
  .union: ("TLA.UNION", 1),
  .subseteq: ("TLA.subseteq", 2),
  .mem: ("TLA.in", 2),
  .setminus: ("TLA.setminus", 2),
  .cap: ("TLA.cap", 2),
  .cup: ("TLA.cup", 2),
  .plus: ("arith.add", 2),
  .uminus: ("arith.minus", 1),
  .times: ("arith.mul", 2),
  .ratio: ("arith.div", 2),
  .quotient: ("arith.euclidiv", 2),
  .remainder: ("arith.mod", 2),
  .exp: ("arith.power", 2),
  .lteq: ("arith.le", 2),
  .lt: ("arith.lt", 2),
  .range: ("arith.intrange", 2),
  .seq: ("TLA.Seq", 1),
  .len: ("TLA.Len", 1),
  .bSeq: ("TLA.BSeq", 1),
  .cat: ("TLA.concat", 2),
  .append: ("TLA.Append", 2),
  .head: ("TLA.Head", 1),
  .tail: ("TLA.Tail", 1),
  .subSeq: ("TLA.SubSeq", 3),
  .selectSeq: ("TLA.SelectSeq", 2),
  .oneArg: ("TLA.oneArg", 2),
  .extend: ("TLA.extend", 2),
  .print: ("TLA.Print", 2),
  .printT: ("TLA.PrintT", 1),
  .assert: ("TLA.Assert", 2),
  .javaTime: ("TLA.JavaTime", 0),
  .tlcGet: ("TLA.TLCGet", 1),
  .tlcSet: ("TLA.TLCSet", 2),
  .permutations: ("TLA.Permutations", 1),
  .sortSeq: ("TLA.SortSeq", 2),
  .randomElement: ("TLA.RandomElement", 1),
  .toString: ("TLA.ToString", 1),
]

private func zenonGetSuccessors(_ integer: String) throws -> String {
  let count = try getSuccessorCount(integer)
  let prefix = count > 0 ? String(repeating: "(TLA.fapply TLA.Succ ", count: count) : ""
  let suffix = count > 0 ? String(repeating: ")", count: count) : ""
  return "\(prefix)0\(suffix)"
}

private final class ZenonEncoder {
  let context = obligationPrinterCreateContext()

  func adjoin(_ name: String) throws -> String {
    pushName(context, try pickle(name))
  }

  func bump() {
    _ = pushName(context, "")
  }

  func delimited(_ args: [Expr]) throws -> Doc {
    try formatDelimited(args, printExpr, zenonSpace)
  }

  func nonatomic(_ name: String, _ args: [Expr]) throws -> Doc {
    format("(%s %a)", name, try delimited(args))
  }

  func printBinder(_ name: String, _ before: Doc, _ body: Expr) throws -> Doc {
    let bound = try adjoin(name)
    let doc = format("%a((%s) %a))", before, bound, try printExpr(body))
    popNames(context, 1)
    return doc
  }

  func printBoundedChoose(_ name: String, _ domain: Expr, _ body: Expr) throws -> Doc {
    let printedDomain = try printExpr(domain)
    let bound = try adjoin(name)
    let doc = format(
      "(t. ((%s) (/\\ (TLA.in %s %a) %a)))", bound, bound, printedDomain, try printExpr(body))
    popNames(context, 1)
    return doc
  }

  func printInternal(_ builtin: ProofBuiltin, _ args: [Expr]) throws -> Doc {
    if args.isEmpty, let atom = zenonAtoms[builtin] { return text(atom) }
    if let op = zenonOperators[builtin], op.arity == args.count {
      return try nonatomic(op.name, args)
    }
    if args.count == 2 {
      switch builtin {
      case .neq:
        return format("(-. %a)", try nonatomic("=", args))
      case .notmem:
        return format("(-. %a)", try nonatomic("TLA.in", args))
      case .minus:
        let negArg = Expr(
          .apply(
            operator: Expr(.internal(.uminus), ExprProps(location: args[1].location)),
            args: [args[1]]),
          ExprProps(location: args[1].location))
        return try nonatomic("arith.add", [args[0], negArg])
      case .gteq:
        return try nonatomic("arith.le", Array(args.reversed()))
      case .gt:
        return try nonatomic("arith.lt", Array(args.reversed()))
      default:
        break
      }
    }
    if builtin == .unprimable && args.count == 1 { return try printExpr(args[0]) }
    throw getUnprintableError(builtin, args.count, "Backend.Zenon.fmt_apply")
  }

  func printApply(_ op: Expr, _ args: [Expr]) throws -> Doc {
    switch op.core {
    case .ix(let index):
      guard index > 0, let name = getBoundName(context, index) else { throw TlapmBugError() }
      return args.isEmpty ? text(name) : try nonatomic(name, args)
    case .opaque(let rawName):
      let name = try pickle(rawName)
      return args.isEmpty ? text(name) : try nonatomic(name, args)
    case .internal(let builtin):
      return try printInternal(builtin, args)
    case .lambda(let params, let body):
      var names: Doc = []
      for param in params {
        names.append(.doc(format("%s ", try adjoin(param.name))))
      }
      let doc = format("((%a) %a)", names, try printExpr(body))
      popNames(context, params.count)
      return doc
    default:
      throw TlapmBugError()
    }
  }

  func printQuant(_ quantifier: ProofQuantifier, _ bounds: [ProofBound], _ body: Expr) throws -> Doc
  {
    if bounds.isEmpty { return try printExpr(body) }
    let split = try splitFirstBound(quantifier, bounds, body)
    let isForall = quantifier == .forall
    switch split.first.domain {
    case .noDomain:
      return try printBinder(split.first.name, text(isForall ? "(A. " : "(E. "), split.inner)
    case .domain(let domainExpr):
      let domain = try printExpr(domainExpr)
      return try printBinder(
        split.first.name, format("(%s %a ", isForall ? "TLA.bAll" : "TLA.bEx", domain), split.inner)
    case .ditto:
      throw TlapmBugError()
    }
  }

  func printOneBound(_ name: String, _ bounds: [ProofBound], _ body: Expr, _ what: String) throws
    -> Doc
  {
    guard bounds.count == 1, let bound = bounds.first else {
      throw TlaUnsupportedError("\(what) (multiple declared constants)")
    }
    guard case .domain(let domainExpr) = bound.domain else { throw TlapmBugError() }
    return try printBinder(
      bound.name, format("(%s %a ", name, try printExpr(domainExpr)), body)
  }

  func printNestedSequent(_ innerSequent: Sequent) throws -> Doc {
    guard let hyp = innerSequent.context.first else { return try printExpr(innerSequent.active) }
    func printRest() throws -> Doc {
      try printNestedSequent(
        Sequent(context: Array(innerSequent.context.dropFirst()), active: innerSequent.active))
    }
    switch hyp.core {
    case .fact(let factHyp):
      let fact = factHyp.visibility == .visible ? try printExpr(factHyp.expression) : nil
      bump()
      let doc = fact != nil ? format("(=> %a %a)", fact!, try printRest()) : try printRest()
      popNames(context, 1)
      return doc
    case .defn:
      throw TlapmBugError()
    case .flex(let flexName):
      let name = try adjoin(flexName)
      let doc = format("(A. ((%s) (A. ((%s') %a))))", name, name, try printRest())
      popNames(context, 1)
      return doc
    case .fresh(let fresh):
      let domain: Doc?
      if let domainExpr = fresh.domain, fresh.domainVisibility == .visible {
        domain = try printExpr(domainExpr)
      } else {
        domain = nil
      }
      let name = try adjoin(fresh.name)
      let doc =
        domain != nil
        ? format("(TLA.bAll %a ((%s) %a))", domain!, name, try printRest())
        : format("(A. ((%s) %a))", name, try printRest())
      popNames(context, 1)
      return doc
    }
  }

  func printExpr(_ expression: Expr) throws -> Doc {
    switch expression.core {
    case .ix, .internal, .opaque, .lambda:
      return try printApply(expression, [])
    case .apply(let op, let args):
      return try printApply(op, args)
    case .sequent(let inner):
      return try printNestedSequent(inner)
    case .with(let inner, _), .parens(let inner, _):
      return try printExpr(inner)
    case .ifThenElse(let condition, let consequent, let alternative):
      return format(
        "(TLA.cond %a %a %a)",
        try printExpr(condition), try printExpr(consequent), try printExpr(alternative))
    case .list(let bullet, let items):
      if bullet == .refs && items.isEmpty { throw TlapmBugError() }
      if bullet == .refs && items.count == 1 { return try printExpr(items[0]) }
      return format("(%s %a)", bullet == .or ? "\\/" : "/\\", try delimited(items))
    case .quant(let quantifier, let bounds, let body):
      return try printQuant(quantifier, bounds, body)
    case .tquant:
      throw TlaUnsupportedError("\\AA or \\EE")
    case .choose(let name, let domain, let body):
      // Deviation from tlapm: its name for a bounded CHOOSE is TLA.bChoice or TLA.bChoose by version, and Zenon knows one of them, so this writes what both stand for.
      if let domain { return try printBoundedChoose(name, domain, body) }
      return try printBinder(name, text("(t. "), body)
    case .setSt(let name, let domain, let body):
      return try printBinder(name, format("(TLA.subsetOf %a ", try printExpr(domain)), body)
    case .setOf(let element, let bounds):
      return try printOneBound("TLA.setOfAll", bounds, element, "Setof")
    case .fcn(let bounds, let body):
      return try printOneBound("TLA.Fcn", bounds, body, "Fcn")
    case .setEnum(let elements):
      if elements.isEmpty { return text("TLA.emptyset") }
      var doc: Doc = [.doc(text("(TLA.set"))]
      for element in elements {
        doc.append(.doc(format(" %a", try printExpr(element))))
      }
      doc.append(.doc(text(")")))
      return doc
    case .fcnApp(let function, let args):
      let printedFunction = try printExpr(function)
      return args.count == 1
        ? format("(TLA.fapply %a %a)", printedFunction, try printExpr(args[0]))
        : format("(TLA.fapply %a (TLA.tuple %a))", printedFunction, try delimited(args))
    case .arrow(let domain, let range):
      return format("(TLA.FuncSet %a %a)", try printExpr(domain), try printExpr(range))
    case .rect(let fields):
      var doc: Doc = [.doc(text("(TLA.recordset"))]
      for field in fields {
        doc.append(.doc(format(" \"%s\" %a", field.name, try printExpr(field.value))))
      }
      doc.append(.doc(text(")")))
      return doc
    case .record(let fields):
      var doc: Doc = [.doc(text("(TLA.record"))]
      for field in fields {
        doc.append(.doc(format(" \"%s\" %a", field.name, try printExpr(field.value))))
      }
      doc.append(.doc(text(")")))
      return doc
    case .except(let function, let specs):
      guard specs.count == 1, let spec = specs.first, spec.trail.count == 1 else {
        throw TlaUnsupportedError("complex EXCEPT")
      }
      let point = spec.trail[0]
      let argument: Doc
      switch point {
      case .dot(let field): argument = text("\"\(field)\"")
      case .apply(let inner): argument = try printExpr(inner)
      }
      return format(
        "(TLA.except %a %a %a)", try printExpr(function), argument, try printExpr(spec.value))
    case .dot(let inner, let field):
      return format("(TLA.fapply %a \"%s\")", try printExpr(inner), field)
    case .tuple(let elements):
      return format("(TLA.tuple %a)", try delimited(elements))
    case .product(let factors):
      return factors.count == 2
        ? format("(TLA.prod %a %a)", try printExpr(factors[0]), try printExpr(factors[1]))
        : format("(TLA.Product (TLA.tuple %a))", try delimited(factors))
    case .sub:
      throw TlaUnsupportedError("Sub")
    case .tsub:
      throw TlaUnsupportedError("Tsub")
    case .fair:
      throw TlaUnsupportedError("Fair")
    case .caseOf(let arms, let other):
      let printedArms = try formatDelimited(
        arms,
        { arm in format("%a %a", try self.printExpr(arm.condition), try self.printExpr(arm.body)) },
        zenonSpace)
      if let other {
        return format("(TLA.CASE %a %a)@]", printedArms, try printExpr(other))
      }
      return format("(TLA.CASE %a )", printedArms)
    case .string(let value):
      return format("\"%s\"", value)
    case .num(let integer, let fraction):
      if !fraction.isEmpty { throw TlaUnsupportedError("Real number constants") }
      return text(try zenonGetSuccessors(integer))
    case .bang, .letIn, .at:
      throw TlapmBugError()
    }
  }

  func printHyp(_ hyp: Hyp) throws -> Doc {
    switch hyp.core {
    case .fresh(let fresh):
      let domain: Doc?
      if let domainExpr = fresh.domain, fresh.domainVisibility == .visible {
        domain = try printExpr(domainExpr)
      } else {
        domain = nil
      }
      let name = try adjoin(fresh.name)
      guard let domain else { return [] }
      return format("$hyp \"%s_in\" (TLA.in %s %a)@\n", name, name, domain)
    case .flex(let name):
      _ = try adjoin(name)
      return []
    case .defn(let defnHyp):
      let name = try adjoin(defnHyp.definition.name)
      return defnHyp.visibility == .visible
        ? format("; usable definition %s suppressed@.", name)
        : []
    case .fact(let factHyp):
      let count = String(context.stack.count)
      let fact: Result<Doc, TlaUnsupportedError>?
      if factHyp.visibility == .visible {
        fact = try printFact(context) { try self.printExpr(factHyp.expression) }
      } else {
        fact = nil
      }
      bump()
      switch fact {
      case .failure(let error):
        return format("; omitted temporal assumption : %s @.", try error.message)
      case .success(let doc):
        return format("$hyp \"v'%s\" %a@\n", count, doc)
      case nil:
        return []
      }
    }
  }
}

func encodeZenon(_ id: Int, _ sequent: Sequent) throws -> String {
  let encoder = ZenonEncoder()
  var doc: Doc = []
  do {
    for hyp in sequent.context {
      doc.append(.doc(try encoder.printHyp(hyp)))
    }
    doc.append(.doc(format("$goal %a", try encoder.printExpr(sequent.active))))
  } catch let error as TlaUnsupportedError {
    throw TlaProverError("Zenon: unsupported operator \(try error.message)")
  }
  return renderDoc([.doc(format(";; obligation #%s@\n", String(id))), .doc(doc)])
}
