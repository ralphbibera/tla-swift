/// tla-ts src/obligations/tuples.ts

enum TuplyBound {
  case name(name: String, domain: BoundDomain)
  case tuple(names: [String], domain: Expr)
}

private func getOpaque(_ name: String) -> Expr {
  Expr(.opaque(name))
}

private func getNamesTuple(_ names: [String]) -> Expr {
  Expr(.tuple(names.map(getOpaque)))
}

private func getEquality(_ left: Expr, _ right: Expr) -> Expr {
  Expr(.apply(operator: Expr(.internal(.eq)), args: [left, right]))
}

func getUnbounded(_ names: [String]) -> [ProofBound] {
  names.map { ProofBound(name: $0, level: .constant, domain: .noDomain) }
}

private func getFactors(_ domain: Expr?, _ names: [String]) -> [Expr]? {
  guard let domain, case .product(let factors) = domain.core, factors.count == names.count else {
    return nil
  }
  return factors
}

private func getItemDefinitions(_ tuple: String, _ names: [String]) -> [Defn] {
  names.enumerated().map { index, name in
    let target = getOpaque(tuple)
    let args = [Expr(.num(integer: String(index + 1), fraction: ""))]
    let body = Expr(.fcnApp(function: target, args: args))
    return Defn(.operator(name: name, body: body, shouldBindSelf: false))
  }
}

private func getFactorBounds(_ names: [String], _ factors: [Expr]) -> [ProofBound] {
  zip(names, factors).map { name, factor in
    ProofBound(name: name, level: .constant, domain: .domain(factor))
  }
}

private func getNamedBound(_ name: String, _ domain: BoundDomain) -> ProofBound {
  ProofBound(name: name, level: .constant, domain: domain)
}

func expandQuant(_ quantifier: ProofQuantifier, _ bounds: [TuplyBound], _ body: Expr) -> Expr {
  var groups: [[TuplyBound]] = []
  for bound in bounds {
    if case .name(_, .ditto) = bound {
      if let last = groups.indices.last { groups[last].append(bound) }
    } else {
      groups.append([bound])
    }
  }
  return groups.reversed().reduce(body) { inner, group in
    func quantify(_ quantified: [ProofBound], _ quantifiedBody: Expr = inner) -> Expr {
      Expr(
        .quant(quantifier, bounds: quantified, body: quantifiedBody),
        ExprProps(location: inner.location))
    }
    guard let first = group.first else { return inner }
    switch first {
    case .name:
      return quantify(
        group.compactMap { bound in
          if case .name(let name, let domain) = bound { return getNamedBound(name, domain) }
          return nil
        })
    case .tuple(let names, let domain):
      if let factors = getFactors(domain, names) {
        return quantify(getFactorBounds(names, factors))
      }
      let op = Expr(.internal(quantifier == .exists ? .mem : .notmem))
      let membership = Expr(.apply(operator: op, args: [getNamesTuple(names), domain]))
      let unbounded = getUnbounded(names)
      let list = Expr(.list(quantifier == .exists ? .and : .or, items: [membership, inner]))
      return quantify(unbounded, list)
    }
  }
}

enum ChooseBinder {
  case choose(domain: Expr?)
  case setSt(domain: Expr)
}

func expandChoose(_ binder: ChooseBinder, _ names: [String], _ body: Expr) -> Expr {
  let name: String
  let domain: Expr?
  switch binder {
  case .choose(let value):
    name = "choose#\(names.first ?? "undefined")"
    domain = value
  case .setSt(let value):
    name = "setst#\(names.first ?? "undefined")"
    domain = value
  }
  let expanded: Expr
  if getFactors(domain, names) != nil {
    expanded = Expr(.letIn(definitions: getItemDefinitions(name, names), body: body))
  } else {
    let unbounded = getUnbounded(names)
    let equality = getEquality(getOpaque(name), getNamesTuple(names))
    let list = Expr(.list(.and, items: [equality, body]))
    expanded = Expr(.quant(.exists, bounds: unbounded, body: list))
  }
  switch binder {
  case .choose(let domain): return Expr(.choose(name: name, domain: domain, body: expanded))
  case .setSt(let domain): return Expr(.setSt(name: name, domain: domain, body: expanded))
  }
}

private func expandConstructorBounds(
  _ bounds: [TuplyBound], _ value: Expr, _ isSetOf: Bool
) -> (bounds: [ProofBound], value: Expr) {
  let expanded = bounds.map { bound -> (bounds: [ProofBound], definitions: [Defn]) in
    switch bound {
    case .name(let name, let domain):
      return (bounds: [getNamedBound(name, domain)], definitions: [])
    case .tuple(let names, let domain):
      let factors = getFactors(domain, names)
      if let factors, isSetOf {
        return (bounds: getFactorBounds(names, factors), definitions: [])
      }
      let name = "fcn#\(names.first ?? "undefined")"
      let fcnBound = ProofBound(name: name, level: .constant, domain: .domain(domain))
      if factors != nil {
        return (bounds: [fcnBound], definitions: getItemDefinitions(name, names))
      }
      let choice = "choose#\(name)"
      let body = expandChoose(
        .choose(domain: nil), names, getEquality(getOpaque(name), getNamesTuple(names)))
      let definition = Defn(.operator(name: choice, body: body, shouldBindSelf: false))
      return (bounds: [fcnBound], definitions: [definition] + getItemDefinitions(choice, names))
    }
  }
  let definitions = expanded.flatMap { $0.definitions }
  return (
    bounds: expanded.flatMap { $0.bounds },
    value: definitions.isEmpty ? value : Expr(.letIn(definitions: definitions, body: value))
  )
}

func expandSetOf(_ element: Expr, _ bounds: [TuplyBound]) -> Expr {
  let expanded = expandConstructorBounds(bounds, element, true)
  return Expr(.setOf(element: expanded.value, bounds: expanded.bounds))
}

func expandFcn(_ bounds: [TuplyBound], _ body: Expr) -> Expr {
  let expanded = expandConstructorBounds(bounds, body, false)
  return Expr(.fcn(bounds: expanded.bounds, body: expanded.value))
}
