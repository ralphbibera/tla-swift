private func isabelleCook(_ name: String) throws -> String {
  "is" + (try pickle(name))
}

private let isabelleAtoms: [ObligationBuiltin: String] = [
  .true: "TRUE", .false: "FALSE", .string: "STRING", .boolean: "BOOLEAN", .nat: "Nat",
  .int: "Int", .real: try! isabelleCook("Real"), .infinity: try! isabelleCook("Infinity"), .any: "Any",
]

private let isabelleUnary: [ObligationBuiltin: String] = [
  .neg: "~", .domain: "DOMAIN", .subset: "SUBSET", .union: "UNION",
]

private let isabelleBinary: [ObligationBuiltin: String] = [
  .implies: "\\<Rightarrow>", .equiv: "\\<Leftrightarrow>", .conj: "\\<and>",
  .disj: "\\<or>", .eq: "=", .neq: "\\<noteq>", .subseteq: "\\<subseteq>", .mem: "\\<in>",
  .notmem: "\\<notin>", .setminus: "\\\\", .cap: "\\<inter>", .cup: "\\<union>",
  .oneArg: ":>", .extend: "@@",
]

private let isabelleNonfix: [ObligationBuiltin: (String, Int)] = [
  .plus: ("addint", 2), .minus: ("subint", 2), .uminus: ("minus", 1), .times: ("mult", 2),
  .ratio: (try! isabelleCook("/"), 2), .quotient: (try! isabelleCook("\\div"), 2),
  .remainder: (try! isabelleCook("%"), 2), .exp: (try! isabelleCook("^"), 2),
  .lteq: ("leq", 2), .lt: ("less", 2), .gteq: ("geq", 2), .gt: ("greater", 2),
  .range: ("intvl", 2), .seq: ("Seq", 1), .len: ("Len", 1), .bseq: ("BSeq", 1),
  .cat: (try! isabelleCook("\\circ"), 2), .append: ("Append", 2), .head: ("Head", 1),
  .tail: ("Tail", 1), .subseq: ("SubSeq", 3), .selectSeq: ("SelectSeq", 2),
  .print: ("Print", 2), .printT: ("PrintT", 1), .assert: ("Assert", 2),
  .javaTime: ("JavaTime", 0), .tlcGet: ("TLCGet", 1), .tlcSet: ("TLCSet", 2),
  .permutations: ("Permutations", 1), .sortSeq: ("SortSeq", 2),
  .randomElement: ("RandomElement", 1), .toString: ("ToString", 1),
]

private let isabelleDeclared: [(String, Int)] = [
  ("Real", 0), ("/", 2), ("\\div", 2), ("%", 2), ("..", 2), ("Infinity", 0), ("[]", 1),
  ("<>", 1),
]

private let isabelleHeader: String = {
  var lines = ["consts"]
  for declared in isabelleDeclared {
    let name = "is" + ((try? pickle(declared.0)) ?? declared.0)
    let type = declared.1 == 0 ? "c" : "\"[" + Array(repeating: "c", count: declared.1)
      .joined(separator: ",") + "] => c\""
    lines.append("  \"\(name)\" :: \(type)")
  }
  lines.append("")
  return lines.joined(separator: "\n")
}()

private func isabelleSuccessors(_ integer: String) throws -> String {
  let count = try getSuccessorCount(integer)
  return String(repeating: "succ[", count: count) + "0" + String(repeating: "]", count: count)
}

private func isabellePrintCharacter(_ character: Character) throws -> String {
  let code = Int(character.unicodeScalars.first?.value ?? 0)
  return "char(\(try isabelleSuccessors(String(code >> 4))), \(try isabelleSuccessors(String(code & 15))))"
}

private func isabellePrintString(_ value: String) throws -> String {
  let characters = value.replacingOccurrences(of: "\\\"", with: "\"")
  if characters.contains("''") || characters.hasSuffix("'") || characters.contains("\\") {
    var items: [String] = []
    for character in characters { items.append(try isabellePrintCharacter(character)) }
    return "\\<langle>" + items.joined(separator: ", ") + "\\<rangle>"
  }
  return "''\(value)''"
}

