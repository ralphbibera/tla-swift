import Foundation

enum TuplyBound {
  case name(name: String, domain: ObligationBoundDomain)
  case tuple(names: [String], domain: Expr)
}

private func getOpaque(_ name: String) -> Expr {
  Expr(.opaque(name))
}

private func getNamesTuple(_ names: [String]) -> Expr {
  Expr(.tuple(names.map(getOpaque)))
}

private func getEquality(_ left: Expr, _ right: Expr) -> Expr {
  Expr(.apply(Expr(.internal(.eq)), [left, right]))
}

func getUnbounded(_ names: [String]) -> [ObligationBound] {
  names.map {
    ObligationBound(name: $0, level: .constant, domain: .noDomain, location: nil)
  }
}

private func getFactors(_ domain: Expr?, _ names: [String]) -> [Expr]? {
  guard let domain, case .product(let factors) = domain.kind, factors.count == names.count else {
    return nil
  }
  return factors
}

private func getItemDefinitions(_ tuple: String, _ names: [String]) -> [Defn] {
  names.enumerated().map { index, name in
    Defn(
      kind: .operator(
        name,
        Expr(
          .fcnApp(
            getOpaque(tuple),
            [Expr(.num(String(index + 1), ""))])),
        false),
      location: nil)
  }
}

private func getFactorBounds(_ names: [String], _ factors: [Expr]) -> [ObligationBound] {
  names.enumerated().map { index, name in
    ObligationBound(
      name: name, level: .constant, domain: .domain(factors[index]), location: nil)
  }
}

private func getNamedBound(_ bound: TuplyBound) -> ObligationBound {
  switch bound {
  case .name(let name, let domain):
    return ObligationBound(name: name, level: .constant, domain: domain, location: nil)
  case .tuple(let names, let domain):
    return ObligationBound(
      name: names[0], level: .constant, domain: .domain(domain), location: nil)
  }
}

func expandQuant(
  _ quantifier: ObligationQuantifier, _ bounds: [TuplyBound], _ body: Expr
) -> Expr {
  var groups: [[TuplyBound]] = []
  for bound in bounds {
    if case .name(_, .ditto) = bound, !groups.isEmpty {
      groups[groups.count - 1].append(bound)
    } else {
      groups.append([bound])
    }
  }
  return groups.reversed().reduce(body) { inner, group in
    func quantify(_ quantified: [ObligationBound], _ quantifiedBody: Expr) -> Expr {
      Expr(
        .quant(quantifier, quantified, quantifiedBody), location: inner.location,
        isAtomic: inner.isAtomic)
    }
    let first = group[0]
    if case .name = first {
      return quantify(group.map(getNamedBound), inner)
    }
    guard case .tuple(let names, let domain) = first else { return inner }
    if let factors = getFactors(domain, names) {
      return quantify(getFactorBounds(names, factors), inner)
    }
    let membership = Expr(
      .apply(
        Expr(.internal(quantifier == .exists ? .mem : .notmem)),
        [getNamesTuple(names), domain]))
    return quantify(
      getUnbounded(names),
      Expr(
        .list(
          quantifier == .exists ? .and : .or,
          [membership, inner])))
  }
}

enum ChooseBinder {
  case choose(domain: Expr?)
  case setSt(domain: Expr)
}

func expandChoose(_ binder: ChooseBinder, _ names: [String], _ body: Expr) -> Expr {
  let prefix: String
  let domain: Expr?
  switch binder {
  case .choose(let value):
    prefix = "choose"; domain = value
  case .setSt(let value):
    prefix = "setst"; domain = value
  }
  let name = "\(prefix)#\(names[0])"
  if getFactors(domain, names) != nil {
    let letExpr = Expr(.letExpr(getItemDefinitions(name, names), body))
    switch binder {
    case .choose: return Expr(.choose(name, domain, letExpr))
    case .setSt(let value): return Expr(.setSt(name, value, letExpr))
    }
  }
  let inner = Expr(
    .quant(
      .exists, getUnbounded(names),
      Expr(
        .list(
          .and,
          [getEquality(getOpaque(name), getNamesTuple(names)), body]))))
  switch binder {
  case .choose: return Expr(.choose(name, domain, inner))
  case .setSt(let value): return Expr(.setSt(name, value, inner))
  }
}

private func expandConstructorBounds(
  _ bounds: [TuplyBound], _ value: Expr, _ isSetOf: Bool
) -> (bounds: [ObligationBound], value: Expr) {
  let expanded = bounds.map { bound -> (bounds: [ObligationBound], definitions: [Defn]) in
    switch bound {
    case .name:
      return ([getNamedBound(bound)], [])
    case .tuple(let names, let domain):
      let factors = getFactors(domain, names)
      if let factors, isSetOf {
        return (getFactorBounds(names, factors), [])
      }
      let name = "fcn#\(names[0])"
      let fcnBound = ObligationBound(
        name: name, level: .constant, domain: .domain(domain), location: nil)
      if let factors {
        return ([fcnBound], getItemDefinitions(name, names))
      }
      let choice = "choose#\(name)"
      let choiceDef = Defn(
        kind: .operator(
          choice,
          expandChoose(
            .choose(domain: nil), names,
            getEquality(getOpaque(name), getNamesTuple(names))),
          false),
        location: nil)
      return ([fcnBound], [choiceDef] + getItemDefinitions(choice, names))
    }
  }
  let definitions = expanded.flatMap(\.definitions)
  return (
    expanded.flatMap(\.bounds),
    definitions.isEmpty ? value : Expr(.letExpr(definitions, value))
  )
}

func expandSetOf(_ element: Expr, _ bounds: [TuplyBound]) -> Expr {
  let expanded = expandConstructorBounds(bounds, element, true)
  return Expr(.setOf(expanded.value, expanded.bounds))
}

func expandFcn(_ bounds: [TuplyBound], _ body: Expr) -> Expr {
  let expanded = expandConstructorBounds(bounds, body, false)
  return Expr(.fcn(expanded.bounds, expanded.value))
}
