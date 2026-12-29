/// tla-ts src/prover/isabelle/encode.ts

private func cook(_ name: String) throws -> String {
  "is\(try pickle(name))"
}

private let isabelleAtoms: [ProofBuiltin: String] = [
  .true: "TRUE",
  .false: "FALSE",
  .string: "STRING",
  .boolean: "BOOLEAN",
  .nat: "Nat",
  .int: "Int",
  .any: "Any",
]

private func getIsabelleAtom(_ builtin: ProofBuiltin) throws -> String? {
  if let atom = isabelleAtoms[builtin] { return atom }
  switch builtin {
  case .real: return try cook("Real")
  case .infinity: return try cook("Infinity")
  default: return nil
  }
}

private let isabelleUnary: [ProofBuiltin: String] = [
  .neg: "~",
  .domain: "DOMAIN",
  .subset: "SUBSET",
  .union: "UNION",
]

private let isabelleBinary: [ProofBuiltin: String] = [
  .implies: "\\<Rightarrow>",
  .equiv: "\\<Leftrightarrow>",
  .conj: "\\<and>",
  .disj: "\\<or>",
  .eq: "=",
  .neq: "\\<noteq>",
  .subseteq: "\\<subseteq>",
  .mem: "\\<in>",
  .notmem: "\\<notin>",
  .setminus: "\\\\",
  .cap: "\\<inter>",
  .cup: "\\<union>",
  .oneArg: ":>",
  .extend: "@@",
]

private let isabelleNonfixStatic: [ProofBuiltin: (name: String, arity: Int)] = [
  .plus: ("addint", 2),
  .minus: ("subint", 2),
  .uminus: ("minus", 1),
  .times: ("mult", 2),
  .lteq: ("leq", 2),
  .lt: ("less", 2),
  .gteq: ("geq", 2),
  .gt: ("greater", 2),
  .range: ("intvl", 2),
  .seq: ("Seq", 1),
  .len: ("Len", 1),
  .bSeq: ("BSeq", 1),
  .append: ("Append", 2),
  .head: ("Head", 1),
  .tail: ("Tail", 1),
  .subSeq: ("SubSeq", 3),
  .selectSeq: ("SelectSeq", 2),
  .print: ("Print", 2),
  .printT: ("PrintT", 1),
  .assert: ("Assert", 2),
  .javaTime: ("JavaTime", 0),
  .tlcGet: ("TLCGet", 1),
  .tlcSet: ("TLCSet", 2),
  .permutations: ("Permutations", 1),
  .sortSeq: ("SortSeq", 2),
  .randomElement: ("RandomElement", 1),
  .toString: ("ToString", 1),
]

private func getIsabelleNonfix(_ builtin: ProofBuiltin) throws -> (name: String, arity: Int)? {
  if let entry = isabelleNonfixStatic[builtin] { return entry }
  switch builtin {
  case .ratio: return (try cook("/"), 2)
  case .quotient: return (try cook("\\div"), 2)
  case .remainder: return (try cook("%"), 2)
  case .exp: return (try cook("^"), 2)
  case .cat: return (try cook("\\circ"), 2)
  default: return nil
  }
}

private let isabelleDeclared: [(name: String, arity: Int)] = [
  ("Real", 0),
  ("/", 2),
  ("\\div", 2),
  ("%", 2),
  ("..", 2),
  ("Infinity", 0),
  ("[]", 1),
  ("<>", 1),
]

private func getIsabelleConstsHeader() throws -> String {
  var lines = ["consts"]
  for declared in isabelleDeclared {
    let typeText =
      declared.arity == 0
      ? "c"
      : "\"[\(Array(repeating: "c", count: declared.arity).joined(separator: ","))] => c\""
    lines.append("  \"\(try cook(declared.name))\" :: \(typeText)")
  }
  lines.append("")
  return lines.joined(separator: "\n")
}