private func isabelleGetTheoryHeader(_ name: String, _ isVerbose: Bool) -> [String] {
  var lines = [
    "(* automatically generated -- do not edit manually *)",
    "theory \(name) imports Constant Zenon begin",
  ]
  if isVerbose {
    lines.append("ML_command \\<open> writeln (\"*** TLAPS PARSED\\n\"); \\<close>")
  }
  lines.append(isabelleHeader)
  return lines
}

struct IsabelleLemma {
  let text: String
  let isAssumed: Bool
  let failure: TlaProverError?
}

struct IsabelleProof {
  let id: Int
  let sequent: Sequent
  let proof: String
}

private final class IsabelleLemmaPrinter {
  let context = ObligationContext()
  var lines: [String] = []
  let sequent: Sequent

  init(_ sequent: Sequent) { self.sequent = sequent }

  func adjoin(_ name: String) throws -> String { pushName(context, try pickle(name)) }
  func bump() -> String { pushName(context, "") }

  func withBound(_ name: String, _ print: (String) throws -> String) throws -> String {
    let printed = try print(try adjoin(name))
    popNames(context, 1)
    return printed
  }

  func printExpr(_ expression: Expr) throws -> String {
    "(\(try formatExpr(expression)))"
  }

  func printDelimited(_ args: [Expr]) throws -> String {
    var values: [String] = []
    for arg in args { values.append(try printExpr(arg)) }
    return values.joined(separator: ", ")
  }

  func printNonfix(_ name: String, _ args: [Expr]) throws -> String {
    "(\(name) (\(try printDelimited(args))))"
  }

  func printInternal(_ builtin: ObligationBuiltin, _ args: [Expr]) throws -> String {
    if let atom = isabelleAtoms[builtin], args.isEmpty { return atom }
    if let unary = isabelleUnary[builtin], args.count == 1 {
      return "(\(unary) \(try printExpr(args[0])))"
    }
    if let binary = isabelleBinary[builtin], args.count == 2 {
      return "(\(try printExpr(args[0])) \(binary) \(try printExpr(args[1])))"
    }
    if let operation = isabelleNonfix[builtin], operation.1 == args.count {
      return try printNonfix(operation.0, args)
    }
    if builtin == .unprimable, args.count == 1 { return try printExpr(args[0]) }
    if builtin == .irregular, args.count == 1 { throw TlaUnsupportedError("Irregular") }
    throw getUnprintableError(builtin, args.count, "Backend.Isabelle.pp_apply")
  }

  func printApply(_ operatorExpr: Expr, _ args: [Expr]) throws -> String {
    switch operatorExpr.kind {
    case .ix(let index):
      let name = getBoundName(context, index)
      guard index > 0, let name else { throw TlapmBugError() }
      return args.isEmpty ? name : try printNonfix(name, args)
    case .opaque(let opaqueName):
      let name = try pickle(opaqueName)
      return args.isEmpty ? "(\(name) :: c)" : "(\(name) (\(try printDelimited(args))) :: c)"
    case .internal(let builtin):
      return try printInternal(builtin, args)
    case .lambda(let params, let body):
      var names = ""
      for param in params { names += "\(try adjoin(param.name)) " }
      let printed = "\\<lambda> \(names). \(try printExpr(body))"
      popNames(context, params.count)
      return printed
    default:
      throw TlapmBugError()
    }
  }

  func printQuant(_ quantifier: String, _ bounds: [ObligationBound], _ body: Expr) throws -> String {
    if bounds.isEmpty { return try formatExpr(body) }
    let split = try splitFirstBound(quantifier, bounds, body)
    let symbol = quantifier == "Forall" ? "\\<forall>" : "\\<exists>"
    switch split.first.domain {
    case .noDomain:
      return try withBound(split.first.name) { name in
        "\(symbol)\(name) : \(try printExpr(split.inner))"
      }
    case .domain(let expression):
      let domain = try printExpr(expression)
      return try withBound(split.first.name) { name in
        "\(symbol) \(name) \\<in> \(domain) : \(try printExpr(split.inner))"
      }
    case .ditto:
      throw TlapmBugError()
    }
  }

