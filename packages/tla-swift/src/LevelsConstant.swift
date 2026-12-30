/// tla-ts src/levels.ts, lines 2408-2613

extension ConstantOperatorAnalysis {
  func getBit(_ name: String) -> Int? {
    let known = bits[name]
    if known != nil || names.count == maximumConstantNames { return known }
    bits[name] = names.count
    names.append(name)
    return names.count - 1
  }

  func isShadowed(_ name: String) -> Bool {
    boundCount > 0 && locals.contains { local in local.kind == .bound && local.name == name }
  }

  func constrain(_ params: Int, _ maximum: Int) {
    constrained |= params
    var rest = params
    while rest != 0 {
      let bit = rest.trailingZeroBitCount
      maxima[bit] = min(maxima[bit], maximum)
      rest &= rest - 1
    }
  }

  func getBits(_ params: OrderedSet<String>, _ formals: [OperatorParam] = []) -> Int? {
    var bitset = 0
    for param in params {
      if hasFormal(formals, param) { continue }
      let bit = isShadowed(param) ? nil : getBit(param)
      guard let bit else { return nil }
      bitset |= 1 << bit
    }
    return bitset
  }

  func isFree(_ bitset: Int) -> Bool {
    names.enumerated().allSatisfy { bit, name in
      (bitset & (1 << bit)) == 0 || !isShadowed(name)
    }
  }

  func addAllParam(_ name: String) {
    if allParams?.has(name) == true { return }
    if ownAllParams == nil || ownAllParams !== allParams {
      ownAllParams = allParams.map { OrderedSet($0) } ?? OrderedSet()
      allParams = ownAllParams
    }
    ownAllParams!.add(name)
  }

  func addAllParams(_ added: OrderedSet<String>) -> Bool {
    if boundCount > 0
      && locals.contains(where: { local in local.kind == .bound && added.has(local.name) })
    {
      return false
    }
    if added.size == 0 || added === allParams { return true }
    if allParams == nil {
      allParams = added
      return true
    }
    for name in added { addAllParam(name) }
    return true
  }

  func addNonLeibnizParams(_ added: OrderedSet<String>) -> Bool {
    for name in added {
      if isShadowed(name) { return false }
      if nonLeibnizParams == nil { nonLeibnizParams = OrderedSet() }
      nonLeibnizParams!.add(name)
    }
    return true
  }

  func apply(
    _ callee: OperatorLevels, _ expressions: [Expression], _ exceptAt: Int?, _ rangeParams: Int = 0,
    _ rangeApplied: Int? = nil
  ) throws -> Int? {
    if callee.level != constantLevel
      || !callee.isCorrect
      || callee.nonLeibniz.size > 0
      || callee.requiredLeibnizArgs.size > 0
    {
      return nil
    }
    for index in 0..<callee.formals.count {
      if callee.formals[index].arity > 0 { return nil }
    }
    let params = getBits(callee.params)
    let calleeApplied =
      callee.appliedParams == nil ? params : getBits(callee.appliedParams!, callee.formals)
    guard var params, let calleeApplied else { return nil }
    for entry in callee.constraints.entries {
      let name = entry.key
      let bit = isShadowed(name) ? nil : getBit(name)
      guard let bit else { return nil }
      constrain(1 << bit, entry.value)
    }
    if !addAllParams(callee.allParams) || !addNonLeibnizParams(callee.nonLeibnizParams) {
      return nil
    }
    for entry in callee.argConstraints.entries {
      putArgConstraint(argConstraints, entry.key, entry.value)
    }
    var isApplying = callee.appliedParams != nil || rangeApplied != nil
    var appliedParams = calleeApplied | (rangeApplied ?? rangeParams)
    var operands: [Int]? = callee.argParams.size > 0 ? [] : nil
    for index in 0..<expressions.count {
      let operand = try walk(expressions[index], exceptAt)
      guard let operand else { return nil }
      if getWeight(callee, index) == 1 { params |= operand }
      constrain(operand, getMaxLevel(callee, index))
      if isApplied(callee, index) {
        if applied != nil { isApplying = true }
        appliedParams |= applied ?? operand
      }
      operands?.append(operand)
    }
    if let operands {
      for entry in callee.argParams.entries {
        let parameter = entry.value
        var position = -1
        for index in 0..<callee.formals.count where position == -1 {
          if callee.formals[index].name == parameter.param { position = index }
        }
        if position != -1 {
          putArgConstraint(
            argConstraints,
            getArgumentKey(parameter.operator, parameter.index),
            constantLevel
          )
        }
        if hasFormal(callee.formals, parameter.operator) { continue }
        if position == -1 {
          if isShadowed(parameter.param) { return nil }
          argParams.set(entry.key, parameter)
          continue
        }
        var rest = operands[position]
        while rest != 0 {
          let bit = rest.trailingZeroBitCount
          addArgumentParam(argParams, parameter.operator, parameter.index, names[bit])
          rest &= rest - 1
        }
      }
    }
    applied = isApplying ? appliedParams : nil
    return params
  }

  func applyBound(
    _ callee: OperatorLevels, _ expressions: [Expression], _ sets: [Expression],
    _ patterns: [BoundPattern], _ exceptAt: Int?
  ) throws -> Int? {
    var params = 0
    var isApplying = false
    var rangeApplied = 0
    for set in sets {
      let setParams = try walk(set, exceptAt)
      guard let setParams else { return nil }
      params |= setParams
      if applied != nil { isApplying = true }
      rangeApplied |= applied ?? setParams
    }
    let depth = locals.count
    for pattern in patterns {
      if pattern.kind != .name {
        locals.removeSubrange(depth...)
        return nil
      }
      locals.append(ConstantLocal(kind: .bound, name: pattern.name!))
    }
    boundCount += locals.count - depth
    let inner = try apply(
      callee,
      expressions,
      exceptAt,
      params,
      isApplying ? rangeApplied : nil
    )
    boundCount -= locals.count - depth
    locals.removeSubrange(depth...)
    return inner == nil ? nil : params | inner!
  }

  func walkName(_ name: String, _ args: [Expression], _ exceptAt: Int?) throws -> Int? {
    var local: ConstantLocal?
    for index in stride(from: locals.count - 1, through: 0, by: -1) where local == nil {
      if locals[index].name == name { local = locals[index] }
    }
    if let local {
      applied = nil
      if args.count > 0 || local.kind == .pending { return nil }
      if local.kind == .bound { return 0 }
      if local.kind == .formal {
        addAllParam(name)
        return 1 << local.bit
      }
      if !addAllParams(local.allParams ?? emptyParams)
        || !addNonLeibnizParams(local.nonLeibnizParams ?? emptyParams)
        || !isFree(local.params | (local.applied ?? 0))
      {
        return nil
      }
      applied = local.applied
      return local.params
    }
    let arity = context.constants.get(name)
    if let arity {
      applied = nil
      let bit = arity > 0 || args.count > 0 ? nil : getBit(name)
      guard let bit else { return nil }
      addAllParam(name)
      return 1 << bit
    }
    guard let callee = try analyzer.getConstantCallee(name, args.count) else { return nil }
    return try apply(callee, args, exceptAt)
  }
}