private func getSuccessors(_ integer: String) throws -> String {
  let count = try getSuccessorCount(integer)
  let prefix = count > 0 ? String(repeating: "succ[", count: count) : ""
  let suffix = count > 0 ? String(repeating: "]", count: count) : ""
  return "\(prefix)0\(suffix)"
}

private func printCharacter(_ code: UInt16) throws -> String {
  "char(\(try getSuccessors(String(code >> 4))), \(try getSuccessors(String(code & 15))))"
}

private func needsCharacterEncoding(_ units: [UInt16]) -> Bool {
  if units.last == 0x27 { return true }
  for index in units.indices {
    let unit = units[index]
    if unit == 0x5c { return true }
    if unit == 0x27 && index + 1 < units.count && units[index + 1] == 0x27 { return true }
  }
  return false
}

// Deviation from tlapm: it prints every string between '' and '', so a '' inside one ends it and the rest is read as a formula, and Isabelle rejects a backslash.
private func printString(_ value: String) throws -> String {
  let characters = value.replacingOccurrences(of: "\\\"", with: "\"")
  let units = Array(characters.utf16)
  if needsCharacterEncoding(units) {
    let encoded = try units.map(printCharacter).joined(separator: ", ")
    return "\\<langle>\(encoded)\\<rangle>"
  }
  return "''\(value)''"
}

private func getTheoryHeader(_ name: String, _ isVerbose: Bool) throws -> [String] {
  var lines = [
    "(* automatically generated -- do not edit manually *)",
    "theory \(name) imports Constant Zenon begin",
  ]
  if isVerbose {
    lines.append("ML_command \\<open> writeln (\"*** TLAPS PARSED\\n\"); \\<close>")
  }
  lines.append(try getIsabelleConstsHeader())
  return lines
}

private final class IsabelleLemmaPrinter {
  let context = obligationPrinterCreateContext()
  var lines: [String] = []

  func adjoin(_ name: String) throws -> String {
    pushName(context, try pickle(name))
  }

  func bump() {
    _ = pushName(context, "")
  }

  func withBound(_ name: String, _ print: (String) throws -> String) throws -> String {
    let printed = try print(try adjoin(name))
    popNames(context, 1)
    return printed
  }

  func printExpr(_ expression: Expr) throws -> String {
    "(\(try formatExpr(expression)))"
  }

  func printDelimited(_ args: [Expr]) throws -> String {
    try args.map(printExpr).joined(separator: ", ")
  }

  func printNonfix(_ name: String, _ args: [Expr]) throws -> String {
    "(\(name) (\(try printDelimited(args))))"
  }

  func printInternal(_ builtin: ProofBuiltin, _ args: [Expr]) throws -> String {
    if args.isEmpty, let atom = try getIsabelleAtom(builtin) { return atom }
    if args.count == 1, let unary = isabelleUnary[builtin] {
      return "(\(unary) \(try printExpr(args[0])))"
    }
    if args.count == 2, let binary = isabelleBinary[builtin] {
      return "(\(try printExpr(args[0])) \(binary) \(try printExpr(args[1])))"
    }
    if let op = try getIsabelleNonfix(builtin), op.arity == args.count {
      return try printNonfix(op.name, args)
    }
    if builtin == .unprimable && args.count == 1 { return try printExpr(args[0]) }
    if builtin == .irregular && args.count == 1 { throw TlaUnsupportedError("Irregular") }
    throw getUnprintableError(builtin, args.count, "Backend.Isabelle.pp_apply")
  }