  func printNestedSequent(_ inner: Sequent) throws -> String {
    if inner.context.isEmpty { return try printExpr(inner.active) }
    let hyp = inner.context[0]
    let rest = Sequent(context: Array(inner.context.dropFirst()), active: inner.active)
    func printRest() throws -> String { try printNestedSequent(rest) }
    switch hyp.kind {
    case .flex(let name):
      return try withBound(name) { printed in
        "(\\<And> \(printed) \(printed)'.\(try printRest()))"
      }
    case .fresh(let name, let shape, _, let domain, let domainVisibility):
      var visible = false
      if case .visible = domainVisibility { visible = true }
      if let domain, visible {
        let printedDomain = try printExpr(domain)
        return try withBound(name) { printed in
          "(\\<And> \(printed) :: c. \(printed) \\<in> \(printedDomain) \\<Longrightarrow> \(try printRest()))"
        }
      }
      let shapeText = String(repeating: "c => ", count: shape) + "c"
      return try withBound(name) { printed in
        "(\\<And> \(printed) :: \(shapeText). \(try printRest()))"
      }
    case .fact(let expression, let visibility, _, _):
      var visible = false
      if case .visible = visibility { visible = true }
      let fact: String? = visible ? try printExpr(expression) : nil
      _ = bump()
      let printed: String
      if let fact {
        printed = "(\(fact) \\<Longrightarrow> \(try printRest()))"
      } else {
        printed = try printRest()
      }
      popNames(context, 1)
      return printed
    case .defn:
      throw TlaUnsupportedError("Inner definition")
    }
  }

