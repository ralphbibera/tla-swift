/// A theorem as plain logic, without the axioms about sets that the proof uses. With those, Z3 can
/// prove a theorem but not find out that it is false, because they have only infinite models.
/// An answer of `sat` is a way to make the theorem false. Any other answer says nothing.
/// Nil when the theorem is about more than numbers, truths and strings.
func encodeRefutation(_ sequent: Sequent) -> String? {
  // A fact that the proof can use might rule out the way that makes the theorem false.
  let isAlone = sequent.context.allSatisfy { hypothesis in
    switch hypothesis.core {
    case .defn: return true
    case .fact(let fact): return fact.visibility == .hidden
    case .fresh, .flex: return false
    }
  }
  guard isAlone else { return nil }
  var encoder = RefutationEncoder()
  guard let goal = encoder.encode(sequent.active, []), goal.kind == .truth else { return nil }
  return "(assert (not \(goal.text)))\n(check-sat)\n"
}

private struct RefutationEncoder {
  enum Kind { case integer, text, truth, unknown }
  typealias Term = (text: String, kind: Kind)

  /// A number for each string, which is enough to tell strings apart.
  private var codes: [String: Int] = [:]
  private var count = 0

  mutating func encode(_ expression: Expr, _ scope: [Term]) -> Term? {
    switch expression.core {
    case .ix(let index):
      return scope.indices.contains(scope.count - index) ? scope[scope.count - index] : nil
    case .num(let integer, let fraction): return fraction.isEmpty ? (integer, .integer) : nil
    case .string(let text):
      if codes[text] == nil { codes[text] = codes.count }
      return codes[text].map { ("\($0)", .text) }
    case .internal(.true): return ("true", .truth)
    case .internal(.false): return ("false", .truth)
    case .parens(let inner, .syntax): return encode(inner, scope)
    case .list(let bullet, let items):
      guard bullet != .refs else { return nil }
      return join(items, bullet == .and ? "and" : "or", .truth, .truth, scope)
    case .quant(let quantifier, let bounds, let body):
      return encode(quantifier, bounds, body, scope)
    case .apply(let target, let arguments):
      guard case .internal(let name) = target.core else { return nil }
      return encode(name, arguments, scope)
    default: return nil
    }
  }

  private mutating func encode(
    _ quantifier: ProofQuantifier, _ bounds: [ProofBound], _ body: Expr, _ outer: [Term]
  ) -> Term? {
    var scope = outer
    var declared: [String] = []
    var guards: [String] = []
    var previous: BoundDomain = .noDomain
    for bound in bounds {
      var domain = bound.domain
      if case .ditto = domain { domain = previous }
      previous = domain
      count += 1
      let name = "v\(count)"
      var kind = Kind.unknown
      if case .domain(let set) = domain {
        switch set.core {
        case .internal(.int): kind = .integer
        case .internal(.boolean): kind = .truth
        case .internal(.string): kind = .text
        case .setEnum(let items):
          var members: [String] = []
          for item in items {
            guard let member = encode(item, outer), member.kind == .text else { return nil }
            members.append("(= \(name) \(member.text))")
          }
          kind = .text
          guards.append("(or false \(members.joined(separator: " ")))")
        default: return nil
        }
      }
      declared.append("(\(name) \(kind == .truth ? "Bool" : "Int"))")
      scope.append((name, kind))
    }
    guard let inner = encode(body, scope), inner.kind == .truth else { return nil }
    let limited = "(and true \(guards.joined(separator: " ")))"
    let isForall = quantifier == .forall
    return (
      "(\(isForall ? "forall" : "exists") (\(declared.joined(separator: " "))) (\(isForall ? "=>" : "and") \(limited) \(inner.text)))",
      .truth
    )
  }

  private mutating func encode(
    _ name: ProofBuiltin, _ arguments: [Expr], _ scope: [Term]
  ) -> Term? {
    switch name {
    case .conj: return join(arguments, "and", .truth, .truth, scope)
    case .disj: return join(arguments, "or", .truth, .truth, scope)
    case .implies: return join(arguments, "=>", .truth, .truth, scope)
    case .equiv: return join(arguments, "=", .truth, .truth, scope)
    case .neg: return join(arguments, "not", .truth, .truth, scope)
    case .plus: return join(arguments, "+", .integer, .integer, scope)
    case .minus, .uminus: return join(arguments, "-", .integer, .integer, scope)
    case .times: return join(arguments, "*", .integer, .integer, scope)
    case .lt: return join(arguments, "<", .integer, .truth, scope)
    case .lteq: return join(arguments, "<=", .integer, .truth, scope)
    case .gt: return join(arguments, ">", .integer, .truth, scope)
    case .gteq: return join(arguments, ">=", .integer, .truth, scope)
    case .quotient, .remainder:
      // TLA+ and SMT-LIB agree only on positive divisors.
      guard arguments.count == 2, isPositive(arguments[1]) else { return nil }
      return join(arguments, name == .quotient ? "div" : "mod", .integer, .integer, scope)
    case .eq, .neq:
      guard arguments.count == 2, let left = encode(arguments[0], scope),
        let right = encode(arguments[1], scope),
        left.kind == right.kind || [left.kind, right.kind].contains(.unknown),
        (left.kind == .truth) == (right.kind == .truth)
      else { return nil }
      let same = "(= \(left.text) \(right.text))"
      return (name == .eq ? same : "(not \(same))", .truth)
    default: return nil
    }
  }

  private mutating func join(
    _ arguments: [Expr], _ name: String, _ taken: Kind, _ made: Kind, _ scope: [Term]
  ) -> Term? {
    var texts: [String] = []
    for argument in arguments {
      guard let term = encode(argument, scope),
        term.kind == taken || (taken == .integer && term.kind == .unknown)
      else { return nil }
      texts.append(term.text)
    }
    return texts.isEmpty ? nil : ("(\(name) \(texts.joined(separator: " ")))", made)
  }

  private func isPositive(_ expression: Expr) -> Bool {
    switch expression.core {
    case .num(let integer, let fraction): return fraction.isEmpty && integer.contains { $0 != "0" }
    case .parens(let inner, .syntax): return isPositive(inner)
    case .apply(let target, let arguments):
      guard case .internal(.times) = target.core else { return false }
      return arguments.allSatisfy(isPositive)
    default: return false
    }
  }
}