  func printApply(_ op: Expr, _ args: [Expr]) throws -> String {
    switch op.core {
    case .ix(let index):
      guard index > 0, let name = getBoundName(context, index) else { throw TlapmBugError() }
      return args.isEmpty ? name : try printNonfix(name, args)
    case .opaque(let rawName):
      let name = try pickle(rawName)
      return args.isEmpty ? "(\(name) :: c)" : "(\(name) (\(try printDelimited(args))) :: c)"
    case .internal(let builtin):
      return try printInternal(builtin, args)
    // tlapm prints a lambda without the arguments it's applied to.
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

  func printQuant(_ quantifier: ProofQuantifier, _ bounds: [ProofBound], _ body: Expr) throws
    -> String
  {
    if bounds.isEmpty { return try formatExpr(body) }
    let split = try splitFirstBound(quantifier, bounds, body)
    let symbol = quantifier == .forall ? "\\<forall>" : "\\<exists>"
    switch split.first.domain {
    case .noDomain:
      return try withBound(split.first.name) { name in
        "\(symbol)\(name) : \(try self.printExpr(split.inner))"
      }
    case .domain(let domainExpr):
      let domain = try printExpr(domainExpr)
      return try withBound(split.first.name) { name in
        "\(symbol) \(name) \\<in> \(domain) : \(try self.printExpr(split.inner))"
      }
    case .ditto:
      throw TlapmBugError()
    }
  }

  func printNestedSequent(_ innerSequent: Sequent) throws -> String {
    guard let hyp = innerSequent.context.first else { return try printExpr(innerSequent.active) }
    func printRest() throws -> String {
      try printNestedSequent(
        Sequent(context: Array(innerSequent.context.dropFirst()), active: innerSequent.active))
    }
    switch hyp.core {
    case .flex(let flexName):
      return try withBound(flexName) { name in
        "(\\<And> \(name) \(name)'.\(try printRest()))"
      }
    case .fresh(let fresh):
      if let domainExpr = fresh.domain, fresh.domainVisibility == .visible {
        let domain = try printExpr(domainExpr)
        return try withBound(fresh.name) { name in
          "(\\<And> \(name) :: c. \(name) \\<in> \(domain) \\<Longrightarrow> \(try printRest()))"
        }
      }
      let shape = "\(String(repeating: "c => ", count: fresh.shape))c"
      return try withBound(fresh.name) { name in
        "(\\<And> \(name) :: \(shape). \(try printRest()))"
      }
    case .fact(let factHyp):
      let fact = factHyp.visibility == .visible ? try printExpr(factHyp.expression) : nil
      bump()
      let printed =
        fact != nil ? "(\(fact!) \\<Longrightarrow> \(try printRest()))" : try printRest()
      popNames(context, 1)
      return printed
    case .defn:
      throw TlaUnsupportedError("Inner definition")
    }
  }

  func formatExpr(_ expression: Expr) throws -> String {
    switch expression.core {
    case .ix, .internal, .opaque, .lambda:
      return try printApply(expression, [])
    case .apply(let op, let args):
      return try printApply(op, args)
    case .bang:
      throw TlaProverError("Backend.Isabelle.module")
    case .sequent(let inner):
      return try printNestedSequent(inner)
    case .with(let inner, _), .parens(let inner, _):
      return try formatExpr(inner)
    case .letIn:
      throw TlaUnsupportedError("LET")
    case .list(let bullet, let items):
      if bullet == .refs && items.isEmpty { return "TRUE" }
      if bullet == .refs && items.count == 1 { return try formatExpr(items[0]) }
      return try items.map(printExpr).joined(separator: bullet == .or ? " | " : " & ")
    case .ifThenElse(let condition, let consequent, let alternative):
      return
        "cond(\(try printExpr(condition)), \(try printExpr(consequent)), \(try printExpr(alternative)))"
    case .quant(let quantifier, let bounds, let body):
      return try printQuant(quantifier, bounds, body)
    case .tquant(let quantifier, _, _):
      throw TlaUnsupportedError(quantifier == .forall ? "\\\\AA" : "\\\\EE")
    case .choose(let name, let domainExpr, let body):
      guard let domainExpr else {
        return try withBound(name) { bound in
          "Choice(%\(bound). \(try self.printExpr(body)))"
        }
      }
      let domain = try printExpr(domainExpr)
      // Deviation from tlapm: it writes bChoice, which no theory of Isabelle/TLA+ defines.
      return try withBound(name) { bound in
        "bChoose(\(domain), %\(bound). \(try self.printExpr(body)))"
      }
    case .setSt(let name, let domainExpr, let body):
      let domain = try printExpr(domainExpr)
      return try withBound(name) { bound in
        "subsetOf(\(domain), %\(bound). \(try self.printExpr(body)))"
      }
    case .setOf(let element, let bounds):
      guard let bound = bounds.first else { throw TlapmBugError() }
      guard bounds.count == 1, case .domain(let domainExpr) = bound.domain else {
        throw TlaUnsupportedError("SetOf (multiple declared constants)")
      }
      let domain = try printExpr(domainExpr)
      return try withBound(bound.name) { name in
        "setOfAll(\(domain), %\(name). \(try self.printExpr(element)))"
      }
    case .setEnum(let elements):
      return "{\(try printDelimited(elements))}"
    case .fcn(let bounds, let body):
      guard bounds.count == 1, let bound = bounds.first else {
        throw TlaUnsupportedError("function (multiple declared constants)")
      }
      let domain: String?
      switch bound.domain {
      case .ditto: throw TlapmBugError()
      case .domain(let domainExpr): domain = try printExpr(domainExpr)
      case .noDomain: domain = nil
      }
      return try withBound(bound.name) { name in
        let printed = domain.map { " \(name) \\<in> \($0) " } ?? name
        return "[\(printed) \\<mapsto> \(try self.printExpr(body))]"
      }
    case .fcnApp(let function, let args):
      let printedFunction = try printExpr(function)
      return args.count == 1
        ? "fapply (\(printedFunction), \(try printExpr(args[0])))"
        : "fapply (\(printedFunction), <<\(try printDelimited(args))>>)"
    case .arrow(let domain, let range):
      return "[\(try printExpr(domain)) \\<rightarrow> \(try printExpr(range))]"
    case .rect(let fields):
      let printed = try fields.map { "''\($0.name)'' : \(try printExpr($0.value))" }.joined(
        separator: ", ")
      return "[\(printed)]"
    case .record(let fields):
      let printed = try fields.map { "(''\($0.name)'' :> \(try printExpr($0.value)))" }.joined(
        separator: " @@ ")
      return "(\(printed))"
    case .except(let function, let specs):
      let printedSpecs = try specs.map { spec -> String in
        let trail = try spec.trail.map { point -> String in
          switch point {
          case .dot(let field): return "[''\(field)'']"
          case .apply(let inner): return "[\(try printExpr(inner))]"
          }
        }.joined()
        return "!\(trail) = \(try printExpr(spec.value))"
      }
      return "[\(try printExpr(function)) EXCEPT \(printedSpecs.joined(separator: ", "))]"
    case .dot(let inner, let field):
      return "fapply (\(try printExpr(inner)), (''\(field)''))"
    case .tuple(let elements):
      return "<<\(try printDelimited(elements))>>"
    case .product(let factors):
      return factors.count == 2
        ? "(\(try printExpr(factors[0])) \\<times> \(try printExpr(factors[1])))"
        : "Product(\\<langle>\(try printDelimited(factors))\\<rangle>)"
    case .sub(let modal, let action, let subscriptExpr):
      let name = modal == .box ? try cook("a'box'sub") : "a'dia'sub"
      return "\(name)(\(try printExpr(action)),\(try printExpr(subscriptExpr)))"
    case .tsub(let modal, let action, let subscriptExpr):
      let name = modal == .box ? try cook("a'box'tsub") : "a'dia'tsub"
      return "\(name)(\(try printExpr(action)),\(try printExpr(subscriptExpr)))"
    case .fair(let fairness, let subscriptExpr, let action):
      let name = try cook(fairness == .weak ? "a'wf" : "a'sf")
      return "\(name)(\(try printExpr(subscriptExpr)),\(try printExpr(action)))"
    case .caseOf(let arms, let other):
      let conditions = try printDelimited(arms.map { $0.condition })
      let bodies = try printDelimited(arms.map { $0.body })
      if let other {
        return "CaseOther(<<\(conditions)>>,<<\(bodies)>>,\(try printExpr(other)))"
      }
      return "Case(<<\(conditions)>>,<<\(bodies)>>)"
    case .string(let value):
      return try printString(value)
    case .num(let integer, let fraction):
      if !fraction.isEmpty { throw TlaUnsupportedError("real constants") }
      return "(\(try getSuccessors(integer)))"
    case .at:
      throw TlapmBugError()
    }
  }

  func printSequent(_ innerSequent: Sequent) throws {
    for hyp in innerSequent.context {
      switch hyp.core {
      case .flex(let flexName):
        let name = try adjoin(flexName)
        lines.append("fixes \(name) \(name)'")
      case .fresh(let fresh):
        let domain: String?
        if let domainExpr = fresh.domain, fresh.domainVisibility == .visible {
          domain = try printExpr(domainExpr)
        } else {
          domain = nil
        }
        let name = try adjoin(fresh.name)
        lines.append("fixes \(name)")
        if let domain {
          lines.append("assumes \(name)_in : \"(\(name) \\<in> \(domain))\"")
        }
      case .fact(let factHyp):
        let count = context.stack.count
        let fact: Result<String, TlaUnsupportedError>?
        if factHyp.visibility == .visible {
          fact = try printFact(context) { try self.printExpr(factHyp.expression) }
        } else {
          fact = nil
        }
        bump()
        switch fact {
        case .failure(let error):
          lines.append("(* omitted temporal assumption : \(try error.message) *)")
        case .success(let text):
          lines.append("assumes v'\(count): \"\(text)\"")
        case nil:
          break
        }
      case .defn(let defnHyp):
        if case .bpragma = defnHyp.definition.core {
          lines.append("")
          return
        }
        lines.append("(* usable definition \(defnHyp.definition.name) suppressed *)")
        _ = try adjoin(defnHyp.definition.name)
      }
    }
    lines.append("shows \"\(try printExpr(innerSequent.active))\"")
  }
}

private func printLemma(_ sequent: Sequent) throws -> (
  text: String, isAssumed: Bool, failure: TlaProverError?
) {
  let printer = IsabelleLemmaPrinter()
  let failure: TlaProverError?
  do {
    try printer.printSequent(sequent)
    failure = nil
  } catch let error as TlaProverError {
    failure = error
  } catch let error as TlaUnsupportedError {
    failure = TlaProverError("isabelle : unsupported operator \(try error.message)")
  }
  return (
    text: printer.lines.joined(separator: "\n"),
    isAssumed: printer.lines.contains { $0.hasPrefix("assumes ") },
    failure: failure
  )
}

struct IsabelleObligationSource {
  var location: String
  var fingerprint: String
}

func encodeIsabelle(
  _ id: Int, _ sequent: Sequent, _ tactic: String, _ name: String,
  _ source: IsabelleObligationSource, _ write: (String) -> Void
) throws {
  let lemma = try printLemma(sequent)
  var head = try getTheoryHeader(name, false)
  head.append("(* Generated from \(source.location) *)")
  head.append("lemma ob'\(id): (* \(source.fingerprint) *)")
  head.append(lemma.text)
  write(head.joined(separator: "\n"))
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
    ].joined(separator: "\n")
  )
}

struct IsabelleProof {
  var id: Int
  var sequent: Sequent
  var proof: String
}

func encodeIsabelleTheory(_ name: String, _ proofs: [IsabelleProof]) throws -> String {
  var parts = ["\((try getTheoryHeader(name, true)).joined(separator: "\n"))\n"]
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
      ].joined(separator: "\n")
    )
  }
  parts.append("end\n")
  return parts.joined()
}