  func formatExpr(_ expression: Expr) throws -> String {
    switch expression.kind {
    case .ix, .internal, .opaque, .lambda:
      return try printApply(expression, [])
    case .apply(let operatorExpr, let args):
      return try printApply(operatorExpr, args)
    case .bang:
      throw TlaProverError("Backend.Isabelle.module")
    case .sequent(let inner):
      return try printNestedSequent(inner)
    case .with(let inner, _), .parens(let inner, _):
      return try formatExpr(inner)
    case .letExpr:
      throw TlaUnsupportedError("LET")
    case .list(let bullet, let items):
      var isRefs = false
      var isOr = false
      switch bullet {
      case .refs: isRefs = true
      case .or: isOr = true; isRefs = false
      case .and: isRefs = false
      }
      if isRefs && items.isEmpty { return "TRUE" }
      if isRefs && items.count == 1 { return try formatExpr(items[0]) }
      var printed: [String] = []
      for item in items { printed.append(try printExpr(item)) }
      return printed.joined(separator: isOr ? " | " : " & ")
    case .ifExpr(let condition, let consequent, let alternative):
      return "cond(\(try printExpr(condition)), \(try printExpr(consequent)), \(try printExpr(alternative)))"
    case .quant(let quantifier, let bounds, let body):
      let isForall: Bool
      switch quantifier {
      case .forall: isForall = true
      case .exists: isForall = false
      }
      return try printQuant(isForall ? "Forall" : "Exists", bounds, body)
    case .tquant(let quantifier, _, _):
      let isForall: Bool
      switch quantifier {
      case .forall: isForall = true
      case .exists: isForall = false
      }
      throw TlaUnsupportedError(isForall ? "\\\\AA" : "\\\\EE")
    case .choose(let name, let domain, let body):
      if let domain {
        let printedDomain = try printExpr(domain)
        return try withBound(name) { bound in
          "bChoose(\(printedDomain), %\(bound). \(try printExpr(body)))"
        }
      }
      return try withBound(name) { bound in
        "Choice(%\(bound). \(try printExpr(body)))"
      }
    case .setSt(let name, let domain, let body):
      let printedDomain = try printExpr(domain)
      return try withBound(name) { bound in
        "subsetOf(\(printedDomain), %\(bound). \(try printExpr(body)))"
      }
    case .setOf(let element, let bounds):
      if bounds.isEmpty { throw TlapmBugError() }
      let bound = bounds[0]
      guard bounds.count == 1, case .domain(let domainExpr) = bound.domain else {
        throw TlaUnsupportedError("SetOf (multiple declared constants)")
      }
      let domain = try printExpr(domainExpr)
      return try withBound(bound.name) { name in
        "setOfAll(\(domain), %\(name). \(try printExpr(element)))"
      }
    case .setEnum(let elements):
      return "{\(try printDelimited(elements))}"
    case .fcn(let bounds, let body):
      let bound = bounds[0]
      guard bounds.count == 1 else {
        throw TlaUnsupportedError("function (multiple declared constants)")
      }
      if case .ditto = bound.domain { throw TlapmBugError() }
      let domain: String?
      if case .domain(let expression) = bound.domain { domain = try printExpr(expression) } else {
        domain = nil
      }
      return try withBound(bound.name) { name in
        let printed = domain == nil ? name : " \(name) \\<in> \(domain!) "
        return "[\(printed) \\<mapsto> \(try printExpr(body))]"
      }
    case .fcnApp(let function, let args):
      let printedFunction = try printExpr(function)
      if args.count == 1 {
        return "fapply (\(printedFunction), \(try printExpr(args[0])))"
      }
      return "fapply (\(printedFunction), <<\(try printDelimited(args))>>)"
    case .arrow(let domain, let range):
      return "[\(try printExpr(domain)) \\<rightarrow> \(try printExpr(range))]"
    case .rect(let fields):
      return "[" + (try fields.map { field in
        "''\(field.name)'' : \(try printExpr(field.value))"
      }.joined(separator: ", ")) + "]"
    case .record(let fields):
      return "(" + (try fields.map { field in
        "(''\(field.name)'' :> \(try printExpr(field.value)))"
      }.joined(separator: " @@ ")) + ")"
    case .except(let function, let specs):
      var printedSpecs: [String] = []
      for spec in specs {
        var trail = ""
        for point in spec.trail {
          switch point {
          case .dot(let field): trail += "[''\(field)'']"
          case .apply(let expression): trail += "[\(try printExpr(expression))]"
          }
        }
        printedSpecs.append("!\(trail) = \(try printExpr(spec.value))")
      }
      return "[\(try printExpr(function)) EXCEPT \(printedSpecs.joined(separator: ", "))]"
    case .dot(let inner, let field):
      return "fapply (\(try printExpr(inner)), (''\(field)''))"
    case .tuple(let elements):
      return "<<\(try printDelimited(elements))>>"
    case .product(let factors):
      if factors.count == 2 {
        return "(\(try printExpr(factors[0])) \\<times> \(try printExpr(factors[1])))"
      }
      return "Product(\\<langle>\(try printDelimited(factors))\\<rangle>)"
    case .sub(let modal, let action, let subscriptExpr):
      return try substitutionName(modal, "sub", action, subscriptExpr)
    case .tsub(let modal, let action, let subscriptExpr):
      return try substitutionName(modal, "tsub", action, subscriptExpr)
    case .fair(let fairness, let subscriptExpr, let action):
      let isWeak: Bool
      if case .weak = fairness { isWeak = true } else { isWeak = false }
      let name = try isabelleCook(isWeak ? "a'wf" : "a'sf")
      return "\(name)(\(try printExpr(subscriptExpr)),\(try printExpr(action)))"
    case .caseExpr(let arms, let other):
      let conditions = try printDelimited(arms.map { $0.condition })
      let bodies = try printDelimited(arms.map { $0.body })
      if let other {
        return "CaseOther(<<\(conditions)>>,<<\(bodies)>>,\(try printExpr(other)))"
      }
      return "Case(<<\(conditions)>>,<<\(bodies)>>)"
    case .string(let value):
      return try isabellePrintString(value)
    case .num(let integer, let fraction):
      if !fraction.isEmpty { throw TlaUnsupportedError("real constants") }
      return "(\(try isabelleSuccessors(integer)))"
    case .at:
      throw TlapmBugError()
    }
  }

  private func substitutionName(
    _ modal: ObligationModal, _ suffix: String, _ action: Expr, _ subscriptExpr: Expr
  ) throws -> String {
    let name: String
    if case .box = modal {
      name = try isabelleCook("a'box'\(suffix)")
    } else {
      name = "a'dia'\(suffix)"
    }
    return "\(name)(\(try printExpr(action)),\(try printExpr(subscriptExpr)))"
  }

  func printSequent(_ inner: Sequent) throws {
    for hyp in inner.context {
      switch hyp.kind {
      case .flex(let name):
        let boundName = try adjoin(name)
        lines.append("fixes \(boundName) \(boundName)'")
      case .fresh(let name, _, _, let domain, let domainVisibility):
        var visible = false
        if case .visible = domainVisibility { visible = true }
        let printedDomain: String?
        if let domain, visible { printedDomain = try printExpr(domain) } else {
          printedDomain = nil
        }
        let boundName = try adjoin(name)
        lines.append("fixes \(boundName)")
        if let printedDomain {
          lines.append("assumes \(boundName)_in : \"(\(boundName) \\<in> \(printedDomain))\"")
        }
      case .fact(let expression, let visibility, _, _):
        let count = context.stack.count
        var visible = false
        if case .visible = visibility { visible = true }
        var fact: String?
        var unsupported: TlaUnsupportedError?
        if visible {
          switch try printFact(context, { try printExpr(expression) }) {
          case .printed(let text): fact = text
          case .unsupported(let error): unsupported = error
          }
        }
        _ = bump()
        if let unsupported {
          lines.append("(* omitted temporal assumption : \(unsupported.message) *)")
        } else if let fact {
          lines.append("assumes v'\(count): \"\(fact)\"")
        }
      case .defn(let definition, _, _, _, _):
        if case .bpragma = definition.kind {
          lines.append("")
          return
        }
        lines.append("(* usable definition \(definition.name) suppressed *)")
        _ = try adjoin(definition.name)
      }
    }
    lines.append("shows \"\(try printExpr(inner.active))\"")
  }

  func run() throws -> IsabelleLemma {
    var failure: TlaProverError?
    do {
      try printSequent(sequent)
    } catch let error as TlaProverError {
      failure = error
    } catch let error as TlaUnsupportedError {
      failure = TlaProverError("isabelle : unsupported operator \(error.message)")
    }
    let isAssumed = lines.contains { $0.hasPrefix("assumes ") }
    return IsabelleLemma(text: lines.joined(separator: "\n"), isAssumed: isAssumed, failure: failure)
  }
}

func printLemma(_ sequent: Sequent) throws -> IsabelleLemma {
  try IsabelleLemmaPrinter(sequent).run()
}

struct ObligationSource {
  let location: String
  let fingerprint: String
}

func encodeIsabelle(
  _ id: Int, _ sequent: Sequent, _ tactic: String, _ name: String, _ source: ObligationSource,
  _ write: (String) -> Void
) throws {
  let lemma = try printLemma(sequent)
  write(
    (isabelleGetTheoryHeader(name, false) + [
      "(* Generated from \(source.location) *)",
      "lemma ob'\(id): (* \(source.fingerprint) *)",
      lemma.text,
    ]).joined(separator: "\n"))
  if let failure = lemma.failure { throw failure }
  write(
    [
      "(is \"PROP ?ob'\(id)\")",
      "proof -",
      "show \"PROP ?ob'\(id)\"",
      "\(lemma.isAssumed ? "using assms " : "")by \(tactic)",
      "qed",
      "end",
      "",
    ].joined(separator: "\n"))
}

func encodeIsabelleTheory(_ name: String, _ proofs: [IsabelleProof]) throws -> String {
  var parts: [String] = [isabelleGetTheoryHeader(name, true).joined(separator: "\n") + "\n"]
  for proof in proofs {
    let lemma = try printLemma(proof.sequent)
    if lemma.failure != nil { continue }
    parts.append(
      [
        "lemma ob'\(proof.id):",
        "\(lemma.text)(is \"PROP ?ob'\(proof.id)\")",
        "proof -",
        "ML_command \\<open> writeln \"*** TLAPS ENTER \(proof.id)\"; \\<close>",
        "show \"PROP ?ob'\(proof.id)\"",
        "\(proof.proof)ML_command \\<open> writeln \"*** TLAPS EXIT \(proof.id)\"; \\<close> qed\n",
      ].joined(separator: "\n"))
  }
  parts.append("end\n")
  return parts.joined()
}
