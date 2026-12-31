import Foundation

struct TypedDecline: Error {}

final class TypedHint {
  var constantSetValues: [Value] = []
  var scalarCandidates: [Value] = []
  var elementSetExprs: [Expression] = []
  var recordTemplates: [[(String, TypedTypeVar)]] = []
  var hasConstantSuperset = false
  var isSeqBound = false
  var seqAlphabet: [Value] = []
  var intMin: Int64?
  var intMax: Int64?

  func merge(from other: TypedHint) {
    guard other !== self else { return }
    if !other.constantSetValues.isEmpty {
      if constantSetValues.isEmpty {
        constantSetValues = other.constantSetValues
      } else if other.hasConstantSuperset && !hasConstantSuperset {
        constantSetValues = other.constantSetValues
      }
    }
    hasConstantSuperset = hasConstantSuperset || other.hasConstantSuperset
    scalarCandidates.append(contentsOf: other.scalarCandidates)
    elementSetExprs.append(contentsOf: other.elementSetExprs)
    recordTemplates.append(contentsOf: other.recordTemplates)
    if other.isSeqBound {
      isSeqBound = true
      seqAlphabet.append(contentsOf: other.seqAlphabet)
    }
    if let oMin = other.intMin {
      intMin = intMin.map { min($0, oMin) } ?? oMin
    }
    if let oMax = other.intMax {
      intMax = intMax.map { max($0, oMax) } ?? oMax
    }
  }
}

final class TypedTypeVar {
  enum Kind {
    case unknown
    case int
    case bool
    case string
    case model(Set<UInt16>, Bool)
    case heteroRecord
    case openRecord([String: TypedTypeVar])
    case tuple([TypedTypeVar])
    case record([String: TypedTypeVar])
    case function(domain: [Value]?, key: TypedTypeVar, range: TypedTypeVar)
    case set(TypedTypeVar)
    case seq(TypedTypeVar)
  }

  var kind: Kind
  var link: TypedTypeVar?
  var hint = TypedHint()

  init(_ kind: Kind = .unknown) { self.kind = kind }

  func find() -> TypedTypeVar {
    var root = self
    while let next = root.link { root = next }
    var cur = self
    while let next = cur.link, next !== root {
      cur.link = root
      cur = next
    }
    return root
  }
}

private enum TypedExprValueKind {
  case scalar(TypedShape)
  case composite(TypedShape)
  case bitSetElement(setShapeID: Int32, setShape: TypedSetShape)
  case dynScalarSet(elemShape: TypedShape, count: Int)
  case rangeInterval
  case constScalarArray(arrayID: Int32, elemShape: TypedShape)
  case functionDomainIndex(fnShapeID: Int32)

  var shape: TypedShape? {
    switch self {
    case .scalar(let s), .composite(let s): return s
    default: return nil
    }
  }
}

private struct TypedCompiledExpr {
  let start: Int32
  let end: Int32
  let reg: Int32
  let kind: TypedExprValueKind
  let wordCount: Int
}

private enum TypedLocalBinding {
  case value(reg: Int32, kind: TypedExprValueKind, wordCount: Int, typeVar: TypedTypeVar?)
  case param(expr: Expression, scope: [String: TypedLocalBinding])
  case constant(value: Value, typeVar: TypedTypeVar?)
}

private struct TypedCompileContext {
  var locals: [String: TypedLocalBinding] = [:]
  var atBinding: TypedLocalBinding?
  var isPrimedAllowed = false
  var inPrime = false
  var inlineDepth = 0
  var assigned: UInt64 = UInt64.max
  var isInit = false
}

final class TypedCompiler {
  private let search: Search
  private let environment: Environment
  private let config: ModelConfig
  private let atoms = TypedAtoms()
  private let variables: [String]
  private var varByName: [String: Int] = [:]
  private var varTypes: [TypedTypeVar] = []
  private var setShapes: [TypedSetShape] = []
  private var fnShapes: [TypedFunctionShape] = []
  private var seqShapes: [TypedSeqShape] = []
  private var recShapes: [[TypedField]] = []
  private var fieldColumns: [TypedFieldColumn] = []
  private var fieldColumnIndex: [String: Int32] = [:]
  private var code = ContiguousArray<TypedInst>()
  private var stmts = ContiguousArray<TypedStmt>()
  private var constArrays: [[Int64]] = []
  private var constWordTables: [ContiguousArray<Int64>] = []
  private var constElemShapeIDs: [Int32] = []
  private var nextRegister: Int32 = 0
  private var maxRegister: Int32 = 0
  private var layout: TypedLayout = TypedLayout(
    variables: [], shapes: [], tlcOrder: [], atoms: TypedAtoms(),
    setShapes: [], fnShapes: [], seqShapes: [], recShapes: [])
  private var exprTypeCache: [ObjectIdentifier: TypedTypeVar] = [:]
  private var valueSetShapeCache: [ObjectIdentifier: Int32] = [:]

  init(search: Search, environment: Environment, config: ModelConfig) {
    self.search = search
    self.environment = environment
    self.config = config
    self.variables = environment.variables
    for (index, name) in variables.enumerated() {
      varByName[name] = index
      varTypes.append(TypedTypeVar())
    }
  }

  func compile() throws -> TypedProgram {
    guard let initExpr = search.spec.`init`, let nextExpr = search.spec.next else {
      throw TypedDecline()
    }
    var scanSeen = Set<ObjectIdentifier>()
    try verifyPureAndSupported(initExpr, locals: [], seen: &scanSeen, depth: 0)
    try verifyPureAndSupported(nextExpr, locals: [], seen: &scanSeen, depth: 0)
    for inv in search.invariants {
      guard inv.scope == nil else { throw TypedDecline() }
      try verifyPureAndSupported(inv.expression, locals: [], seen: &scanSeen, depth: 0)
    }
    for con in search.constraints {
      guard con.scope == nil else { throw TypedDecline() }
      try verifyPureAndSupported(con.expression, locals: [], seen: &scanSeen, depth: 0)
    }

    var infCtx = TypedInferContext(isInit: true)
    try inferStmt(initExpr, &infCtx)
    infCtx.isInit = false
    infCtx.inPrime = false
    try inferStmt(nextExpr, &infCtx)
    for inv in search.invariants {
      var c = TypedInferContext(isInit: false)
      _ = try inferExpr(inv.expression, &c, asConstraintHint: true)
    }
    for con in search.constraints {
      var c = TypedInferContext(isInit: false)
      _ = try inferExpr(con.expression, &c, asConstraintHint: true)
    }

    atoms.finalize()
    var shapes: [TypedShape] = []
    shapes.reserveCapacity(variables.count)
    for index in variables.indices {
      let shape = try finalizeShape(varTypes[index].find(), visited: [])
      shapes.append(shape)
    }
    let tlcOrder = try search.getTlcOrder()
    layout = TypedLayout(
      variables: variables,
      shapes: shapes,
      tlcOrder: tlcOrder,
      atoms: atoms,
      setShapes: setShapes,
      fnShapes: fnShapes,
      seqShapes: seqShapes,
      recShapes: recShapes)

    var initAssigned = UInt64(0)
    let initCtx = TypedCompileContext(isPrimedAllowed: false)
    let (initStart, initEnd) = try compileStmtList(
      [initExpr], isInit: true, assigned: &initAssigned, modified: 0, ctx: initCtx)
    let allVarsMask: UInt64 =
      variables.count == 64 ? UInt64.max : (UInt64(1) << variables.count) - 1
    guard initAssigned == allVarsMask else { throw TypedDecline() }

    var nextAssigned = UInt64(0)
    let nextCtx = TypedCompileContext(isPrimedAllowed: true)
    let (nextStart, nextEnd) = try compileStmtList(
      [nextExpr], isInit: false, assigned: &nextAssigned, modified: 0, ctx: nextCtx)
    guard nextAssigned == allVarsMask else { throw TypedDecline() }

    var invariants: [TypedPredicate] = []
    var invariantNames: [String] = []
    for inv in search.invariants {
      var invSeen = Set<ObjectIdentifier>()
      let conjuncts = expandInvariantConjuncts(inv.expression, seen: &invSeen)
      for conjunct in conjuncts {
        var reads: UInt64 = 0
        var readSeen = Set<ObjectIdentifier>()
        collectReadVars(conjunct, locals: [], reads: &reads, seen: &readSeen, depth: 0)
        let compiled = try compileExpr(conjunct, ctx: TypedCompileContext(), expectedShape: .bool)
        guard case .scalar(.bool) = compiled.kind else { throw TypedDecline() }
        invariants.append(
          TypedPredicate(
            codeStart: compiled.start, codeEnd: compiled.end,
            resultReg: compiled.reg, readsVars: reads))
        invariantNames.append(inv.name)
      }
    }

    var constraints: [TypedPredicate] = []
    for con in search.constraints {
      var reads: UInt64 = 0
      var readSeen = Set<ObjectIdentifier>()
      collectReadVars(con.expression, locals: [], reads: &reads, seen: &readSeen, depth: 0)
      let compiled = try compileExpr(
        con.expression, ctx: TypedCompileContext(), expectedShape: .bool)
      guard case .scalar(.bool) = compiled.kind else { throw TypedDecline() }
      constraints.append(
        TypedPredicate(
          codeStart: compiled.start, codeEnd: compiled.end,
          resultReg: compiled.reg, readsVars: reads))
    }

    let finalLayout = TypedLayout(
      variables: variables,
      shapes: shapes,
      tlcOrder: tlcOrder,
      atoms: atoms,
      setShapes: setShapes,
      fnShapes: fnShapes,
      seqShapes: seqShapes,
      recShapes: recShapes)

    let usesPool =
      finalLayout.usesSeqPool
      || seqShapes.contains(where: { !$0.isPacked })

    let tables = TypedRuntimeTables(
      layout: finalLayout, code: code, stmts: stmts,
      constArrays: constArrays, fieldColumns: fieldColumns)
    return TypedProgram(
      layout: finalLayout,
      tables: tables,
      code: code,
      stmts: stmts,
      initStart: initStart,
      initEnd: initEnd,
      nextStart: nextStart,
      nextEnd: nextEnd,
      invariants: invariants,
      invariantNames: invariantNames,
      constraints: constraints,
      constArrays: constArrays,
      constWordTables: constWordTables,
      fieldColumns: fieldColumns,
      registerCount: Int(maxRegister) + 16,
      isDeadlockChecked: config.checkDeadlock,
      usesSeqPool: usesPool,
      constElemShapeIDs: constElemShapeIDs)
  }

  private func allocRegs(_ count: Int) -> Int32 {
    let base = nextRegister
    nextRegister += Int32(count)
    if nextRegister > maxRegister { maxRegister = nextRegister }
    return base
  }

  private func withSavedRegs<R>(_ body: () throws -> R) rethrows -> R {
    let saved = nextRegister
    defer { nextRegister = saved }
    return try body()
  }

  private func emit(_ inst: TypedInst) {
    code.append(inst)
  }

  private func currentCodePC() -> Int32 { Int32(code.count) }

  private func patchJump(at pc: Int32, to target: Int32) {
    let old = code[Int(pc)]
    code[Int(pc)] = TypedInst(
      old.op, dst: old.dst, a: old.a, b: old.b, c: old.c, imm: Int64(target))
  }

  private func appendStmt(_ stmt: TypedStmt) -> Int32 {
    let idx = Int32(stmts.count)
    stmts.append(stmt)
    return idx
  }

  private func resolveBuiltinName(_ expr: Expression) -> String? {
    guard let opName = expr.operatorName else { return nil }
    if let builtin = getBuiltin(opName, environment) { return builtin.name }
    return opName
  }

  private func resolveIdentBuiltinName(_ name: String) -> String? {
    if let builtin = getBuiltin(name, environment) { return builtin.name }
    return nil
  }

  private func verifyPureAndSupported(
    _ expr: Expression, locals: Set<String>, seen: inout Set<ObjectIdentifier>, depth: Int
  ) throws {
    if depth > 64 { throw TypedDecline() }
    if substitutedExpressions.has(expr) || substitutionFrames.has(expr) {
      throw TypedDecline()
    }
    switch expr.kind {
    case .number:
      guard let n = Int(exactly: expr.value), isTlcInteger(n) else { throw TypedDecline() }
    case .string:
      if let text = expr.stringValue { atoms.internString(text) }
    case .identifier:
      guard let name = expr.name else { throw TypedDecline() }
      if locals.contains(name) || varByName[name] != nil { return }
      if let builtin = getBuiltin(name, environment) {
        switch builtin.name {
        case "TRUE", "FALSE", "Nat", "Int", "STRING", "BOOLEAN": return
        default: throw TypedDecline()
        }
      }
      if environment.constants.has(name) {
        if let val = try? evaluate(expr, getContext(environment, nil, nil)) {
          collectAtoms(from: val)
          return
        }
        throw TypedDecline()
      }
      if let def = getDefinition(name, environment), def.kind == .operatorDef, def.params.isEmpty {
        let id = ObjectIdentifier(def)
        if seen.insert(id).inserted {
          try verifyPureAndSupported(def.body, locals: locals, seen: &seen, depth: depth + 1)
        }
        return
      }
      if name == "TRUE" || name == "FALSE" || name == "BOOLEAN" { return }
      throw TypedDecline()
    case .apply:
      guard let opName = expr.operatorName else { throw TypedDecline() }
      if !locals.contains(opName), let def = getDefinition(opName, environment),
        def.kind == .operatorDef,
        !def.isRecursive
      {
        guard def.params.count == expr.args.count else { throw TypedDecline() }
        for arg in expr.args {
          try verifyPureAndSupported(arg, locals: locals, seen: &seen, depth: depth + 1)
        }
        var inner = locals
        for param in def.params { inner.insert(param.name) }
        let id = ObjectIdentifier(def)
        if seen.insert(id).inserted {
          try verifyPureAndSupported(def.body, locals: inner, seen: &seen, depth: depth + 1)
        }
        return
      }
      let name = resolveBuiltinName(expr) ?? opName
      let supported: Set<String> = [
        "+", "-", "*", "\\div", "%", "^", "-.", "<", "<=", ">", ">=", "=", "#",
        "~", "/\\", "\\/", "=>", "<=>",
        "\\in", "\\notin", "\\subseteq", "\\cup", "\\cap", "\\", "..",
        "Cardinality", "SUBSET", "UNION", "DOMAIN",
        "Seq", "Len", "Head", "Tail", "Append", "SubSeq", "\\o",
      ]
      guard supported.contains(name) else { throw TypedDecline() }
      for arg in expr.args {
        try verifyPureAndSupported(arg, locals: locals, seen: &seen, depth: depth + 1)
      }
    case .and, .or:
      for operand in expr.operands {
        try verifyPureAndSupported(operand, locals: locals, seen: &seen, depth: depth + 1)
      }
    case .prime, .unchanged:
      guard let inner = expr.expression else { throw TypedDecline() }
      try verifyPureAndSupported(inner, locals: locals, seen: &seen, depth: depth + 1)
    case .ifThenElse:
      guard let cond = expr.condition, let cons = expr.consequent, let alt = expr.alternative else {
        throw TypedDecline()
      }
      try verifyPureAndSupported(cond, locals: locals, seen: &seen, depth: depth + 1)
      try verifyPureAndSupported(cons, locals: locals, seen: &seen, depth: depth + 1)
      try verifyPureAndSupported(alt, locals: locals, seen: &seen, depth: depth + 1)
    case .caseOf:
      for arm in expr.arms {
        try verifyPureAndSupported(arm.condition, locals: locals, seen: &seen, depth: depth + 1)
        try verifyPureAndSupported(arm.body, locals: locals, seen: &seen, depth: depth + 1)
      }
      if let other = expr.other {
        try verifyPureAndSupported(other, locals: locals, seen: &seen, depth: depth + 1)
      }
    case .letIn:
      var inner = locals
      for def in expr.definitions {
        guard def.kind == .operatorDef, !def.isRecursive else { throw TypedDecline() }
        var bodyLocals = inner
        for p in def.params { bodyLocals.insert(p.name) }
        try verifyPureAndSupported(def.body, locals: bodyLocals, seen: &seen, depth: depth + 1)
        inner.insert(def.name)
      }
      guard let body = expr.body else { throw TypedDecline() }
      try verifyPureAndSupported(body, locals: inner, seen: &seen, depth: depth + 1)
    case .forall, .exists:
      var inner = locals
      for b in expr.bounds {
        guard b.pattern.kind == .name, let name = b.pattern.name else { throw TypedDecline() }
        try verifyPureAndSupported(b.set, locals: inner, seen: &seen, depth: depth + 1)
        inner.insert(name)
      }
      guard let body = expr.body else { throw TypedDecline() }
      try verifyPureAndSupported(body, locals: inner, seen: &seen, depth: depth + 1)
    case .choose:
      guard let set = expr.set, let pattern = expr.pattern, pattern.kind == .name,
        let name = pattern.name, let body = expr.body
      else { throw TypedDecline() }
      try verifyPureAndSupported(set, locals: locals, seen: &seen, depth: depth + 1)
      var inner = locals
      inner.insert(name)
      try verifyPureAndSupported(body, locals: inner, seen: &seen, depth: depth + 1)
    case .setEnumeration, .tuple:
      for elem in expr.elements {
        try verifyPureAndSupported(elem, locals: locals, seen: &seen, depth: depth + 1)
      }
    case .functionConstruction:
      var inner = locals
      for b in expr.bounds {
        guard b.pattern.kind == .name, let name = b.pattern.name else { throw TypedDecline() }
        try verifyPureAndSupported(b.set, locals: inner, seen: &seen, depth: depth + 1)
        inner.insert(name)
      }
      guard let body = expr.body else { throw TypedDecline() }
      try verifyPureAndSupported(body, locals: inner, seen: &seen, depth: depth + 1)
    case .functionSet:
      guard let dom = expr.domain, let rng = expr.range else { throw TypedDecline() }
      try verifyPureAndSupported(dom, locals: locals, seen: &seen, depth: depth + 1)
      try verifyPureAndSupported(rng, locals: locals, seen: &seen, depth: depth + 1)
    case .record, .recordSet:
      for field in expr.fields {
        atoms.internString(field.name)
        try verifyPureAndSupported(field.value, locals: locals, seen: &seen, depth: depth + 1)
      }
    case .except:
      guard let fn = expr.function else { throw TypedDecline() }
      try verifyPureAndSupported(fn, locals: locals, seen: &seen, depth: depth + 1)
      for update in expr.updates {
        for step in update.path {
          if let fname = step.name { atoms.internString(fname) }
          for arg in step.args {
            try verifyPureAndSupported(arg, locals: locals, seen: &seen, depth: depth + 1)
          }
        }
        try verifyPureAndSupported(update.value, locals: locals, seen: &seen, depth: depth + 1)
      }
    case .exceptAt:
      return
    case .functionApplication:
      guard let fn = expr.function else { throw TypedDecline() }
      try verifyPureAndSupported(fn, locals: locals, seen: &seen, depth: depth + 1)
      for arg in expr.args {
        try verifyPureAndSupported(arg, locals: locals, seen: &seen, depth: depth + 1)
      }
    case .fieldAccess:
      guard let rec = expr.record, let fname = expr.field else { throw TypedDecline() }
      atoms.internString(fname)
      try verifyPureAndSupported(rec, locals: locals, seen: &seen, depth: depth + 1)
    case .product:
      for factor in expr.factors {
        try verifyPureAndSupported(factor, locals: locals, seen: &seen, depth: depth + 1)
      }
    case .label:
      guard let body = expr.body else { throw TypedDecline() }
      try verifyPureAndSupported(body, locals: locals, seen: &seen, depth: depth + 1)
    default:
      throw TypedDecline()
    }
  }

  private func collectAtoms(from value: Value) {
    switch value {
    case .string(let s):
      atoms.internString(s)
    case .object(let obj):
      switch obj.kind {
      case .modelValue:
        atoms.internModel(obj.asModelValue)
      case .set:
        if obj.asSet.elements.length <= 256 {
          for el in obj.asSet.elements { collectAtoms(from: el) }
        }
      case .function:
        let fn = obj.asFunction
        if fn.domain.length <= 256 {
          for k in fn.domain { collectAtoms(from: k) }
          for v in fn.range { collectAtoms(from: v) }
        }
      case .union, .recordSet, .productSet, .functionSet, .setOperation:
        if let set = try? convertAndCacheSet(value), set.elements.length <= 256 {
          for el in set.elements { collectAtoms(from: el) }
        }
      default:
        break
      }
    default:
      break
    }
  }

  // MARK: - Type & Domain Inference

  private struct TypedInferContext {
    var locals: [String: TypedInferBinding] = [:]
    var atType: TypedTypeVar?
    var isInit: Bool
    var inPrime = false
    var depth = 0
  }

  private enum TypedInferBinding {
    case variable(TypedTypeVar)
    case opParam(Expression, [String: TypedInferBinding])
  }

  private func unify(_ a: TypedTypeVar, _ b: TypedTypeVar, allowHeteroRecord: Bool = false) throws {
    let ra = a.find()
    let rb = b.find()
    if ra === rb { return }
    switch (ra.kind, rb.kind) {
    case (.unknown, _):
      rb.hint.merge(from: ra.hint)
      ra.link = rb
    case (_, .unknown):
      ra.hint.merge(from: rb.hint)
      rb.link = ra
    case (.int, .int), (.bool, .bool), (.string, .string):
      ra.hint.merge(from: rb.hint)
      rb.link = ra
    case (.model(let ta, let ua), .model(let tb, let ub)):
      let merged = ta.union(tb)
      if merged.count > 1 || (merged.count == 1 && (ua || ub)) { throw TypedDecline() }
      ra.kind = .model(merged, ua || ub)
      ra.hint.merge(from: rb.hint)
      rb.link = ra
    case (.tuple(let ea), .tuple(let eb)):
      guard ea.count == eb.count else { throw TypedDecline() }
      ra.hint.merge(from: rb.hint)
      rb.link = ra
      for (x, y) in zip(ea, eb) { try unify(x, y) }
    case (.tuple(let elems), .seq(let elem)):
      ra.hint.merge(from: rb.hint)
      ra.link = rb
      for x in elems { try unify(x, elem) }
    case (.seq, .tuple):
      try unify(rb, ra)
    case (.seq(let ea), .seq(let eb)):
      ra.hint.merge(from: rb.hint)
      rb.link = ra
      try unify(ea, eb)
    case (.set(let ea), .set(let eb)):
      ra.hint.merge(from: rb.hint)
      rb.link = ra
      try unify(ea, eb, allowHeteroRecord: true)
    case (.heteroRecord, .record), (.heteroRecord, .heteroRecord), (.heteroRecord, .openRecord):
      ra.hint.merge(from: rb.hint)
      rb.link = ra
    case (.record, .heteroRecord), (.openRecord, .heteroRecord):
      rb.hint.merge(from: ra.hint)
      ra.link = rb
    case (.openRecord(let fa), .openRecord(let fb)):
      var merged = fa
      for (name, tv) in fb {
        if let existing = merged[name] {
          try unify(existing, tv)
        } else {
          merged[name] = tv
        }
      }
      ra.kind = .openRecord(merged)
      ra.hint.merge(from: rb.hint)
      rb.link = ra
    case (.openRecord(let openFields), .record(let recFields)):
      for (name, tv) in openFields {
        guard let target = recFields[name] else {
          if allowHeteroRecord {
            rb.kind = .heteroRecord
            rb.hint.merge(from: ra.hint)
            ra.link = rb
            return
          }
          throw TypedDecline()
        }
        try unify(tv, target)
      }
      rb.hint.merge(from: ra.hint)
      ra.link = rb
    case (.record, .openRecord):
      try unify(rb, ra, allowHeteroRecord: allowHeteroRecord)
    case (.record(let fa), .record(let fb)):
      if fa.count != fb.count || Set(fa.keys) != Set(fb.keys) {
        if allowHeteroRecord {
          ra.kind = .heteroRecord
          ra.hint.merge(from: rb.hint)
          rb.link = ra
          return
        }
        throw TypedDecline()
      }
      ra.hint.merge(from: rb.hint)
      rb.link = ra
      for (name, tv) in fa {
        if let other = fb[name] { try unify(tv, other) }
      }
    case (.function(let da, let ka, let va), .function(let db, let kb, let vb)):
      if let da, let db {
        guard da.count == db.count else { throw TypedDecline() }
        for (x, y) in zip(da, db) {
          guard (try? isEqualLikeTlc(x, y)) == true else { throw TypedDecline() }
        }
      }
      ra.kind = .function(domain: da ?? db, key: ka, range: va)
      ra.hint.merge(from: rb.hint)
      rb.link = ra
      try unify(ka, kb)
      try unify(va, vb)
    case (.function(let dom, let key, let rng), .seq(let elem)):
      if let dom, !isSequenceKeys(dom) { throw TypedDecline() }
      ra.hint.merge(from: rb.hint)
      ra.link = rb
      try unify(key, TypedTypeVar(.int))
      try unify(rng, elem)
    case (.seq, .function):
      try unify(rb, ra)
    case (.tuple(let elems), .function(let dom, _, let rng)):
      if let dom, !isSequenceKeys(dom) { throw TypedDecline() }
      if let dom, dom.count != elems.count { throw TypedDecline() }
      ra.hint.merge(from: rb.hint)
      rb.link = ra
      for x in elems { try unify(x, rng) }
    case (.function, .tuple):
      try unify(rb, ra)
    default:
      throw TypedDecline()
    }
  }

  private func isSequenceKeys(_ values: [Value]) -> Bool {
    for (index, val) in values.enumerated() {
      guard case .number(let n) = val, n == index + 1 else { return false }
    }
    return true
  }

  private func tryEvalConstant(_ expr: Expression, locals: [String: TypedInferBinding]) -> Value? {
    if hasDynamicReference(expr, locals: locals) { return nil }
    guard let val = try? evaluate(expr, getContext(environment, nil, nil)) else { return nil }
    collectAtoms(from: val)
    return val
  }

  private func hasDynamicReference(_ expr: Expression, locals: [String: TypedInferBinding]) -> Bool
  {
    var seen = Set<ObjectIdentifier>()
    return hasDynamicReference(expr, locals: locals, seen: &seen)
  }

  private func hasDynamicReference(
    _ expr: Expression, locals: [String: TypedInferBinding], seen: inout Set<ObjectIdentifier>
  ) -> Bool {
    switch expr.kind {
    case .number, .string: return false
    case .identifier:
      guard let name = expr.name else { return true }
      if locals[name] != nil || varByName[name] != nil { return true }
      if environment.constants.has(name) || getBuiltin(name, environment) != nil { return false }
      if name == "TRUE" || name == "FALSE" || name == "BOOLEAN" { return false }
      if let def = getDefinition(name, environment), def.kind == .operatorDef, def.params.isEmpty {
        if !seen.insert(ObjectIdentifier(def)).inserted { return false }
        return hasDynamicReference(def.body, locals: [:], seen: &seen)
      }
      return true
    case .prime, .unchanged, .exceptAt:
      return true
    case .apply:
      guard let opName = expr.operatorName else { return true }
      if expr.args.contains(where: { hasDynamicReference($0, locals: locals, seen: &seen) }) {
        return true
      }
      if getBuiltin(opName, environment) != nil { return false }
      if let def = getDefinition(opName, environment), def.kind == .operatorDef {
        if def.params.isEmpty { return hasDynamicReference(def.body, locals: [:], seen: &seen) }
        var inner: [String: TypedInferBinding] = [:]
        for p in def.params { inner[p.name] = .variable(TypedTypeVar()) }
        if !seen.insert(ObjectIdentifier(def)).inserted { return false }
        // Only treat zero-arg or fully constant bodies as constant.
        return hasDynamicReference(def.body, locals: [:], seen: &seen)
      }
      return false
    case .and, .or:
      return expr.operands.contains { hasDynamicReference($0, locals: locals, seen: &seen) }
    case .ifThenElse:
      guard let c = expr.condition, let t = expr.consequent, let e = expr.alternative else {
        return true
      }
      return hasDynamicReference(c, locals: locals, seen: &seen)
        || hasDynamicReference(t, locals: locals, seen: &seen)
        || hasDynamicReference(e, locals: locals, seen: &seen)
    case .setEnumeration, .tuple:
      return expr.elements.contains { hasDynamicReference($0, locals: locals, seen: &seen) }
    case .functionSet:
      guard let d = expr.domain, let r = expr.range else { return true }
      return hasDynamicReference(d, locals: locals, seen: &seen)
        || hasDynamicReference(r, locals: locals, seen: &seen)
    case .record, .recordSet:
      return expr.fields.contains { hasDynamicReference($0.value, locals: locals, seen: &seen) }
    case .product:
      return expr.factors.contains { hasDynamicReference($0, locals: locals, seen: &seen) }
    case .label:
      guard let b = expr.body else { return true }
      return hasDynamicReference(b, locals: locals, seen: &seen)
    default:
      return true
    }
  }

  private func evalSortedSet(_ value: Value) -> [Value]? {
    guard let elements = try? getSortedFiniteElements(value) else { return nil }
    var out: [Value] = []
    out.reserveCapacity(elements.length)
    for element in elements {
      collectAtoms(from: element)
      out.append(element)
    }
    return out
  }

  private func typeOfConstantValue(_ value: Value) throws -> TypedTypeVar {
    switch value {
    case .number:
      let tv = TypedTypeVar(.int)
      tv.hint.scalarCandidates.append(value)
      return tv
    case .boolean:
      let tv = TypedTypeVar(.bool)
      tv.hint.scalarCandidates.append(value)
      return tv
    case .string(let s):
      atoms.internString(s)
      let tv = TypedTypeVar(.string)
      tv.hint.scalarCandidates.append(value)
      return tv
    case .object(let obj):
      switch obj.kind {
      case .modelValue:
        let m = obj.asModelValue
        atoms.internModel(m)
        let types: Set<UInt16> = m.type.map { [$0] } ?? []
        let tv = TypedTypeVar(.model(types, m.type == nil))
        tv.hint.scalarCandidates.append(value)
        return tv
      case .function:
        let fn = obj.asFunction
        if fn.functionClass == .record {
          var fields: [String: TypedTypeVar] = [:]
          for i in 0..<fn.domain.length {
            guard case .string(let k) = fn.domain[i] else { throw TypedDecline() }
            fields[k.text] = try typeOfConstantValue(fn.range[i])
          }
          return TypedTypeVar(.record(fields))
        }
        if fn.functionClass == .tuple {
          var elems: [TypedTypeVar] = []
          for i in 0..<fn.range.length {
            elems.append(try typeOfConstantValue(fn.range[i]))
          }
          return elems.isEmpty ? TypedTypeVar(.seq(TypedTypeVar())) : TypedTypeVar(.tuple(elems))
        }
        var dom: [Value] = []
        let keyTV = TypedTypeVar()
        let rngTV = TypedTypeVar()
        for i in 0..<fn.domain.length {
          dom.append(fn.domain[i])
          try unify(keyTV, try typeOfConstantValue(fn.domain[i]))
          try unify(rngTV, try typeOfConstantValue(fn.range[i]))
        }
        return TypedTypeVar(.function(domain: dom, key: keyTV, range: rngTV))
      case .interval, .set, .mixedSet, .recordSet, .productSet, .functionSet, .setOperation,
        .union, .subset, .kSubset, .filteredSet:
        guard let elems = evalSortedSet(value), elems.count <= 128 else { throw TypedDecline() }
        let elemTV = TypedTypeVar()
        let setTV = TypedTypeVar(.set(elemTV))
        setTV.hint.constantSetValues = elems
        setTV.hint.hasConstantSuperset = true
        var allSameRecordShape: Set<String>?
        var isHeterogeneous = false
        for el in elems {
          if case .object(let eobj) = el, eobj.kind == .function,
            eobj.asFunction.functionClass == .record
          {
            var keys = Set<String>()
            for i in 0..<eobj.asFunction.domain.length {
              if case .string(let k) = eobj.asFunction.domain[i] { keys.insert(k.text) }
            }
            if let existing = allSameRecordShape {
              if existing != keys { isHeterogeneous = true }
            } else {
              allSameRecordShape = keys
            }
          }
        }
        if !isHeterogeneous {
          for el in elems { try unify(elemTV, try typeOfConstantValue(el)) }
        }
        return setTV
      default:
        throw TypedDecline()
      }
    }
  }

  private func inferStmt(_ expr: Expression, _ ctx: inout TypedInferContext) throws {
    if ctx.depth > 64 { throw TypedDecline() }
    switch expr.kind {
    case .and:
      for operand in expr.operands { try inferStmt(operand, &ctx) }
    case .or:
      for operand in expr.operands { try inferStmt(operand, &ctx) }
    case .label:
      guard let body = expr.body else { throw TypedDecline() }
      try inferStmt(body, &ctx)
    case .letIn:
      var inner = ctx
      for def in expr.definitions {
        if def.params.isEmpty {
          let tv = try inferExpr(def.body, &inner, asConstraintHint: false)
          inner.locals[def.name] = .variable(tv)
        } else {
          inner.locals[def.name] = .opParam(def.body, inner.locals)
        }
      }
      guard let body = expr.body else { throw TypedDecline() }
      try inferStmt(body, &inner)
    case .ifThenElse:
      guard let cond = expr.condition, let cons = expr.consequent, let alt = expr.alternative else {
        throw TypedDecline()
      }
      _ = try inferExpr(cond, &ctx, asConstraintHint: false)
      try inferStmt(cons, &ctx)
      try inferStmt(alt, &ctx)
    case .exists:
      var inner = ctx
      for b in expr.bounds {
        guard b.pattern.kind == .name, let name = b.pattern.name else { throw TypedDecline() }
        let setTV = try inferExpr(b.set, &inner, asConstraintHint: false)
        let elemTV = TypedTypeVar()
        try unify(setTV, TypedTypeVar(.set(elemTV)))
        if !setTV.find().hint.constantSetValues.isEmpty {
          for val in setTV.find().hint.constantSetValues {
            elemTV.find().hint.scalarCandidates.append(val)
          }
        }
        inner.locals[name] = .variable(elemTV)
      }
      guard let body = expr.body else { throw TypedDecline() }
      try inferStmt(body, &inner)
    case .unchanged:
      return
    case .identifier:
      if let name = expr.name, ctx.locals[name] == nil, varByName[name] == nil,
        let def = getDefinition(name, environment), def.kind == .operatorDef, def.params.isEmpty
      {
        var inner = TypedInferContext(
          isInit: ctx.isInit, inPrime: ctx.inPrime, depth: ctx.depth + 1)
        try inferStmt(def.body, &inner)
        return
      }
      _ = try inferExpr(expr, &ctx, asConstraintHint: false)
    case .apply:
      guard let opName = expr.operatorName else { throw TypedDecline() }
      if ctx.locals[opName] == nil, let def = getDefinition(opName, environment),
        def.kind == .operatorDef
      {
        var inner = TypedInferContext(
          isInit: ctx.isInit, inPrime: ctx.inPrime, depth: ctx.depth + 1)
        for (p, arg) in zip(def.params, expr.args) {
          let argTV = try inferExpr(arg, &ctx, asConstraintHint: false)
          inner.locals[p.name] = .variable(argTV)
        }
        try inferStmt(def.body, &inner)
        return
      }
      let name = resolveBuiltinName(expr) ?? opName
      if name == "=" || name == "\\in", expr.args.count == 2 {
        let lhs = expr.args[0]
        let rhs = expr.args[1]
        if let varIdx = targetVarIndex(lhs, isInit: ctx.isInit) {
          let targetTV = varTypes[varIdx]
          if name == "=" {
            let rhsTV = try inferExpr(rhs, &ctx, asConstraintHint: false)
            if case .set = targetTV.find().kind, !rhsTV.find().hint.constantSetValues.isEmpty {
              targetTV.find().hint.merge(from: rhsTV.find().hint)
            }
            if case .set = rhsTV.find().kind, !targetTV.find().hint.constantSetValues.isEmpty {
              rhsTV.find().hint.merge(from: targetTV.find().hint)
            }
            try unify(targetTV, rhsTV)
            recordDomainHint(for: targetTV, fromRHS: rhs, locals: ctx.locals)
          } else {
            try recordMembershipHint(lhsTV: targetTV, rhs: rhs, ctx: &ctx)
          }
          return
        }
      }
      _ = try inferExpr(expr, &ctx, asConstraintHint: false)
    default:
      _ = try inferExpr(expr, &ctx, asConstraintHint: false)
    }
  }

  private func targetVarIndex(_ expr: Expression, isInit: Bool) -> Int? {
    if isInit {
      guard expr.kind == .identifier, let name = expr.name else { return nil }
      return varByName[name]
    }
    guard expr.kind == .prime, let inner = expr.expression, inner.kind == .identifier,
      let name = inner.name
    else { return nil }
    return varByName[name]
  }

  private func recordDomainHint(
    for targetTV: TypedTypeVar, fromRHS rhs: Expression, locals: [String: TypedInferBinding]
  ) {
    let root = targetTV.find()
    if rhs.kind == .apply, let op = resolveBuiltinName(rhs), op == "\\cup", rhs.args.count == 2 {
      recordDomainHint(for: root, fromRHS: rhs.args[0], locals: locals)
      recordDomainHint(for: root, fromRHS: rhs.args[1], locals: locals)
      return
    }
    if rhs.kind == .apply, let op = resolveBuiltinName(rhs), op == "\\", rhs.args.count == 2 {
      recordDomainHint(for: root, fromRHS: rhs.args[0], locals: locals)
      recordDomainHint(for: root, fromRHS: rhs.args[1], locals: locals)
      return
    }
    if rhs.kind == .setEnumeration {
      for elem in rhs.elements {
        if let val = tryEvalConstant(elem, locals: locals) {
          root.hint.scalarCandidates.append(val)
        } else if elem.kind == .identifier, let name = elem.name,
          case .variable(let tv) = locals[name]
        {
          root.hint.scalarCandidates.append(contentsOf: tv.find().hint.scalarCandidates)
          root.hint.merge(from: tv.find().hint)
        } else if elem.kind == .record {
          var template: [(String, TypedTypeVar)] = []
          var c = TypedInferContext(locals: locals, isInit: false)
          var ok = true
          for field in elem.fields {
            if let ftv = try? inferExpr(field.value, &c, asConstraintHint: false) {
              template.append((field.name, ftv))
            } else {
              ok = false
              break
            }
          }
          if ok { root.hint.recordTemplates.append(template) }
        }
      }
    }
  }

  private func recordMembershipHint(
    lhsTV: TypedTypeVar, rhs: Expression, ctx: inout TypedInferContext
  ) throws {
    if rhs.kind == .functionSet, let dom = rhs.domain, let rng = rhs.range {
      guard let domVal = tryEvalConstant(dom, locals: ctx.locals),
        let domElems = evalSortedSet(domVal)
      else { throw TypedDecline() }
      let domSetTV = try inferExpr(dom, &ctx, asConstraintHint: false).find()
      let keyTV: TypedTypeVar
      if case .set(let elemTV) = domSetTV.kind {
        keyTV = elemTV.find()
      } else {
        keyTV = TypedTypeVar()
      }
      if let firstDom = domElems.first, case .unknown = keyTV.kind {
        try unify(keyTV, try typeOfConstantValue(firstDom))
      }
      let rngTV = TypedTypeVar()
      try unify(lhsTV, TypedTypeVar(.function(domain: domElems, key: keyTV, range: rngTV)))
      if let rngVal = tryEvalConstant(rng, locals: ctx.locals),
        let rngElems = evalSortedSet(rngVal)
      {
        rngTV.find().hint.constantSetValues = rngElems
        rngTV.find().hint.hasConstantSuperset = true
        for el in rngElems { rngTV.find().hint.scalarCandidates.append(el) }
      }
      return
    }
    if rhs.kind == .apply, let op = resolveBuiltinName(rhs), op == "Seq", rhs.args.count == 1 {
      let elemTV = TypedTypeVar()
      try unify(lhsTV, TypedTypeVar(.seq(elemTV)))
      if let baseVal = tryEvalConstant(rhs.args[0], locals: ctx.locals),
        let elems = evalSortedSet(baseVal)
      {
        lhsTV.find().hint.isSeqBound = true
        lhsTV.find().hint.seqAlphabet.append(contentsOf: elems)
        for el in elems { elemTV.find().hint.scalarCandidates.append(el) }
      }
      return
    }
    if rhs.kind == .apply, let op = resolveBuiltinName(rhs), op == "SUBSET", rhs.args.count == 1 {
      let elemTV = TypedTypeVar()
      try unify(lhsTV, TypedTypeVar(.set(elemTV)))
      if let baseVal = tryEvalConstant(rhs.args[0], locals: ctx.locals),
        let elems = evalSortedSet(baseVal)
      {
        lhsTV.find().hint.constantSetValues = elems
        lhsTV.find().hint.hasConstantSuperset = true
      }
      return
    }
    if let rhsVal = tryEvalConstant(rhs, locals: ctx.locals),
      let elems = evalSortedSet(rhsVal)
    {
      let root = lhsTV.find()
      root.hint.constantSetValues = elems
      root.hint.hasConstantSuperset = true
      root.hint.scalarCandidates.append(contentsOf: elems)
      if let first = elems.first {
        let inferred = try typeOfConstantValue(first)
        if case .unknown = root.kind { try unify(root, inferred) }
      }
      return
    }
    let rhsTV = try inferExpr(rhs, &ctx, asConstraintHint: false)
    let elemTV = TypedTypeVar()
    try unify(rhsTV, TypedTypeVar(.set(elemTV)))
    try unify(lhsTV, elemTV)
  }

  private func inferExpr(
    _ expr: Expression, _ ctx: inout TypedInferContext, asConstraintHint: Bool
  ) throws -> TypedTypeVar {
    if ctx.depth > 64 { throw TypedDecline() }
    switch expr.kind {
    case .number:
      let tv = TypedTypeVar(.int)
      if let n = Int(exactly: expr.value), isTlcInteger(n) {
        tv.hint.scalarCandidates.append(.number(n))
        tv.hint.intMin = Int64(n)
        tv.hint.intMax = Int64(n)
      }
      return tv
    case .string:
      let text = expr.stringValue ?? ""
      let ts = TlaString.get(text)
      atoms.internString(ts)
      let tv = TypedTypeVar(.string)
      tv.hint.scalarCandidates.append(.string(ts))
      return tv
    case .exceptAt:
      guard let atType = ctx.atType else { throw TypedDecline() }
      return atType
    case .identifier:
      guard let name = expr.name else { throw TypedDecline() }
      if let local = ctx.locals[name] {
        switch local {
        case .variable(let tv): return tv
        case .opParam(let body, let scope):
          var c = TypedInferContext(
            locals: scope, isInit: ctx.isInit, inPrime: ctx.inPrime, depth: ctx.depth + 1)
          return try inferExpr(body, &c, asConstraintHint: false)
        }
      }
      if let idx = varByName[name] { return varTypes[idx] }
      if name == "TRUE" || name == "FALSE" { return TypedTypeVar(.bool) }
      if let builtin = getBuiltin(name, environment) {
        if builtin.name == "TRUE" || builtin.name == "FALSE" { return TypedTypeVar(.bool) }
        if builtin.name == "BOOLEAN" {
          let tv = TypedTypeVar(.set(TypedTypeVar(.bool)))
          tv.hint.constantSetValues = [.boolean(false), .boolean(true)]
          tv.hint.hasConstantSuperset = true
          return tv
        }
        if builtin.name == "Nat" || builtin.name == "Int" {
          return TypedTypeVar(.set(TypedTypeVar(.int)))
        }
        if builtin.name == "STRING" {
          return TypedTypeVar(.set(TypedTypeVar(.string)))
        }
        throw TypedDecline()
      }
      if environment.constants.has(name) {
        guard let val = tryEvalConstant(expr, locals: ctx.locals) else { throw TypedDecline() }
        return try typeOfConstantValue(val)
      }
      if let def = getDefinition(name, environment), def.kind == .operatorDef, def.params.isEmpty {
        if let val = tryEvalConstant(expr, locals: [:]) {
          return try typeOfConstantValue(val)
        }
        var c = TypedInferContext(isInit: ctx.isInit, inPrime: ctx.inPrime, depth: ctx.depth + 1)
        return try inferExpr(def.body, &c, asConstraintHint: asConstraintHint)
      }
      throw TypedDecline()
    case .prime:
      guard let innerExpr = expr.expression else { throw TypedDecline() }
      var inner = ctx
      inner.inPrime = true
      return try inferExpr(innerExpr, &inner, asConstraintHint: false)
    case .label:
      guard let body = expr.body else { throw TypedDecline() }
      return try inferExpr(body, &ctx, asConstraintHint: asConstraintHint)
    case .and, .or:
      for op in expr.operands {
        let tv = try inferExpr(op, &ctx, asConstraintHint: asConstraintHint)
        try unify(tv, TypedTypeVar(.bool))
      }
      return TypedTypeVar(.bool)
    case .ifThenElse:
      guard let cond = expr.condition, let cons = expr.consequent, let alt = expr.alternative else {
        throw TypedDecline()
      }
      let ct = try inferExpr(cond, &ctx, asConstraintHint: false)
      try unify(ct, TypedTypeVar(.bool))
      let a = try inferExpr(cons, &ctx, asConstraintHint: false)
      let b = try inferExpr(alt, &ctx, asConstraintHint: false)
      try unify(a, b)
      a.find().hint.merge(from: b.find().hint)
      return a
    case .caseOf:
      let result = TypedTypeVar()
      for arm in expr.arms {
        let ct = try inferExpr(arm.condition, &ctx, asConstraintHint: false)
        try unify(ct, TypedTypeVar(.bool))
        let bt = try inferExpr(arm.body, &ctx, asConstraintHint: false)
        try unify(result, bt)
      }
      if let other = expr.other {
        let ot = try inferExpr(other, &ctx, asConstraintHint: false)
        try unify(result, ot)
      }
      return result
    case .letIn:
      var inner = ctx
      for def in expr.definitions {
        if def.params.isEmpty {
          let tv = try inferExpr(def.body, &inner, asConstraintHint: false)
          inner.locals[def.name] = .variable(tv)
        } else {
          inner.locals[def.name] = .opParam(def.body, inner.locals)
        }
      }
      guard let body = expr.body else { throw TypedDecline() }
      return try inferExpr(body, &inner, asConstraintHint: asConstraintHint)
    case .forall, .exists:
      var inner = ctx
      for b in expr.bounds {
        guard b.pattern.kind == .name, let name = b.pattern.name else { throw TypedDecline() }
        let setTV = try inferExpr(b.set, &inner, asConstraintHint: false)
        let elemTV = TypedTypeVar()
        try unify(setTV, TypedTypeVar(.set(elemTV)))
        if !setTV.find().hint.constantSetValues.isEmpty {
          elemTV.find().hint.scalarCandidates.append(
            contentsOf: setTV.find().hint.constantSetValues)
        }
        inner.locals[name] = .variable(elemTV)
      }
      guard let body = expr.body else { throw TypedDecline() }
      let pt = try inferExpr(body, &inner, asConstraintHint: asConstraintHint)
      try unify(pt, TypedTypeVar(.bool))
      return TypedTypeVar(.bool)
    case .choose:
      guard let set = expr.set, let pattern = expr.pattern, pattern.kind == .name,
        let name = pattern.name, let body = expr.body
      else { throw TypedDecline() }
      let setTV = try inferExpr(set, &ctx, asConstraintHint: false)
      let elemTV = TypedTypeVar()
      try unify(setTV, TypedTypeVar(.set(elemTV)))
      if !setTV.find().hint.constantSetValues.isEmpty {
        elemTV.find().hint.scalarCandidates.append(contentsOf: setTV.find().hint.constantSetValues)
      }
      var inner = ctx
      inner.locals[name] = .variable(elemTV)
      let pt = try inferExpr(body, &inner, asConstraintHint: false)
      try unify(pt, TypedTypeVar(.bool))
      return elemTV
    case .setEnumeration:
      let elemTV = TypedTypeVar()
      let setTV = TypedTypeVar(.set(elemTV))
      var allConst = true
      var constVals: [Value] = []
      var recordTemplates: [[(String, TypedTypeVar)]] = []
      for el in expr.elements {
        let et = try inferExpr(el, &ctx, asConstraintHint: false)
        if !expr.elements.isEmpty {
          try unify(elemTV, et)
        }
        if let val = tryEvalConstant(el, locals: ctx.locals) {
          constVals.append(val)
          setTV.hint.scalarCandidates.append(val)
        } else {
          allConst = false
          if !et.find().hint.scalarCandidates.isEmpty {
            setTV.hint.scalarCandidates.append(contentsOf: et.find().hint.scalarCandidates)
          }
          if el.kind == .record {
            var tmpl: [(String, TypedTypeVar)] = []
            for f in el.fields {
              if let ft = try? inferExpr(f.value, &ctx, asConstraintHint: false) {
                tmpl.append((f.name, ft))
              }
            }
            recordTemplates.append(tmpl)
          }
        }
      }
      if allConst && !expr.elements.isEmpty {
        setTV.hint.constantSetValues = constVals
      }
      setTV.hint.recordTemplates.append(contentsOf: recordTemplates)
      return setTV
    case .tuple:
      if expr.elements.isEmpty { return TypedTypeVar(.seq(TypedTypeVar())) }
      var elems: [TypedTypeVar] = []
      for el in expr.elements {
        elems.append(try inferExpr(el, &ctx, asConstraintHint: false))
      }
      return TypedTypeVar(.tuple(elems))
    case .record:
      var fields: [String: TypedTypeVar] = [:]
      for f in expr.fields {
        let ft = try inferExpr(f.value, &ctx, asConstraintHint: false)
        fields[f.name] = ft
      }
      return TypedTypeVar(.record(fields))
    case .fieldAccess:
      guard let recExpr = expr.record, let fname = expr.field else { throw TypedDecline() }
      let recTV = try inferExpr(recExpr, &ctx, asConstraintHint: false)
      let resolved = recTV.find()
      switch resolved.kind {
      case .record(let fields):
        guard let ft = fields[fname] else { throw TypedDecline() }
        return ft
      case .openRecord(var fields):
        if let ft = fields[fname] { return ft }
        let ft = TypedTypeVar()
        fields[fname] = ft
        resolved.kind = .openRecord(fields)
        return ft
      case .unknown:
        let ft = TypedTypeVar()
        resolved.kind = .openRecord([fname: ft])
        return ft
      default:
        throw TypedDecline()
      }
    case .functionConstruction:
      guard expr.bounds.count == 1, expr.bounds[0].pattern.kind == .name,
        let name = expr.bounds[0].pattern.name
      else { throw TypedDecline() }
      let domExpr = expr.bounds[0].set
      guard let domVal = tryEvalConstant(domExpr, locals: ctx.locals),
        let domElems = evalSortedSet(domVal)
      else { throw TypedDecline() }
      let keyTV = TypedTypeVar()
      for el in domElems { try unify(keyTV, try typeOfConstantValue(el)) }
      var inner = ctx
      inner.locals[name] = .variable(keyTV)
      guard let body = expr.body else { throw TypedDecline() }
      let rngTV = try inferExpr(body, &inner, asConstraintHint: false)
      return TypedTypeVar(.function(domain: domElems, key: keyTV, range: rngTV))
    case .functionApplication:
      guard expr.args.count == 1, let fnExpr = expr.function else { throw TypedDecline() }
      let fnTV = try inferExpr(fnExpr, &ctx, asConstraintHint: false)
      let argTV = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
      switch fnTV.find().kind {
      case .function(_, let k, let r):
        try unify(k, argTV)
        return r
      case .seq(let elem):
        try unify(argTV, TypedTypeVar(.int))
        return elem
      case .tuple(let elems):
        try unify(argTV, TypedTypeVar(.int))
        let res = TypedTypeVar()
        for e in elems { try unify(res, e) }
        return res
      default:
        throw TypedDecline()
      }
    case .except:
      guard let fnExpr = expr.function else { throw TypedDecline() }
      let baseTV = try inferExpr(fnExpr, &ctx, asConstraintHint: false)
      for update in expr.updates {
        var curTV = baseTV
        for step in update.path {
          if step.kind == .field, let fname = step.name {
            guard case .record(let fields) = curTV.find().kind, let ft = fields[fname] else {
              throw TypedDecline()
            }
            curTV = ft
          } else if step.kind == .index, step.args.count == 1 {
            let keyTV = try inferExpr(step.args[0], &ctx, asConstraintHint: false)
            switch curTV.find().kind {
            case .function(_, let k, let r):
              try unify(k, keyTV)
              curTV = r
            case .seq(let elem):
              try unify(keyTV, TypedTypeVar(.int))
              curTV = elem
            default:
              throw TypedDecline()
            }
          } else {
            throw TypedDecline()
          }
        }
        var rhsCtx = ctx
        rhsCtx.atType = curTV
        let valTV = try inferExpr(update.value, &rhsCtx, asConstraintHint: false)
        try unify(curTV, valTV)
        curTV.find().hint.merge(from: valTV.find().hint)
      }
      return baseTV
    case .apply:
      guard let opName = expr.operatorName else { throw TypedDecline() }
      if ctx.locals[opName] == nil, let def = getDefinition(opName, environment),
        def.kind == .operatorDef
      {
        var inner = TypedInferContext(
          isInit: ctx.isInit, inPrime: ctx.inPrime, depth: ctx.depth + 1)
        for (p, arg) in zip(def.params, expr.args) {
          let argTV = try inferExpr(arg, &ctx, asConstraintHint: false)
          inner.locals[p.name] = .variable(argTV)
        }
        return try inferExpr(def.body, &inner, asConstraintHint: asConstraintHint)
      }
      let name = resolveBuiltinName(expr) ?? opName
      switch name {
      case "+", "-", "*", "\\div", "%", "^":
        let l = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        let r = try inferExpr(expr.args[1], &ctx, asConstraintHint: false)
        try unify(l, TypedTypeVar(.int))
        try unify(r, TypedTypeVar(.int))
        return TypedTypeVar(.int)
      case "-.":
        let a = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        try unify(a, TypedTypeVar(.int))
        return TypedTypeVar(.int)
      case "<", "<=", ">", ">=":
        let l = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        let r = try inferExpr(expr.args[1], &ctx, asConstraintHint: false)
        try unify(l, TypedTypeVar(.int))
        try unify(r, TypedTypeVar(.int))
        return TypedTypeVar(.bool)
      case "=", "#":
        let l = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        let r = try inferExpr(expr.args[1], &ctx, asConstraintHint: false)
        try unify(l, r)
        l.find().hint.merge(from: r.find().hint)
        return TypedTypeVar(.bool)
      case "~":
        let a = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        try unify(a, TypedTypeVar(.bool))
        return TypedTypeVar(.bool)
      case "=>", "<=>":
        let l = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        let r = try inferExpr(expr.args[1], &ctx, asConstraintHint: false)
        try unify(l, TypedTypeVar(.bool))
        try unify(r, TypedTypeVar(.bool))
        return TypedTypeVar(.bool)
      case "\\in", "\\notin":
        let lhs = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        if asConstraintHint && name == "\\in" {
          try recordMembershipHint(lhsTV: lhs, rhs: expr.args[1], ctx: &ctx)
        } else {
          if let rhsVal = tryEvalConstant(expr.args[1], locals: ctx.locals),
            let elems = evalSortedSet(rhsVal)
          {
            let root = lhs.find()
            if root.hint.constantSetValues.isEmpty {
              root.hint.constantSetValues = elems
              root.hint.hasConstantSuperset = true
            }
            root.hint.scalarCandidates.append(contentsOf: elems)
            if let first = elems.first, case .unknown = root.kind {
              try unify(root, try typeOfConstantValue(first))
            }
          } else {
            let rhs = try inferExpr(expr.args[1], &ctx, asConstraintHint: false)
            let elemTV = TypedTypeVar()
            try unify(rhs, TypedTypeVar(.set(elemTV)))
            if case .unknown = lhs.find().kind {
              try unify(lhs, elemTV)
            } else {
              try? unify(lhs, elemTV)
            }
          }
        }
        return TypedTypeVar(.bool)
      case "\\subseteq":
        let l = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        let r = try inferExpr(expr.args[1], &ctx, asConstraintHint: false)
        if asConstraintHint, let rhsVal = tryEvalConstant(expr.args[1], locals: ctx.locals),
          let elems = evalSortedSet(rhsVal)
        {
          l.find().hint.constantSetValues = elems
          l.find().hint.hasConstantSuperset = true
        }
        try unify(l, r)
        l.find().hint.merge(from: r.find().hint)
        return TypedTypeVar(.bool)
      case "\\cup", "\\cap", "\\":
        let l = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        let r = try inferExpr(expr.args[1], &ctx, asConstraintHint: false)
        try unify(l, r)
        l.find().hint.merge(from: r.find().hint)
        return l
      case "..":
        let l = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        let r = try inferExpr(expr.args[1], &ctx, asConstraintHint: false)
        try unify(l, TypedTypeVar(.int))
        try unify(r, TypedTypeVar(.int))
        let tv = TypedTypeVar(.set(TypedTypeVar(.int)))
        if let val = tryEvalConstant(expr, locals: ctx.locals), let elems = evalSortedSet(val) {
          tv.hint.constantSetValues = elems
          tv.hint.hasConstantSuperset = true
        }
        return tv
      case "Cardinality":
        let s = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        try unify(s, TypedTypeVar(.set(TypedTypeVar())))
        return TypedTypeVar(.int)
      case "Seq":
        let base = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        let seqTV = TypedTypeVar(.seq(TypedTypeVar()))
        let setTV = TypedTypeVar(.set(seqTV))
        try unify(base, TypedTypeVar(.set(TypedTypeVar())))
        return setTV
      case "Len":
        let s = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        try unify(s, TypedTypeVar(.seq(TypedTypeVar())))
        return TypedTypeVar(.int)
      case "Head":
        let s = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        let elem = TypedTypeVar()
        try unify(s, TypedTypeVar(.seq(elem)))
        return elem
      case "Tail":
        let s = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        try unify(s, TypedTypeVar(.seq(TypedTypeVar())))
        return s
      case "Append":
        let s = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        let v = try inferExpr(expr.args[1], &ctx, asConstraintHint: false)
        let elem = TypedTypeVar()
        try unify(s, TypedTypeVar(.seq(elem)))
        try unify(elem, v)
        elem.find().hint.merge(from: v.find().hint)
        return s
      case "SubSeq":
        let s = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        try unify(s, TypedTypeVar(.seq(TypedTypeVar())))
        try unify(try inferExpr(expr.args[1], &ctx, asConstraintHint: false), TypedTypeVar(.int))
        try unify(try inferExpr(expr.args[2], &ctx, asConstraintHint: false), TypedTypeVar(.int))
        return s
      case "\\o":
        let l = try inferExpr(expr.args[0], &ctx, asConstraintHint: false)
        let r = try inferExpr(expr.args[1], &ctx, asConstraintHint: false)
        try unify(l, TypedTypeVar(.seq(TypedTypeVar())))
        try unify(l, r)
        return l
      default:
        throw TypedDecline()
      }
    case .functionSet, .recordSet, .product:
      guard let val = tryEvalConstant(expr, locals: ctx.locals) else { throw TypedDecline() }
      return try typeOfConstantValue(val)
    case .unchanged:
      return TypedTypeVar(.bool)
    default:
      throw TypedDecline()
    }
  }

  // MARK: - Finalizing concrete TypedShapes

  private func dedupAndSortValues(_ raw: [Value]) throws -> [Value] {
    let arr = ValueArray()
    for val in raw { arr.push(val) }
    let sorted = try sortLikeTlc(arr)
    var out: [Value] = []
    out.reserveCapacity(sorted.length)
    for item in sorted {
      collectAtoms(from: item)
      out.append(item)
    }
    return out
  }

  private func finalizeShape(_ tv: TypedTypeVar, visited: Set<ObjectIdentifier>) throws
    -> TypedShape
  {
    let root = tv.find()
    let id = ObjectIdentifier(root)
    if visited.contains(id) { throw TypedDecline() }
    var nextVisited = visited
    nextVisited.insert(id)
    switch root.kind {
    case .unknown:
      throw TypedDecline()
    case .int:
      return .int
    case .bool:
      return .bool
    case .string:
      return .string
    case .model:
      return .model
    case .heteroRecord, .openRecord:
      throw TypedDecline()
    case .tuple(let elems):
      return .tuple(try elems.map { try finalizeShape($0, visited: nextVisited) })
    case .record(let fields):
      var pairs: [(String, TypedShape)] = []
      for (name, ftv) in fields {
        pairs.append((name, try finalizeShape(ftv, visited: nextVisited)))
      }
      return .record(makeCanonicalRecordFields(pairs))
    case .function(let domain, let keyTV, let rngTV):
      guard let domain else { throw TypedDecline() }
      let domShape = try finalizeShape(keyTV, visited: nextVisited)
      let rngShape = try finalizeShape(rngTV, visited: nextVisited)
      var domKeys: [Int64] = []
      var flatDomKeys = ContiguousArray<Int64>()
      for keyVal in domain {
        guard let encoded = domShape.encodeValue(keyVal, atoms: atoms, seqPool: nil) else {
          throw TypedDecline()
        }
        if encoded.count == 1 { domKeys.append(encoded[0]) }
        flatDomKeys.append(contentsOf: encoded)
      }
      var packedVals: [Value] = []
      var packedIDs: [Int64] = []
      var bitsPerEntry = 0
      if rngShape.isScalar && domain.count <= 16 {
        let candidates =
          !rngTV.find().hint.constantSetValues.isEmpty
          ? rngTV.find().hint.constantSetValues
          : rngTV.find().hint.scalarCandidates
        if !candidates.isEmpty {
          let unique = try dedupAndSortValues(candidates)
          if unique.count <= 256 {
            let bits = max(1, 64 - (max(1, unique.count - 1)).leadingZeroBitCount)
            if domain.count * bits <= 64 {
              var ok = true
              for val in unique {
                guard let encoded = rngShape.encodeValue(val, atoms: atoms, seqPool: nil)?.first
                else {
                  ok = false
                  break
                }
                packedVals.append(val)
                packedIDs.append(encoded)
              }
              if ok { bitsPerEntry = bits }
            }
          }
        }
      }
      let fnShape = TypedFunctionShape(
        domainShape: domShape,
        domainValues: domain,
        domainKeys: domKeys,
        flatDomainKeys: flatDomKeys,
        range: rngShape,
        packedRangeValues: packedVals,
        packedRangeIDs: packedIDs,
        bitsPerEntry: bitsPerEntry)
      return .function(fnShape)
    case .set(let elemTV):
      let universe: [Value]
      if root.hint.hasConstantSuperset && !root.hint.constantSetValues.isEmpty {
        universe = try dedupAndSortValues(root.hint.constantSetValues)
      } else {
        var collected: [Value] = root.hint.constantSetValues + root.hint.scalarCandidates
        for template in root.hint.recordTemplates {
          var fieldOptions: [[(String, Value)]] = [[]]
          for (fname, ftv) in template {
            let froot = ftv.find()
            let vals: [Value]
            if !froot.hint.constantSetValues.isEmpty {
              vals = try dedupAndSortValues(froot.hint.constantSetValues)
            } else if !froot.hint.scalarCandidates.isEmpty {
              vals = try dedupAndSortValues(froot.hint.scalarCandidates)
            } else {
              throw TypedDecline()
            }
            var expanded: [[(String, Value)]] = []
            for prefix in fieldOptions {
              for v in vals {
                if expanded.count >= 128 { throw TypedDecline() }
                var next = prefix
                next.append((fname, v))
                expanded.append(next)
              }
            }
            fieldOptions = expanded
          }
          for option in fieldOptions {
            let rec = try createRecord(option.map { (TlaString.get($0.0), $0.1) })
            collected.append(.object(rec))
          }
        }
        guard !collected.isEmpty else {
          // Empty constant set with typed element.
          let emptyShape = TypedSetShape(
            values: [], elementShapes: [], perElementShapeID: [], flatKeys: [],
            keyOffsets: [], keyLengths: [], recordShapeFields: [])
          return .bitSet(emptyShape)
        }
        universe = try dedupAndSortValues(collected)
      }
      _ = elemTV
      guard let setShape = makeTypedSetShape(from: universe, atoms: atoms, seqPool: nil) else {
        throw TypedDecline()
      }
      return setShape.isWide ? .bitSet128(setShape) : .bitSet(setShape)
    case .seq(let elemTV):
      let elemShape = try finalizeShape(elemTV, visited: nextVisited)
      let alphabetRaw =
        !root.hint.seqAlphabet.isEmpty
        ? root.hint.seqAlphabet
        : elemTV.find().hint.scalarCandidates
      if elemShape.isScalar && !alphabetRaw.isEmpty {
        let alphabet = try dedupAndSortValues(alphabetRaw)
        if alphabet.count <= 256 {
          let bits = alphabet.count <= 16 ? 4 : 8
          let maxLen = bits == 4 ? 15 : 7
          var ids: [Int64] = []
          var ok = true
          for val in alphabet {
            guard let id = elemShape.encodeValue(val, atoms: atoms, seqPool: nil)?.first else {
              ok = false
              break
            }
            ids.append(id)
          }
          if ok {
            let seqShape = TypedSeqShape(
              elementShape: elemShape,
              isPacked: true,
              bitsPerElement: bits,
              maxPackedLength: maxLen,
              alphabetValues: alphabet,
              alphabetIDs: ids)
            seqShapes.append(seqShape)
            return .smallSeq(seqShape)
          }
        }
      }
      let seqShape = TypedSeqShape(elementShape: elemShape, isPacked: false)
      seqShapes.append(seqShape)
      return .pooledSeq(seqShape)
    }
  }

  private func internSetShape(_ setShape: TypedSetShape) -> Int32 {
    if let existing = setShapes.firstIndex(where: { $0 == setShape }) {
      return Int32(existing)
    }
    let id = Int32(setShapes.count)
    setShapes.append(setShape)
    return id
  }

  private func internFnShape(_ fnShape: TypedFunctionShape) -> Int32 {
    if let existing = fnShapes.firstIndex(where: { $0 == fnShape }) {
      return Int32(existing)
    }
    let id = Int32(fnShapes.count)
    fnShapes.append(fnShape)
    return id
  }

  private func internSeqShape(_ seqShape: TypedSeqShape) -> Int32 {
    if let existing = seqShapes.firstIndex(where: { $0 == seqShape }) {
      return Int32(existing)
    }
    let id = Int32(seqShapes.count)
    seqShapes.append(seqShape)
    return id
  }

  private func internConstArray(_ values: [Int64]) -> Int32 {
    let id = Int32(constArrays.count)
    constArrays.append(values)
    return id
  }

  private func internFieldColumn(setShapeID: Int32, setShape: TypedSetShape, fieldName: String)
    throws -> Int32
  {
    let key = "\(setShapeID):\(fieldName)"
    if let existing = fieldColumnIndex[key] { return existing }
    guard let col = setShape.fieldColumns[fieldName] else { throw TypedDecline() }
    let lo = setShape.fieldPresentLo[fieldName] ?? 0
    let hi = setShape.fieldPresentHi[fieldName] ?? 0
    let idx = Int32(fieldColumns.count)
    fieldColumns.append(TypedFieldColumn(values: col, presentLo: lo, presentHi: hi))
    fieldColumnIndex[key] = idx
    return idx
  }

  // MARK: - Statement Compiler

  private func expandInvariantConjuncts(
    _ expr: Expression, seen: inout Set<ObjectIdentifier>
  ) -> [Expression] {
    if expr.kind == .and {
      return expr.operands.flatMap { expandInvariantConjuncts($0, seen: &seen) }
    }
    if expr.kind == .label, let body = expr.body {
      return expandInvariantConjuncts(body, seen: &seen)
    }
    if expr.kind == .identifier, let name = expr.name, varByName[name] == nil,
      let def = getDefinition(name, environment), def.kind == .operatorDef, def.params.isEmpty,
      seen.insert(ObjectIdentifier(def)).inserted
    {
      let expanded = expandInvariantConjuncts(def.body, seen: &seen)
      seen.remove(ObjectIdentifier(def))
      return expanded
    }
    return [expr]
  }

  private func collectReadVars(
    _ expr: Expression, locals: Set<String>, reads: inout UInt64,
    seen: inout Set<ObjectIdentifier>, depth: Int
  ) {
    if depth > 64 {
      reads = UInt64.max
      return
    }
    switch expr.kind {
    case .identifier:
      guard let name = expr.name, !locals.contains(name) else { return }
      if let idx = varByName[name] {
        reads |= UInt64(1) << idx
        return
      }
      if let def = getDefinition(name, environment), def.kind == .operatorDef, def.params.isEmpty {
        if seen.insert(ObjectIdentifier(def)).inserted {
          collectReadVars(def.body, locals: [], reads: &reads, seen: &seen, depth: depth + 1)
        }
      }
    case .apply:
      for arg in expr.args {
        collectReadVars(arg, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
      if let opName = expr.operatorName, !locals.contains(opName),
        let def = getDefinition(opName, environment), def.kind == .operatorDef
      {
        var inner = Set<String>()
        for p in def.params { inner.insert(p.name) }
        if seen.insert(ObjectIdentifier(def)).inserted {
          collectReadVars(def.body, locals: inner, reads: &reads, seen: &seen, depth: depth + 1)
        }
      }
    case .and, .or:
      for op in expr.operands {
        collectReadVars(op, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .ifThenElse:
      if let c = expr.condition {
        collectReadVars(c, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
      if let t = expr.consequent {
        collectReadVars(t, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
      if let e = expr.alternative {
        collectReadVars(e, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .caseOf:
      for arm in expr.arms {
        collectReadVars(arm.condition, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
        collectReadVars(arm.body, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
      if let o = expr.other {
        collectReadVars(o, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .letIn:
      var inner = locals
      for def in expr.definitions {
        var bLoc = inner
        for p in def.params { bLoc.insert(p.name) }
        collectReadVars(def.body, locals: bLoc, reads: &reads, seen: &seen, depth: depth + 1)
        inner.insert(def.name)
      }
      if let b = expr.body {
        collectReadVars(b, locals: inner, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .forall, .exists:
      var inner = locals
      for b in expr.bounds {
        collectReadVars(b.set, locals: inner, reads: &reads, seen: &seen, depth: depth + 1)
        if let n = b.pattern.name { inner.insert(n) }
      }
      if let b = expr.body {
        collectReadVars(b, locals: inner, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .choose:
      if let s = expr.set {
        collectReadVars(s, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
      var inner = locals
      if let n = expr.pattern?.name { inner.insert(n) }
      if let b = expr.body {
        collectReadVars(b, locals: inner, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .setEnumeration, .tuple:
      for el in expr.elements {
        collectReadVars(el, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .functionConstruction:
      var inner = locals
      for b in expr.bounds {
        collectReadVars(b.set, locals: inner, reads: &reads, seen: &seen, depth: depth + 1)
        if let n = b.pattern.name { inner.insert(n) }
      }
      if let b = expr.body {
        collectReadVars(b, locals: inner, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .functionSet:
      if let d = expr.domain {
        collectReadVars(d, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
      if let r = expr.range {
        collectReadVars(r, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .record, .recordSet:
      for f in expr.fields {
        collectReadVars(f.value, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .except:
      if let f = expr.function {
        collectReadVars(f, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
      for u in expr.updates {
        for s in u.path {
          for a in s.args {
            collectReadVars(a, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
          }
        }
        collectReadVars(u.value, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .functionApplication:
      if let f = expr.function {
        collectReadVars(f, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
      for a in expr.args {
        collectReadVars(a, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .fieldAccess:
      if let r = expr.record {
        collectReadVars(r, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .label:
      if let b = expr.body {
        collectReadVars(b, locals: locals, reads: &reads, seen: &seen, depth: depth + 1)
      }
    case .prime, .unchanged:
      reads = UInt64.max
    default:
      reads = UInt64.max
    }
  }

  private func compileStmtList(
    _ exprs: [Expression],
    isInit: Bool,
    assigned: inout UInt64,
    modified: UInt64,
    ctx: TypedCompileContext
  ) throws -> (Int32, Int32) {
    let flattened = flattenConjunctions(exprs)
    var built: [TypedStmt] = []
    try compileRemaining(
      flattened, index: 0, isInit: isInit, assigned: &assigned, modified: modified, ctx: ctx,
      into: &built)
    let start = Int32(stmts.count)
    stmts.append(contentsOf: built)
    return (start, Int32(stmts.count))
  }

  private func flattenConjunctions(_ exprs: [Expression]) -> [Expression] {
    var result: [Expression] = []
    for expr in exprs {
      if expr.kind == .and {
        result.append(contentsOf: flattenConjunctions(expr.operands))
      } else if expr.kind == .label, let body = expr.body {
        result.append(contentsOf: flattenConjunctions([body]))
      } else {
        result.append(expr)
      }
    }
    return result
  }

  private func compileRemaining(
    _ exprs: [Expression],
    index: Int,
    isInit: Bool,
    assigned: inout UInt64,
    modified: UInt64,
    ctx: TypedCompileContext,
    into out: inout [TypedStmt]
  ) throws {
    if index >= exprs.count {
      out.append(TypedStmt(.emit, imm: Int64(bitPattern: isInit ? UInt64.max : modified)))
      return
    }
    var exprCtx = ctx
    exprCtx.assigned = assigned
    exprCtx.isInit = isInit
    let allVarsMask: UInt64 =
      variables.count == 64 ? UInt64.max : (UInt64(1) << variables.count) - 1
    let expr = exprs[index]
    let rest = Array(exprs[(index + 1)...])
    switch expr.kind {
    case .and:
      try compileRemaining(
        flattenConjunctions(expr.operands) + rest, index: 0, isInit: isInit,
        assigned: &assigned, modified: modified, ctx: exprCtx, into: &out)
    case .label:
      guard let body = expr.body else { throw TypedDecline() }
      try compileRemaining(
        [body] + rest, index: 0, isInit: isInit, assigned: &assigned, modified: modified,
        ctx: exprCtx, into: &out)
    case .or:
      if isInit && assigned == allVarsMask {
        let guardExpr = try compileExpr(expr, ctx: exprCtx, expectedShape: .bool)
        guard case .scalar(.bool) = guardExpr.kind else { throw TypedDecline() }
        out.append(
          TypedStmt(
            .evalGuard, codeStart: guardExpr.start, codeEnd: guardExpr.end, reg: guardExpr.reg))
        try compileRemaining(
          exprs, index: index + 1, isInit: isInit, assigned: &assigned, modified: modified,
          ctx: exprCtx, into: &out)
        return
      }
      var branchRanges: [(Int32, Int32)] = []
      var allAssigned: UInt64?
      for op in expr.operands {
        var bAssigned = assigned
        let (bStart, bEnd) = try compileStmtList(
          [op] + rest, isInit: isInit, assigned: &bAssigned, modified: modified, ctx: exprCtx)
        branchRanges.append((bStart, bEnd))
        allAssigned = allAssigned.map { $0 & bAssigned } ?? bAssigned
      }
      if let allAssigned { assigned = allAssigned }
      guard !branchRanges.isEmpty else { return }
      if branchRanges.count == 1 {
        let (s, e) = branchRanges[0]
        out.append(contentsOf: stmts[Int(s)..<Int(e)])
        return
      }
      guard var cur = branchRanges.last else { return }
      for idx in stride(from: branchRanges.count - 2, through: 0, by: -1) {
        let left = branchRanges[idx]
        if idx == 0 {
          out.append(
            TypedStmt(
              .branch,
              childAStart: left.0, childAEnd: left.1,
              childBStart: cur.0, childBEnd: cur.1))
        } else {
          let nodeIdx = appendStmt(
            TypedStmt(
              .branch,
              childAStart: left.0, childAEnd: left.1,
              childBStart: cur.0, childBEnd: cur.1))
          cur = (nodeIdx, nodeIdx + 1)
        }
      }
    case .ifThenElse:
      guard let condExpr = expr.condition, let consExpr = expr.consequent,
        let altExpr = expr.alternative
      else { throw TypedDecline() }
      let cond = try compileExpr(condExpr, ctx: exprCtx, expectedShape: .bool)
      guard case .scalar(.bool) = cond.kind else { throw TypedDecline() }
      var tAssigned = assigned
      let (tStart, tEnd) = try compileStmtList(
        [consExpr] + rest, isInit: isInit, assigned: &tAssigned, modified: modified, ctx: exprCtx)
      var fAssigned = assigned
      let (fStart, fEnd) = try compileStmtList(
        [altExpr] + rest, isInit: isInit, assigned: &fAssigned, modified: modified, ctx: exprCtx)
      assigned = tAssigned & fAssigned
      out.append(
        TypedStmt(
          .ifElse,
          codeStart: cond.start, codeEnd: cond.end, reg: cond.reg,
          childAStart: tStart, childAEnd: tEnd,
          childBStart: fStart, childBEnd: fEnd))
    case .exists:
      if isInit && assigned == allVarsMask {
        let guardExpr = try compileExpr(expr, ctx: exprCtx, expectedShape: .bool)
        guard case .scalar(.bool) = guardExpr.kind else { throw TypedDecline() }
        out.append(
          TypedStmt(
            .evalGuard, codeStart: guardExpr.start, codeEnd: guardExpr.end, reg: guardExpr.reg))
        try compileRemaining(
          exprs, index: index + 1, isInit: isInit, assigned: &assigned, modified: modified,
          ctx: exprCtx, into: &out)
        return
      }
      guard let body = expr.body else { throw TypedDecline() }
      try compileExistsStmt(
        bounds: expr.bounds, boundIdx: expr.bounds.count - 1, predicate: body, rest: rest,
        isInit: isInit, assigned: &assigned, modified: modified, ctx: exprCtx, into: &out)
    case .letIn:
      var inner = exprCtx
      for def in expr.definitions {
        if def.params.isEmpty {
          let compiled = try compileExpr(def.body, ctx: inner, expectedShape: nil)
          inner.locals[def.name] = .value(
            reg: compiled.reg, kind: compiled.kind, wordCount: compiled.wordCount, typeVar: nil)
          let oneReg = allocConstOne()
          let endWithOne = currentCodePC()
          out.append(
            TypedStmt(.evalGuard, codeStart: compiled.start, codeEnd: endWithOne, reg: oneReg))
        } else {
          inner.locals[def.name] = .param(expr: def.body, scope: inner.locals)
        }
      }
      guard let body = expr.body else { throw TypedDecline() }
      try compileRemaining(
        [body] + rest, index: 0, isInit: isInit, assigned: &assigned, modified: modified,
        ctx: inner, into: &out)
    case .unchanged:
      guard !isInit, let target = expr.expression else { throw TypedDecline() }
      let vars = try extractUnchangedVars(target)
      for varIdx in vars {
        let bit = UInt64(1) << varIdx
        let shape = layout.shapes[varIdx]
        if (assigned & bit) != 0 {
          throw TypedDecline()
        } else {
          out.append(
            TypedStmt(.unchangedVar, target: Int32(varIdx), secondary: Int32(shape.wordCount)))
          assigned |= bit
        }
      }
      try compileRemaining(
        exprs, index: index + 1, isInit: isInit, assigned: &assigned, modified: modified,
        ctx: exprCtx, into: &out)
    case .apply:
      guard let opName = expr.operatorName else { throw TypedDecline() }
      if exprCtx.locals[opName] == nil, let def = getDefinition(opName, environment),
        def.kind == .operatorDef
      {
        var inner = TypedCompileContext(
          isPrimedAllowed: exprCtx.isPrimedAllowed, inlineDepth: exprCtx.inlineDepth + 1,
          assigned: assigned, isInit: isInit)
        if inner.inlineDepth > 32 { throw TypedDecline() }
        for (p, arg) in zip(def.params, expr.args) {
          inner.locals[p.name] = .param(expr: arg, scope: exprCtx.locals)
        }
        try compileRemaining(
          [def.body] + rest, index: 0, isInit: isInit, assigned: &assigned, modified: modified,
          ctx: inner, into: &out)
        return
      }
      let name = resolveBuiltinName(expr) ?? opName
      if name == "=", expr.args.count == 2,
        let varIdx = targetVarIndex(expr.args[0], isInit: isInit)
      {
        let shape = layout.shapes[varIdx]
        let bit = UInt64(1) << varIdx
        let isIdentityCopy =
          !isInit && expr.args[1].kind == .identifier && expr.args[1].name == variables[varIdx]
          && exprCtx.locals[variables[varIdx]] == nil
        let nextModified = isIdentityCopy ? modified : (modified | bit)
        let rhs = try compileExpr(expr.args[1], ctx: exprCtx, expectedShape: shape)
        guard rhs.kind.shape == shape else { throw TypedDecline() }
        if (assigned & bit) != 0 {
          out.append(
            TypedStmt(
              isInit ? .checkVarEqual : .checkNextVarEqual,
              codeStart: rhs.start, codeEnd: rhs.end, reg: rhs.reg,
              target: Int32(varIdx), secondary: Int32(shape.wordCount)))
        } else if isIdentityCopy {
          out.append(
            TypedStmt(.unchangedVar, target: Int32(varIdx), secondary: Int32(shape.wordCount)))
          assigned |= bit
        } else {
          out.append(
            TypedStmt(
              isInit ? .assignVar : .assignNextVar,
              codeStart: rhs.start, codeEnd: rhs.end, reg: rhs.reg,
              target: Int32(varIdx), secondary: Int32(shape.wordCount)))
          assigned |= bit
        }
        try compileRemaining(
          exprs, index: index + 1, isInit: isInit, assigned: &assigned, modified: nextModified,
          ctx: exprCtx, into: &out)
        return
      }
      if name == "\\in", expr.args.count == 2,
        let varIdx = targetVarIndex(expr.args[0], isInit: isInit)
      {
        let shape = layout.shapes[varIdx]
        let bit = UInt64(1) << varIdx
        if (assigned & bit) == 0 {
          let elemReg = allocRegs(shape.wordCount)
          var bodyOut: [TypedStmt] = []
          bodyOut.append(
            TypedStmt(
              isInit ? .assignVar : .assignNextVar,
              codeStart: 0, codeEnd: 0, reg: elemReg,
              target: Int32(varIdx), secondary: Int32(shape.wordCount)))
          var bodyAssigned = assigned | bit
          let (bStart, bEnd) = try compileLoopBody(
            prefix: bodyOut, rest: rest, isInit: isInit, assigned: &bodyAssigned,
            modified: modified | bit, ctx: exprCtx)
          assigned = bodyAssigned
          out.append(
            try makeLoopStmt(
              setExpr: expr.args[1], elemReg: elemReg, elemShape: shape,
              bodyStart: bStart, bodyEnd: bEnd, ctx: exprCtx))
          return
        }
      }
      let guardExpr = try compileExpr(expr, ctx: exprCtx, expectedShape: .bool)
      guard case .scalar(.bool) = guardExpr.kind else { throw TypedDecline() }
      out.append(
        TypedStmt(
          .evalGuard, codeStart: guardExpr.start, codeEnd: guardExpr.end, reg: guardExpr.reg))
      try compileRemaining(
        exprs, index: index + 1, isInit: isInit, assigned: &assigned, modified: modified,
        ctx: exprCtx, into: &out)
    case .identifier:
      if let name = expr.name, exprCtx.locals[name] == nil, varByName[name] == nil,
        let def = getDefinition(name, environment), def.kind == .operatorDef, def.params.isEmpty
      {
        let inner = TypedCompileContext(
          isPrimedAllowed: exprCtx.isPrimedAllowed, inlineDepth: exprCtx.inlineDepth + 1,
          assigned: assigned, isInit: isInit)
        if inner.inlineDepth > 32 { throw TypedDecline() }
        try compileRemaining(
          [def.body] + rest, index: 0, isInit: isInit, assigned: &assigned, modified: modified,
          ctx: inner, into: &out)
        return
      }
      let guardExpr = try compileExpr(expr, ctx: exprCtx, expectedShape: .bool)
      guard case .scalar(.bool) = guardExpr.kind else { throw TypedDecline() }
      out.append(
        TypedStmt(
          .evalGuard, codeStart: guardExpr.start, codeEnd: guardExpr.end, reg: guardExpr.reg))
      try compileRemaining(
        exprs, index: index + 1, isInit: isInit, assigned: &assigned, modified: modified,
        ctx: exprCtx, into: &out)
    default:
      let guardExpr = try compileExpr(expr, ctx: exprCtx, expectedShape: .bool)
      guard case .scalar(.bool) = guardExpr.kind else { throw TypedDecline() }
      out.append(
        TypedStmt(
          .evalGuard, codeStart: guardExpr.start, codeEnd: guardExpr.end, reg: guardExpr.reg))
      try compileRemaining(
        exprs, index: index + 1, isInit: isInit, assigned: &assigned, modified: modified,
        ctx: exprCtx, into: &out)
    }
  }

  private func allocConstOne() -> Int32 {
    let reg = allocRegs(1)
    emit(TypedInst(.loadConst, dst: reg, imm: 1))
    return reg
  }

  private func compileLoopBody(
    prefix: [TypedStmt], rest: [Expression], isInit: Bool, assigned: inout UInt64,
    modified: UInt64, ctx: TypedCompileContext
  ) throws -> (Int32, Int32) {
    var built = prefix
    try compileRemaining(
      flattenConjunctions(rest), index: 0, isInit: isInit, assigned: &assigned,
      modified: modified, ctx: ctx, into: &built)
    let start = Int32(stmts.count)
    stmts.append(contentsOf: built)
    return (start, Int32(stmts.count))
  }

  private func compileExistsStmt(
    bounds: [Bound], boundIdx: Int, predicate: Expression, rest: [Expression],
    isInit: Bool, assigned: inout UInt64, modified: UInt64, ctx: TypedCompileContext,
    into out: inout [TypedStmt]
  ) throws {
    if boundIdx < 0 {
      try compileRemaining(
        [predicate] + rest, index: 0, isInit: isInit, assigned: &assigned,
        modified: modified, ctx: ctx, into: &out)
      return
    }
    let bound = bounds[boundIdx]
    guard bound.pattern.kind == .name, let name = bound.pattern.name else { throw TypedDecline() }
    let elemReg = allocRegs(1)
    let setInfo = try describeIterationSet(bound.set, ctx: ctx)
    var inner = ctx
    inner.locals[name] = .value(reg: elemReg, kind: setInfo.elemKind, wordCount: 1, typeVar: nil)
    var bodyBuilt: [TypedStmt] = []
    var bodyAssigned = assigned
    try compileExistsStmt(
      bounds: bounds, boundIdx: boundIdx - 1, predicate: predicate, rest: rest,
      isInit: isInit, assigned: &bodyAssigned, modified: modified, ctx: inner, into: &bodyBuilt)
    assigned = bodyAssigned
    let bStart = Int32(stmts.count)
    stmts.append(contentsOf: bodyBuilt)
    let bEnd = Int32(stmts.count)
    out.append(try makeLoopStmt(from: setInfo, elemReg: elemReg, bodyStart: bStart, bodyEnd: bEnd))
  }

  private func extractUnchangedVars(_ expr: Expression) throws -> [Int] {
    if expr.kind == .identifier, let name = expr.name, let idx = varByName[name] {
      return [idx]
    }
    if expr.kind == .tuple {
      var vars: [Int] = []
      for elem in expr.elements {
        vars.append(contentsOf: try extractUnchangedVars(elem))
      }
      return vars
    }
    throw TypedDecline()
  }

  private enum IterationSetDesc {
    case constArray(arrayID: Int32, elemKind: TypedExprValueKind)
    case bitSet(start: Int32, end: Int32, reg: Int32, setShapeID: Int32, setShape: TypedSetShape)
    case bitSet128(start: Int32, end: Int32, reg: Int32, setShapeID: Int32, setShape: TypedSetShape)
    case range(start: Int32, end: Int32, loReg: Int32, hiReg: Int32)
    case dynScalarSet(start: Int32, end: Int32, baseReg: Int32, elemShape: TypedShape)

    var elemKind: TypedExprValueKind {
      switch self {
      case .constArray(_, let k): return k
      case .bitSet(_, _, _, let sid, let s):
        if s.isHomogeneous && s.elementShapes[0].isScalar { return .scalar(s.elementShapes[0]) }
        return .bitSetElement(setShapeID: sid, setShape: s)
      case .bitSet128(_, _, _, let sid, let s):
        if s.isHomogeneous && s.elementShapes[0].isScalar { return .scalar(s.elementShapes[0]) }
        return .bitSetElement(setShapeID: sid, setShape: s)
      case .range: return .scalar(.int)
      case .dynScalarSet(_, _, _, let sh): return .scalar(sh)
      }
    }
  }

  private func describeIterationSet(
    _ setExpr: Expression, ctx: TypedCompileContext
  ) throws -> IterationSetDesc {
    if let val = tryEvalConstant(setExpr, locals: [:]),
      let elems = evalSortedSet(val)
    {
      if elems.isEmpty {
        return .constArray(arrayID: internConstArray([]), elemKind: .scalar(.int))
      }
      if let setShape = makeTypedSetShape(from: elems, atoms: atoms, seqPool: nil),
        setShape.isHomogeneous, setShape.elementShapes[0].isScalar
      {
        let arrID = internConstArray(Array(setShape.flatKeys))
        return .constArray(arrayID: arrID, elemKind: .scalar(setShape.elementShapes[0]))
      }
      throw TypedDecline()
    }
    if setExpr.kind == .apply, resolveBuiltinName(setExpr) == "..", setExpr.args.count == 2 {
      let loStart = currentCodePC()
      let lo = try compileExprIntoStream(setExpr.args[0], ctx: ctx, expectedShape: .int)
      let hi = try compileExprIntoStream(setExpr.args[1], ctx: ctx, expectedShape: .int)
      let loEnd = currentCodePC()
      return .range(start: loStart, end: loEnd, loReg: lo.reg, hiReg: hi.reg)
    }
    if setExpr.kind == .setEnumeration, !setExpr.elements.isEmpty {
      let start = currentCodePC()
      var elemRegs: [Int32] = []
      var elemShape: TypedShape?
      for el in setExpr.elements {
        let compiled = try compileExprIntoStream(el, ctx: ctx, expectedShape: elemShape)
        guard case .scalar(let sh) = compiled.kind else { throw TypedDecline() }
        if elemShape == nil { elemShape = sh }
        guard elemShape == sh else { throw TypedDecline() }
        elemRegs.append(compiled.reg)
      }
      let firstReg = allocRegs(elemRegs.count)
      for (i, r) in elemRegs.enumerated() {
        emit(TypedInst(.loadReg, dst: firstReg + Int32(i), a: r))
      }
      let outBase = allocRegs(elemRegs.count + 1)
      emit(TypedInst(.dynSetBuildScalar, dst: outBase, a: firstReg, b: Int32(elemRegs.count)))
      let end = currentCodePC()
      guard let resolvedElemShape = elemShape else { throw TypedDecline() }
      return .dynScalarSet(start: start, end: end, baseReg: outBase, elemShape: resolvedElemShape)
    }
    let compiled = try compileExpr(setExpr, ctx: ctx, expectedShape: nil)
    switch compiled.kind {
    case .composite(.bitSet(let s)):
      return .bitSet(
        start: compiled.start, end: compiled.end, reg: compiled.reg,
        setShapeID: internSetShape(s), setShape: s)
    case .composite(.bitSet128(let s)):
      return .bitSet128(
        start: compiled.start, end: compiled.end, reg: compiled.reg,
        setShapeID: internSetShape(s), setShape: s)
    default:
      throw TypedDecline()
    }
  }

  private func makeLoopStmt(
    from info: IterationSetDesc, elemReg: Int32, bodyStart: Int32, bodyEnd: Int32
  ) throws -> TypedStmt {
    switch info {
    case .constArray(let arrID, _):
      return TypedStmt(
        .loopConstSet, auxReg: elemReg,
        childAStart: bodyStart, childAEnd: bodyEnd, imm: Int64(arrID))
    case .bitSet(let s, let e, let reg, let sid, let shape):
      let imm = shape.isHomogeneous && shape.elementShapes[0].isScalar ? Int64(sid) : -1
      return TypedStmt(
        .loopBitSet, codeStart: s, codeEnd: e, reg: reg, auxReg: elemReg,
        childAStart: bodyStart, childAEnd: bodyEnd, imm: imm)
    case .bitSet128(let s, let e, let reg, let sid, let shape):
      let imm = shape.isHomogeneous && shape.elementShapes[0].isScalar ? Int64(sid) : -1
      return TypedStmt(
        .loopBitSet128, codeStart: s, codeEnd: e, reg: reg, auxReg: elemReg,
        childAStart: bodyStart, childAEnd: bodyEnd, imm: imm)
    case .range(let s, let e, let loReg, let hiReg):
      return TypedStmt(
        .loopRange, codeStart: s, codeEnd: e, reg: loReg, auxReg: elemReg,
        target: hiReg, childAStart: bodyStart, childAEnd: bodyEnd)
    case .dynScalarSet(let s, let e, let baseReg, _):
      return TypedStmt(
        .loopDynSet, codeStart: s, codeEnd: e, reg: baseReg, auxReg: elemReg,
        childAStart: bodyStart, childAEnd: bodyEnd)
    }
  }

  private func makeLoopStmt(
    setExpr: Expression, elemReg: Int32, elemShape: TypedShape,
    bodyStart: Int32, bodyEnd: Int32, ctx: TypedCompileContext
  ) throws -> TypedStmt {
    let info = try describeIterationSet(setExpr, ctx: ctx)
    guard elemShape.wordCount == 1 else { throw TypedDecline() }
    return try makeLoopStmt(from: info, elemReg: elemReg, bodyStart: bodyStart, bodyEnd: bodyEnd)
  }

  // MARK: - Expression Bytecode Compiler

  private func compileExpr(
    _ expr: Expression, ctx: TypedCompileContext, expectedShape: TypedShape?
  ) throws -> TypedCompiledExpr {
    let start = currentCodePC()
    let compiled = try compileExprIntoStream(expr, ctx: ctx, expectedShape: expectedShape)
    let end = currentCodePC()
    return TypedCompiledExpr(
      start: start, end: end, reg: compiled.reg, kind: compiled.kind, wordCount: compiled.wordCount)
  }

  private func compileExprIntoStream(
    _ expr: Expression, ctx: TypedCompileContext, expectedShape: TypedShape?
  ) throws -> (reg: Int32, kind: TypedExprValueKind, wordCount: Int) {
    switch expr.kind {
    case .number:
      guard let n = Int(exactly: expr.value), isTlcInteger(n) else { throw TypedDecline() }
      let reg = allocRegs(1)
      emit(TypedInst(.loadConst, dst: reg, imm: Int64(n)))
      return (reg, .scalar(.int), 1)
    case .string:
      let id = Int64(atoms.internString(expr.stringValue ?? ""))
      let reg = allocRegs(1)
      emit(TypedInst(.loadConst, dst: reg, imm: id))
      return (reg, .scalar(.string), 1)
    case .exceptAt:
      guard let binding = ctx.atBinding,
        case .value(let reg, let kind, let wc, _) = binding
      else { throw TypedDecline() }
      return (reg, kind, wc)
    case .identifier:
      guard let name = expr.name else { throw TypedDecline() }
      if let local = ctx.locals[name] {
        switch local {
        case .value(let reg, let kind, let wc, _):
          return (reg, kind, wc)
        case .param(let pExpr, let pScope):
          var inner = ctx
          inner.locals = pScope
          return try compileExprIntoStream(pExpr, ctx: inner, expectedShape: expectedShape)
        case .constant(let val, _):
          return try emitConstantValue(val, expectedShape: expectedShape)
        }
      }
      if let varIdx = varByName[name] {
        if ctx.isInit || ctx.inPrime {
          guard (ctx.assigned & (UInt64(1) << varIdx)) != 0 else { throw TypedDecline() }
        }
        let shape = layout.shapes[varIdx]
        let reg = allocRegs(shape.wordCount)
        emit(
          TypedInst(
            ctx.inPrime ? .loadNextVar : .loadVar,
            dst: reg, a: Int32(varIdx), b: Int32(shape.wordCount)))
        return (reg, shape.isScalar ? .scalar(shape) : .composite(shape), shape.wordCount)
      }
      if name == "TRUE" || name == "FALSE" {
        let reg = allocRegs(1)
        emit(TypedInst(.loadConst, dst: reg, imm: name == "TRUE" ? 1 : 0))
        return (reg, .scalar(.bool), 1)
      }
      if let builtin = getBuiltin(name, environment) {
        if builtin.name == "TRUE" || builtin.name == "FALSE" {
          let reg = allocRegs(1)
          emit(TypedInst(.loadConst, dst: reg, imm: builtin.name == "TRUE" ? 1 : 0))
          return (reg, .scalar(.bool), 1)
        }
        if builtin.name == "BOOLEAN", let expectedShape {
          return try emitConstantValue(
            .object(createSortedSet(ValueArray([.boolean(false), .boolean(true)]))),
            expectedShape: expectedShape)
        }
        throw TypedDecline()
      }
      if environment.constants.has(name),
        let val = tryEvalConstant(expr, locals: [:])
      {
        return try emitConstantValue(val, expectedShape: expectedShape)
      }
      if let def = getDefinition(name, environment), def.kind == .operatorDef, def.params.isEmpty {
        if let val = tryEvalConstant(expr, locals: [:]) {
          return try emitConstantValue(val, expectedShape: expectedShape)
        }
        var inner = ctx
        inner.locals = [:]
        inner.inlineDepth += 1
        if inner.inlineDepth > 32 { throw TypedDecline() }
        return try compileExprIntoStream(def.body, ctx: inner, expectedShape: expectedShape)
      }
      throw TypedDecline()
    case .prime:
      guard ctx.isPrimedAllowed, let innerExpr = expr.expression else { throw TypedDecline() }
      var inner = ctx
      inner.inPrime = true
      return try compileExprIntoStream(innerExpr, ctx: inner, expectedShape: expectedShape)
    case .label:
      guard let body = expr.body else { throw TypedDecline() }
      return try compileExprIntoStream(body, ctx: ctx, expectedShape: expectedShape)
    case .and:
      let dst = allocRegs(1)
      var falseJumps: [Int32] = []
      for op in expr.operands {
        let part = try compileExprIntoStream(op, ctx: ctx, expectedShape: .bool)
        guard case .scalar(.bool) = part.kind else { throw TypedDecline() }
        emit(TypedInst(.loadReg, dst: dst, a: part.reg))
        let jmp = currentCodePC()
        emit(TypedInst(.jumpIfFalse, a: dst))
        falseJumps.append(jmp)
      }
      let end = currentCodePC()
      for jmp in falseJumps { patchJump(at: jmp, to: end) }
      return (dst, .scalar(.bool), 1)
    case .or:
      let dst = allocRegs(1)
      var trueJumps: [Int32] = []
      for op in expr.operands {
        let part = try compileExprIntoStream(op, ctx: ctx, expectedShape: .bool)
        guard case .scalar(.bool) = part.kind else { throw TypedDecline() }
        emit(TypedInst(.loadReg, dst: dst, a: part.reg))
        let jmp = currentCodePC()
        emit(TypedInst(.jumpIfTrue, a: dst))
        trueJumps.append(jmp)
      }
      let end = currentCodePC()
      for jmp in trueJumps { patchJump(at: jmp, to: end) }
      return (dst, .scalar(.bool), 1)
    case .ifThenElse:
      guard let condExpr = expr.condition, let consExpr = expr.consequent,
        let altExpr = expr.alternative
      else { throw TypedDecline() }
      let cond = try compileExprIntoStream(condExpr, ctx: ctx, expectedShape: .bool)
      guard case .scalar(.bool) = cond.kind else { throw TypedDecline() }
      let elseJump = currentCodePC()
      emit(TypedInst(.jumpIfFalse, a: cond.reg))
      let thenVal = try compileExprIntoStream(consExpr, ctx: ctx, expectedShape: expectedShape)
      let dst = allocRegs(thenVal.wordCount)
      if thenVal.wordCount == 1 {
        emit(TypedInst(.loadReg, dst: dst, a: thenVal.reg))
      } else {
        emit(TypedInst(.copyWords, dst: dst, a: thenVal.reg, c: Int32(thenVal.wordCount)))
      }
      let endJump = currentCodePC()
      emit(TypedInst(.jump))
      patchJump(at: elseJump, to: currentCodePC())
      let elseVal = try compileExprIntoStream(
        altExpr, ctx: ctx, expectedShape: expectedShape ?? thenVal.kind.shape)
      guard elseVal.kind.shape == thenVal.kind.shape, elseVal.wordCount == thenVal.wordCount else {
        throw TypedDecline()
      }
      if elseVal.wordCount == 1 {
        emit(TypedInst(.loadReg, dst: dst, a: elseVal.reg))
      } else {
        emit(TypedInst(.copyWords, dst: dst, a: elseVal.reg, c: Int32(elseVal.wordCount)))
      }
      patchJump(at: endJump, to: currentCodePC())
      return (dst, thenVal.kind, thenVal.wordCount)
    case .caseOf:
      guard let firstArm = expr.arms.first else { throw TypedDecline() }
      let firstCond = try compileExprIntoStream(firstArm.condition, ctx: ctx, expectedShape: .bool)
      var nextArmJump = currentCodePC()
      emit(TypedInst(.jumpIfFalse, a: firstCond.reg))
      let firstBody = try compileExprIntoStream(
        firstArm.body, ctx: ctx, expectedShape: expectedShape)
      let dst = allocRegs(firstBody.wordCount)
      emitCopy(dst: dst, src: firstBody.reg, count: firstBody.wordCount)
      var endJumps: [Int32] = [currentCodePC()]
      emit(TypedInst(.jump))
      for arm in expr.arms.dropFirst() {
        patchJump(at: nextArmJump, to: currentCodePC())
        let c = try compileExprIntoStream(arm.condition, ctx: ctx, expectedShape: .bool)
        nextArmJump = currentCodePC()
        emit(TypedInst(.jumpIfFalse, a: c.reg))
        let b = try compileExprIntoStream(
          arm.body, ctx: ctx, expectedShape: expectedShape ?? firstBody.kind.shape)
        guard b.kind.shape == firstBody.kind.shape, b.wordCount == firstBody.wordCount else {
          throw TypedDecline()
        }
        emitCopy(dst: dst, src: b.reg, count: b.wordCount)
        endJumps.append(currentCodePC())
        emit(TypedInst(.jump))
      }
      patchJump(at: nextArmJump, to: currentCodePC())
      if let other = expr.other {
        let o = try compileExprIntoStream(
          other, ctx: ctx, expectedShape: expectedShape ?? firstBody.kind.shape)
        guard o.kind.shape == firstBody.kind.shape, o.wordCount == firstBody.wordCount else {
          throw TypedDecline()
        }
        emitCopy(dst: dst, src: o.reg, count: o.wordCount)
      } else {
        emit(TypedInst(.deopt))
      }
      let end = currentCodePC()
      for j in endJumps { patchJump(at: j, to: end) }
      return (dst, firstBody.kind, firstBody.wordCount)
    case .letIn:
      var inner = ctx
      for def in expr.definitions {
        if def.params.isEmpty {
          let val = try compileExprIntoStream(def.body, ctx: inner, expectedShape: nil)
          inner.locals[def.name] = .value(
            reg: val.reg, kind: val.kind, wordCount: val.wordCount, typeVar: nil)
        } else {
          inner.locals[def.name] = .param(expr: def.body, scope: inner.locals)
        }
      }
      guard let body = expr.body else { throw TypedDecline() }
      return try compileExprIntoStream(body, ctx: inner, expectedShape: expectedShape)
    case .forall, .exists:
      guard let body = expr.body else { throw TypedDecline() }
      return try compileQuantifierExpr(
        bounds: expr.bounds, boundIdx: 0, predicate: body,
        isForall: expr.kind == .forall, ctx: ctx)
    case .choose:
      guard let set = expr.set, let pattern = expr.pattern, pattern.kind == .name,
        let name = pattern.name, let body = expr.body
      else { throw TypedDecline() }
      let info = try describeIterationSet(set, ctx: ctx)
      let elemReg = allocRegs(1)
      var inner = ctx
      inner.locals[name] = .value(reg: elemReg, kind: info.elemKind, wordCount: 1, typeVar: nil)
      let (loopInit, exitPC) = try emitInlineLoopHeader(info, elemReg: elemReg)
      let cond = try compileExprIntoStream(body, ctx: inner, expectedShape: .bool)
      guard case .scalar(.bool) = cond.kind else { throw TypedDecline() }
      let foundJump = currentCodePC()
      emit(TypedInst(.jumpIfTrue, a: cond.reg))
      emit(TypedInst(.jump, imm: Int64(loopInit)))
      patchJump(at: exitPC, to: currentCodePC())
      emit(TypedInst(.deopt))
      patchJump(at: foundJump, to: currentCodePC())
      let dst = allocRegs(1)
      emit(TypedInst(.loadReg, dst: dst, a: elemReg))
      return (dst, info.elemKind, 1)
    case .setEnumeration:
      if expr.elements.isEmpty {
        guard let expectedShape else { throw TypedDecline() }
        switch expectedShape {
        case .bitSet:
          let reg = allocRegs(1)
          emit(TypedInst(.loadConst, dst: reg, imm: 0))
          return (reg, .composite(expectedShape), 1)
        case .bitSet128:
          let reg = allocRegs(2)
          emit(TypedInst(.loadConst, dst: reg, imm: 0))
          emit(TypedInst(.loadConst, dst: reg + 1, imm: 0))
          return (reg, .composite(expectedShape), 2)
        default:
          throw TypedDecline()
        }
      }
      if let expectedShape, case .bitSet(let setShape) = expectedShape {
        let dst = allocRegs(1)
        emit(TypedInst(.loadConst, dst: dst, imm: 0))
        for el in expr.elements {
          let bitReg = try compileElementBitIndex(el, setShape: setShape, ctx: ctx)
          emit(TypedInst(.bitSetAddBit, dst: dst, a: dst, b: bitReg))
        }
        return (dst, .composite(expectedShape), 1)
      }
      if let expectedShape, case .bitSet128(let setShape) = expectedShape {
        let dst = allocRegs(2)
        emit(TypedInst(.loadConst, dst: dst, imm: 0))
        emit(TypedInst(.loadConst, dst: dst + 1, imm: 0))
        for el in expr.elements {
          let bitReg = try compileElementBitIndex(el, setShape: setShape, ctx: ctx)
          emit(TypedInst(.bitSet128AddBit, dst: dst, a: dst, b: bitReg))
        }
        return (dst, .composite(expectedShape), 2)
      }
      var elemRegs: [Int32] = []
      var elemShape: TypedShape?
      for el in expr.elements {
        let compiled = try compileExprIntoStream(el, ctx: ctx, expectedShape: elemShape)
        guard case .scalar(let sh) = compiled.kind else { throw TypedDecline() }
        if elemShape == nil { elemShape = sh }
        guard elemShape == sh else { throw TypedDecline() }
        elemRegs.append(compiled.reg)
      }
      let firstReg = allocRegs(elemRegs.count)
      for (i, r) in elemRegs.enumerated() {
        emit(TypedInst(.loadReg, dst: firstReg + Int32(i), a: r))
      }
      let outBase = allocRegs(elemRegs.count + 1)
      emit(TypedInst(.dynSetBuildScalar, dst: outBase, a: firstReg, b: Int32(elemRegs.count)))
      guard let resolvedElemShape = elemShape else { throw TypedDecline() }
      return (outBase, .dynScalarSet(elemShape: resolvedElemShape, count: elemRegs.count), 1)
    case .tuple:
      if expr.elements.isEmpty {
        guard let expectedShape else { throw TypedDecline() }
        let reg = allocRegs(1)
        switch expectedShape {
        case .smallSeq:
          emit(TypedInst(.seqEmpty, dst: reg))
          return (reg, .composite(expectedShape), 1)
        case .pooledSeq:
          emit(TypedInst(.loadConst, dst: reg, imm: 0))
          return (reg, .composite(expectedShape), 1)
        default:
          throw TypedDecline()
        }
      }
      if let expectedShape, case .tuple(let expectedElems) = expectedShape,
        expectedElems.count == expr.elements.count
      {
        var total = 0
        for s in expectedElems { total += s.wordCount }
        let dst = allocRegs(total)
        var offset = 0
        for (i, el) in expr.elements.enumerated() {
          let compiled = try compileExprIntoStream(el, ctx: ctx, expectedShape: expectedElems[i])
          guard compiled.wordCount == expectedElems[i].wordCount else { throw TypedDecline() }
          emitCopy(dst: dst + Int32(offset), src: compiled.reg, count: compiled.wordCount)
          offset += compiled.wordCount
        }
        return (dst, .composite(expectedShape), total)
      }
      var shapes: [TypedShape] = []
      var parts: [(Int32, Int)] = []
      var total = 0
      for el in expr.elements {
        let compiled = try compileExprIntoStream(el, ctx: ctx, expectedShape: nil)
        guard let sh = compiled.kind.shape else { throw TypedDecline() }
        shapes.append(sh)
        parts.append((compiled.reg, compiled.wordCount))
        total += compiled.wordCount
      }
      let dst = allocRegs(total)
      var offset = 0
      for (r, wc) in parts {
        emitCopy(dst: dst + Int32(offset), src: r, count: wc)
        offset += wc
      }
      return (dst, .composite(.tuple(shapes)), total)
    case .record:
      let sortedFields = expr.fields.sorted {
        compareStrings(TlaString.get($0.name), TlaString.get($1.name)) < 0
      }
      if let expectedShape, case .record(let expectedFields) = expectedShape,
        expectedFields.count == sortedFields.count
      {
        var total = 0
        for f in expectedFields { total += f.shape.wordCount }
        let dst = allocRegs(total)
        for (ef, sf) in zip(expectedFields, sortedFields) {
          guard ef.name == sf.name else { throw TypedDecline() }
          let compiled = try compileExprIntoStream(sf.value, ctx: ctx, expectedShape: ef.shape)
          guard compiled.wordCount == ef.shape.wordCount else { throw TypedDecline() }
          emitCopy(dst: dst + Int32(ef.wordOffset), src: compiled.reg, count: compiled.wordCount)
        }
        return (dst, .composite(expectedShape), total)
      }
      var pairs: [(String, TypedShape)] = []
      var compiledByName: [String: (Int32, Int)] = [:]
      for sf in sortedFields {
        let c = try compileExprIntoStream(sf.value, ctx: ctx, expectedShape: nil)
        guard let sh = c.kind.shape else { throw TypedDecline() }
        pairs.append((sf.name, sh))
        compiledByName[sf.name] = (c.reg, c.wordCount)
      }
      let fields = makeCanonicalRecordFields(pairs)
      let total = fields.reduce(0) { $0 + $1.shape.wordCount }
      let dst = allocRegs(total)
      for f in fields {
        if let (r, wc) = compiledByName[f.name] {
          emitCopy(dst: dst + Int32(f.wordOffset), src: r, count: wc)
        }
      }
      return (dst, .composite(.record(fields)), total)
    case .fieldAccess:
      guard let recExpr = expr.record, let fname = expr.field else { throw TypedDecline() }
      let rec = try compileExprIntoStream(recExpr, ctx: ctx, expectedShape: nil)
      switch rec.kind {
      case .composite(.record(let fields)):
        guard let field = fields.first(where: { $0.name == fname }) else { throw TypedDecline() }
        let dst = allocRegs(field.shape.wordCount)
        emitCopy(dst: dst, src: rec.reg + Int32(field.wordOffset), count: field.shape.wordCount)
        return (
          dst, field.shape.isScalar ? .scalar(field.shape) : .composite(field.shape),
          field.shape.wordCount
        )
      case .bitSetElement(let sid, let setShape):
        let colID = try internFieldColumn(setShapeID: sid, setShape: setShape, fieldName: fname)
        var inferredFieldShape: TypedShape = .int
        for sh in setShape.elementShapes {
          if case .record(let fs) = sh, let f = fs.first(where: { $0.name == fname }) {
            inferredFieldShape = f.shape
            break
          }
        }
        let dst = allocRegs(1)
        emit(
          TypedInst(
            setShape.isWide ? .bitSet128FieldAt : .bitSetFieldAt,
            dst: dst, a: rec.reg, c: colID))
        return (dst, .scalar(inferredFieldShape), 1)
      default:
        throw TypedDecline()
      }
    case .functionConstruction:
      guard expr.bounds.count == 1, expr.bounds[0].pattern.kind == .name,
        let name = expr.bounds[0].pattern.name, let body = expr.body
      else { throw TypedDecline() }
      let fnShape: TypedFunctionShape
      if let expectedShape, case .function(let expFn) = expectedShape {
        fnShape = expFn
      } else {
        guard let domVal = tryEvalConstant(expr.bounds[0].set, locals: [:]),
          let domElems = evalSortedSet(domVal),
          !domElems.isEmpty,
          let domShape = inferExactValueShape(domElems[0], atoms: atoms)
        else { throw TypedDecline() }
        var domKeys: [Int64] = []
        var flatKeys = ContiguousArray<Int64>()
        for el in domElems {
          guard let enc = domShape.encodeValue(el, atoms: atoms, seqPool: nil) else {
            throw TypedDecline()
          }
          if enc.count == 1 { domKeys.append(enc[0]) }
          flatKeys.append(contentsOf: enc)
        }
        let keyReg = allocRegs(1)
        var probeCtx = ctx
        probeCtx.locals[name] = .value(
          reg: keyReg, kind: domShape.isScalar ? .scalar(domShape) : .composite(domShape),
          wordCount: domShape.wordCount, typeVar: nil)
        let savedPC = code.count
        let savedReg = nextRegister
        let probe = try compileExprIntoStream(body, ctx: probeCtx, expectedShape: nil)
        code.removeSubrange(savedPC..<code.count)
        nextRegister = savedReg
        guard let rngShape = probe.kind.shape else { throw TypedDecline() }
        fnShape = TypedFunctionShape(
          domainShape: domShape, domainValues: domElems, domainKeys: domKeys,
          flatDomainKeys: flatKeys, range: rngShape)
      }
      guard fnShape.domainValues.count <= 16 else { throw TypedDecline() }
      let fnShapeID = internFnShape(fnShape)
      let dst = allocRegs(fnShape.wordCount)
      if fnShape.isPacked {
        emit(TypedInst(.fnConstructInit, dst: dst))
      }
      for slot in fnShape.domainValues.indices {
        let kReg = allocRegs(fnShape.keyWordCount)
        if fnShape.keyWordCount == 1 {
          emit(TypedInst(.loadConst, dst: kReg, imm: fnShape.domainKeys[slot]))
        } else {
          let base = slot * fnShape.keyWordCount
          for w in 0..<fnShape.keyWordCount {
            emit(TypedInst(.loadConst, dst: kReg + Int32(w), imm: fnShape.flatDomainKeys[base + w]))
          }
        }
        var bodyCtx = ctx
        bodyCtx.locals[name] = .value(
          reg: kReg,
          kind: fnShape.domainShape.isScalar
            ? .scalar(fnShape.domainShape) : .composite(fnShape.domainShape),
          wordCount: fnShape.keyWordCount, typeVar: nil)
        let val = try compileExprIntoStream(body, ctx: bodyCtx, expectedShape: fnShape.range)
        if fnShape.isPacked {
          let sReg = allocRegs(1)
          emit(TypedInst(.loadConst, dst: sReg, imm: Int64(slot)))
          emit(TypedInst(.fnConstructWritePacked, dst: dst, a: sReg, b: val.reg, c: fnShapeID))
        } else {
          emitCopy(
            dst: dst + Int32(slot * fnShape.range.wordCount),
            src: val.reg, count: fnShape.range.wordCount)
        }
      }
      return (dst, .composite(.function(fnShape)), fnShape.wordCount)
    case .functionApplication:
      guard expr.args.count == 1, let fnExpr = expr.function else { throw TypedDecline() }
      let fn = try compileExprIntoStream(fnExpr, ctx: ctx, expectedShape: nil)
      let arg = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: nil)
      switch fn.kind {
      case .composite(.function(let fnShape)):
        let fnShapeID = internFnShape(fnShape)
        if fnShape.isPacked {
          let dst = allocRegs(1)
          emit(TypedInst(.packedFnGet, dst: dst, a: fn.reg, b: arg.reg, c: fnShapeID))
          return (dst, .scalar(fnShape.range), 1)
        }
        let dst = allocRegs(fnShape.range.wordCount)
        emit(
          TypedInst(
            fnShape.keyWordCount == 1 ? .fnGetScalar : .fnGetWords,
            dst: dst, a: fn.reg, b: arg.reg, c: fnShapeID))
        return (
          dst,
          fnShape.range.isScalar ? .scalar(fnShape.range) : .composite(fnShape.range),
          fnShape.range.wordCount
        )
      case .composite(.smallSeq(let seqShape)):
        let sid = internSeqShape(seqShape)
        let dst = allocRegs(1)
        emit(TypedInst(.seqIndex, dst: dst, a: fn.reg, b: arg.reg, c: sid))
        return (dst, .scalar(seqShape.elementShape), 1)
      case .composite(.pooledSeq(let seqShape)):
        let dst = allocRegs(seqShape.elementShape.wordCount)
        emit(
          TypedInst(
            .pooledSeqIndex, dst: dst, a: fn.reg, b: arg.reg,
            c: Int32(seqShape.elementShape.wordCount)))
        return (
          dst,
          seqShape.elementShape.isScalar
            ? .scalar(seqShape.elementShape) : .composite(seqShape.elementShape),
          seqShape.elementShape.wordCount
        )
      default:
        throw TypedDecline()
      }
    case .except:
      guard let fnExpr = expr.function else { throw TypedDecline() }
      let base = try compileExprIntoStream(fnExpr, ctx: ctx, expectedShape: expectedShape)
      guard let baseShape = base.kind.shape else { throw TypedDecline() }
      let dst = allocRegs(base.wordCount)
      emitCopy(dst: dst, src: base.reg, count: base.wordCount)
      for update in expr.updates {
        try compileExceptUpdate(
          baseReg: dst, baseShape: baseShape, path: update.path, pathIdx: 0,
          valueExpr: update.value, ctx: ctx)
      }
      return (dst, base.kind, base.wordCount)
    case .apply:
      return try compileApplyExpr(expr, ctx: ctx, expectedShape: expectedShape)
    default:
      throw TypedDecline()
    }
  }

  private func compileExceptUpdate(
    baseReg: Int32, baseShape: TypedShape, path: [ExceptPathStep], pathIdx: Int,
    valueExpr: Expression, ctx: TypedCompileContext
  ) throws {
    let step = path[pathIdx]
    if step.kind == .field, let fname = step.name, case .record(let fields) = baseShape {
      guard let field = fields.first(where: { $0.name == fname }) else { throw TypedDecline() }
      let slotReg = baseReg + Int32(field.wordOffset)
      if pathIdx + 1 == path.count {
        let oldCopy = allocRegs(field.shape.wordCount)
        emitCopy(dst: oldCopy, src: slotReg, count: field.shape.wordCount)
        var inner = ctx
        inner.atBinding = .value(
          reg: oldCopy,
          kind: field.shape.isScalar ? .scalar(field.shape) : .composite(field.shape),
          wordCount: field.shape.wordCount, typeVar: nil)
        let newVal = try compileExprIntoStream(valueExpr, ctx: inner, expectedShape: field.shape)
        emitCopy(dst: slotReg, src: newVal.reg, count: field.shape.wordCount)
      } else {
        try compileExceptUpdate(
          baseReg: slotReg, baseShape: field.shape, path: path, pathIdx: pathIdx + 1,
          valueExpr: valueExpr, ctx: ctx)
      }
      return
    }
    if step.kind == .index, step.args.count == 1, case .function(let fnShape) = baseShape {
      let fnShapeID = internFnShape(fnShape)
      let key = try compileExprIntoStream(
        step.args[0], ctx: ctx, expectedShape: fnShape.domainShape)
      let oldReg = allocRegs(fnShape.range.wordCount)
      if fnShape.isPacked {
        emit(TypedInst(.packedFnGet, dst: oldReg, a: baseReg, b: key.reg, c: fnShapeID))
      } else {
        emit(
          TypedInst(
            fnShape.keyWordCount == 1 ? .fnGetScalar : .fnGetWords,
            dst: oldReg, a: baseReg, b: key.reg, c: fnShapeID))
      }
      var newReg: Int32
      if pathIdx + 1 == path.count {
        var inner = ctx
        inner.atBinding = .value(
          reg: oldReg,
          kind: fnShape.range.isScalar ? .scalar(fnShape.range) : .composite(fnShape.range),
          wordCount: fnShape.range.wordCount, typeVar: nil)
        let compiled = try compileExprIntoStream(
          valueExpr, ctx: inner, expectedShape: fnShape.range)
        newReg = compiled.reg
      } else {
        try compileExceptUpdate(
          baseReg: oldReg, baseShape: fnShape.range, path: path, pathIdx: pathIdx + 1,
          valueExpr: valueExpr, ctx: ctx)
        newReg = oldReg
      }
      if fnShape.isPacked {
        emit(
          TypedInst(
            .packedFnSet, dst: baseReg, a: baseReg, b: key.reg, c: newReg,
            imm: Int64(fnShapeID)))
      } else {
        emit(
          TypedInst(
            fnShape.keyWordCount == 1 ? .fnSetScalar : .fnSetWords,
            dst: baseReg, a: baseReg, b: key.reg, c: newReg,
            imm: Int64(fnShapeID)))
      }
      return
    }
    throw TypedDecline()
  }

  private func compileApplyExpr(
    _ expr: Expression, ctx: TypedCompileContext, expectedShape: TypedShape?
  ) throws -> (reg: Int32, kind: TypedExprValueKind, wordCount: Int) {
    guard let opName = expr.operatorName else { throw TypedDecline() }
    if ctx.locals[opName] == nil, let def = getDefinition(opName, environment),
      def.kind == .operatorDef
    {
      var inner = TypedCompileContext(
        isPrimedAllowed: ctx.isPrimedAllowed, inPrime: ctx.inPrime,
        inlineDepth: ctx.inlineDepth + 1, assigned: ctx.assigned, isInit: ctx.isInit)
      if inner.inlineDepth > 32 { throw TypedDecline() }
      for (p, arg) in zip(def.params, expr.args) {
        inner.locals[p.name] = .param(expr: arg, scope: ctx.locals)
      }
      return try compileExprIntoStream(def.body, ctx: inner, expectedShape: expectedShape)
    }
    let name = resolveBuiltinName(expr) ?? opName
    switch name {
    case "+", "-", "*", "\\div", "%", "^":
      let l = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: .int)
      let r = try compileExprIntoStream(expr.args[1], ctx: ctx, expectedShape: .int)
      guard case .scalar(.int) = l.kind, case .scalar(.int) = r.kind else { throw TypedDecline() }
      let dst = allocRegs(1)
      let op: TypedOpcode
      switch name {
      case "+": op = .addI32
      case "-": op = .subI32
      case "*": op = .mulI32
      case "\\div": op = .divI32
      case "%": op = .modI32
      default: op = .powI32
      }
      emit(TypedInst(op, dst: dst, a: l.reg, b: r.reg))
      return (dst, .scalar(.int), 1)
    case "-.":
      let a = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: .int)
      guard case .scalar(.int) = a.kind else { throw TypedDecline() }
      let dst = allocRegs(1)
      emit(TypedInst(.negI32, dst: dst, a: a.reg))
      return (dst, .scalar(.int), 1)
    case "<", "<=", ">", ">=":
      let l = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: .int)
      let r = try compileExprIntoStream(expr.args[1], ctx: ctx, expectedShape: .int)
      guard case .scalar(.int) = l.kind, case .scalar(.int) = r.kind else { throw TypedDecline() }
      let dst = allocRegs(1)
      let op: TypedOpcode
      switch name {
      case "<": op = .ltI32
      case "<=": op = .leI32
      case ">": op = .gtI32
      default: op = .geI32
      }
      emit(TypedInst(op, dst: dst, a: l.reg, b: r.reg))
      return (dst, .scalar(.bool), 1)
    case "~":
      let a = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: .bool)
      guard case .scalar(.bool) = a.kind else { throw TypedDecline() }
      let dst = allocRegs(1)
      emit(TypedInst(.notBool, dst: dst, a: a.reg))
      return (dst, .scalar(.bool), 1)
    case "<=>":
      let l = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: .bool)
      let r = try compileExprIntoStream(expr.args[1], ctx: ctx, expectedShape: .bool)
      guard case .scalar(.bool) = l.kind, case .scalar(.bool) = r.kind else { throw TypedDecline() }
      let dst = allocRegs(1)
      emit(TypedInst(.iffBool, dst: dst, a: l.reg, b: r.reg))
      return (dst, .scalar(.bool), 1)
    case "=>":
      let l = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: .bool)
      guard case .scalar(.bool) = l.kind else { throw TypedDecline() }
      let dst = allocRegs(1)
      emit(TypedInst(.loadConst, dst: dst, imm: 1))
      let skipJump = currentCodePC()
      emit(TypedInst(.jumpIfFalse, a: l.reg))
      let r = try compileExprIntoStream(expr.args[1], ctx: ctx, expectedShape: .bool)
      guard case .scalar(.bool) = r.kind else { throw TypedDecline() }
      emit(TypedInst(.loadReg, dst: dst, a: r.reg))
      patchJump(at: skipJump, to: currentCodePC())
      return (dst, .scalar(.bool), 1)
    case "=", "#":
      let isEq = name == "="
      let lExpr = expr.args[0]
      let rExpr = expr.args[1]
      let isLeftEmpty =
        (lExpr.kind == .setEnumeration && lExpr.elements.isEmpty)
        || (lExpr.kind == .tuple && lExpr.elements.isEmpty)
      let l: (reg: Int32, kind: TypedExprValueKind, wordCount: Int)
      let r: (reg: Int32, kind: TypedExprValueKind, wordCount: Int)
      if isLeftEmpty {
        r = try compileExprIntoStream(rExpr, ctx: ctx, expectedShape: nil)
        l = try compileExprIntoStream(lExpr, ctx: ctx, expectedShape: r.kind.shape)
      } else {
        let rConst = tryEvalConstant(rExpr, locals: [:])
        l = try compileExprIntoStream(lExpr, ctx: ctx, expectedShape: nil)
        if let lShape = l.kind.shape, let rConst {
          r = try emitConstantValue(rConst, expectedShape: lShape)
        } else {
          r = try compileExprIntoStream(rExpr, ctx: ctx, expectedShape: l.kind.shape)
        }
      }
      guard let lShape = l.kind.shape, let rShape = r.kind.shape, lShape == rShape else {
        throw TypedDecline()
      }
      let dst = allocRegs(1)
      if l.wordCount == 1 && r.wordCount == 1 {
        emit(TypedInst(isEq ? .eqWord : .neWord, dst: dst, a: l.reg, b: r.reg))
        return (dst, .scalar(.bool), 1)
      }
      guard l.wordCount == r.wordCount else { throw TypedDecline() }
      emit(
        TypedInst(isEq ? .eqWords : .neWords, dst: dst, a: l.reg, b: r.reg, c: Int32(l.wordCount)))
      return (dst, .scalar(.bool), 1)
    case "\\in", "\\notin":
      let negate = name == "\\notin"
      let dst = try compileMembership(expr.args[0], expr.args[1], ctx: ctx)
      if negate {
        emit(TypedInst(.notBool, dst: dst, a: dst))
      }
      return (dst, .scalar(.bool), 1)
    case "\\subseteq":
      let l = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: expectedShape)
      let r = try compileExprIntoStream(expr.args[1], ctx: ctx, expectedShape: l.kind.shape)
      let dst = allocRegs(1)
      switch (l.kind, r.kind) {
      case (.composite(.bitSet), .composite(.bitSet)):
        emit(TypedInst(.bitSetSubset, dst: dst, a: l.reg, b: r.reg))
        return (dst, .scalar(.bool), 1)
      case (.composite(.bitSet128), .composite(.bitSet128)):
        emit(TypedInst(.bitSet128Subset, dst: dst, a: l.reg, b: r.reg))
        return (dst, .scalar(.bool), 1)
      default:
        throw TypedDecline()
      }
    case "\\cup", "\\cap", "\\":
      let l = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: expectedShape)
      let setShape = l.kind.shape ?? expectedShape
      guard let setShape else { throw TypedDecline() }
      switch setShape {
      case .bitSet(let s):
        let r = try compileExprIntoStream(expr.args[1], ctx: ctx, expectedShape: setShape)
        let dst = allocRegs(1)
        let op: TypedOpcode =
          name == "\\cup" ? .bitSetUnion : (name == "\\cap" ? .bitSetIntersect : .bitSetDiff)
        emit(TypedInst(op, dst: dst, a: l.reg, b: r.reg))
        _ = s
        return (dst, .composite(setShape), 1)
      case .bitSet128(let s):
        let r = try compileExprIntoStream(expr.args[1], ctx: ctx, expectedShape: setShape)
        let dst = allocRegs(2)
        let op: TypedOpcode =
          name == "\\cup"
          ? .bitSet128Union : (name == "\\cap" ? .bitSet128Intersect : .bitSet128Diff)
        emit(TypedInst(op, dst: dst, a: l.reg, b: r.reg))
        _ = s
        return (dst, .composite(setShape), 2)
      default:
        throw TypedDecline()
      }
    case "Cardinality":
      let s = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: nil)
      let dst = allocRegs(1)
      switch s.kind {
      case .composite(.bitSet):
        emit(TypedInst(.bitSetCard, dst: dst, a: s.reg))
        return (dst, .scalar(.int), 1)
      case .composite(.bitSet128):
        emit(TypedInst(.bitSet128Card, dst: dst, a: s.reg))
        return (dst, .scalar(.int), 1)
      default:
        throw TypedDecline()
      }
    case "Len":
      let s = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: nil)
      let dst = allocRegs(1)
      switch s.kind {
      case .composite(.smallSeq):
        emit(TypedInst(.seqLen, dst: dst, a: s.reg))
        return (dst, .scalar(.int), 1)
      case .composite(.pooledSeq):
        emit(TypedInst(.pooledSeqLen, dst: dst, a: s.reg))
        return (dst, .scalar(.int), 1)
      case .composite(.tuple(let elems)):
        emit(TypedInst(.loadConst, dst: dst, imm: Int64(elems.count)))
        return (dst, .scalar(.int), 1)
      default:
        throw TypedDecline()
      }
    case "Head":
      let s = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: nil)
      switch s.kind {
      case .composite(.smallSeq(let seqShape)):
        let sid = internSeqShape(seqShape)
        let dst = allocRegs(1)
        emit(TypedInst(.seqHead, dst: dst, a: s.reg, c: sid))
        return (dst, .scalar(seqShape.elementShape), 1)
      case .composite(.pooledSeq(let seqShape)):
        let dst = allocRegs(seqShape.elementShape.wordCount)
        emit(
          TypedInst(.pooledSeqHead, dst: dst, a: s.reg, c: Int32(seqShape.elementShape.wordCount)))
        return (
          dst,
          seqShape.elementShape.isScalar
            ? .scalar(seqShape.elementShape) : .composite(seqShape.elementShape),
          seqShape.elementShape.wordCount
        )
      default:
        throw TypedDecline()
      }
    case "Tail":
      let s = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: nil)
      switch s.kind {
      case .composite(.smallSeq(let seqShape)):
        let sid = internSeqShape(seqShape)
        let dst = allocRegs(1)
        emit(TypedInst(.seqTail, dst: dst, a: s.reg, c: sid))
        return (dst, s.kind, 1)
      case .composite(.pooledSeq(let seqShape)):
        let dst = allocRegs(1)
        emit(
          TypedInst(.pooledSeqTail, dst: dst, a: s.reg, c: Int32(seqShape.elementShape.wordCount)))
        return (dst, s.kind, 1)
      default:
        throw TypedDecline()
      }
    case "Append":
      let s = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: expectedShape)
      switch s.kind {
      case .composite(.smallSeq(let seqShape)):
        let v = try compileExprIntoStream(
          expr.args[1], ctx: ctx, expectedShape: seqShape.elementShape)
        let sid = internSeqShape(seqShape)
        let dst = allocRegs(1)
        emit(TypedInst(.seqAppend, dst: dst, a: s.reg, b: v.reg, c: sid))
        return (dst, s.kind, 1)
      case .composite(.pooledSeq(let seqShape)):
        let v = try compileExprIntoStream(
          expr.args[1], ctx: ctx, expectedShape: seqShape.elementShape)
        let dst = allocRegs(1)
        emit(
          TypedInst(
            .pooledSeqAppend, dst: dst, a: s.reg, b: v.reg,
            c: Int32(seqShape.elementShape.wordCount)))
        return (dst, s.kind, 1)
      default:
        throw TypedDecline()
      }
    case "SubSeq":
      let s = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: expectedShape)
      let m = try compileExprIntoStream(expr.args[1], ctx: ctx, expectedShape: .int)
      let n = try compileExprIntoStream(expr.args[2], ctx: ctx, expectedShape: .int)
      switch s.kind {
      case .composite(.smallSeq(let seqShape)):
        let sid = internSeqShape(seqShape)
        let dst = allocRegs(1)
        emit(TypedInst(.seqSubSeq, dst: dst, a: s.reg, b: m.reg, c: sid, imm: Int64(n.reg)))
        return (dst, s.kind, 1)
      case .composite(.pooledSeq(let seqShape)):
        let dst = allocRegs(1)
        emit(
          TypedInst(
            .pooledSeqSubSeq, dst: dst, a: s.reg, b: m.reg,
            c: Int32(seqShape.elementShape.wordCount), imm: Int64(n.reg)))
        return (dst, s.kind, 1)
      default:
        throw TypedDecline()
      }
    case "\\o":
      let l = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: expectedShape)
      let r = try compileExprIntoStream(expr.args[1], ctx: ctx, expectedShape: l.kind.shape)
      switch l.kind {
      case .composite(.smallSeq(let seqShape)):
        let sid = internSeqShape(seqShape)
        let dst = allocRegs(1)
        emit(TypedInst(.seqConcat, dst: dst, a: l.reg, b: r.reg, c: sid))
        return (dst, l.kind, 1)
      case .composite(.pooledSeq(let seqShape)):
        let dst = allocRegs(1)
        emit(
          TypedInst(
            .pooledSeqConcat, dst: dst, a: l.reg, b: r.reg,
            c: Int32(seqShape.elementShape.wordCount)))
        return (dst, l.kind, 1)
      default:
        throw TypedDecline()
      }
    case "..":
      if let expectedShape, case .bitSet(let setShape) = expectedShape {
        let lo = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: .int)
        let hi = try compileExprIntoStream(expr.args[1], ctx: ctx, expectedShape: .int)
        let sid = internSetShape(setShape)
        let dst = allocRegs(1)
        emit(TypedInst(.bitSetFromInterval, dst: dst, a: lo.reg, b: hi.reg, c: sid))
        return (dst, .composite(expectedShape), 1)
      }
      if let expectedShape, case .bitSet128(let setShape) = expectedShape {
        let lo = try compileExprIntoStream(expr.args[0], ctx: ctx, expectedShape: .int)
        let hi = try compileExprIntoStream(expr.args[1], ctx: ctx, expectedShape: .int)
        let sid = internSetShape(setShape)
        let dst = allocRegs(2)
        emit(TypedInst(.bitSet128FromInterval, dst: dst, a: lo.reg, b: hi.reg, c: sid))
        return (dst, .composite(expectedShape), 2)
      }
      throw TypedDecline()
    default:
      throw TypedDecline()
    }
  }

  private func compileMembership(
    _ lhsExpr: Expression, _ rhsExpr: Expression, ctx: TypedCompileContext
  ) throws -> Int32 {
    let dst = allocRegs(1)
    if rhsExpr.kind == .functionSet, let dom = rhsExpr.domain, let rng = rhsExpr.range,
      let domVal = tryEvalConstant(dom, locals: [:]), let domElems = evalSortedSet(domVal),
      let rngVal = tryEvalConstant(rng, locals: [:]), let rngElems = evalSortedSet(rngVal),
      let rngShape = makeTypedSetShape(from: rngElems, atoms: atoms, seqPool: nil)
    {
      let lhs = try compileExprIntoStream(lhsExpr, ctx: ctx, expectedShape: nil)
      guard case .composite(.function(let fnShape)) = lhs.kind else { throw TypedDecline() }
      guard fnShape.domainValues.count == domElems.count else {
        emit(TypedInst(.loadConst, dst: dst, imm: 0))
        return dst
      }
      for (a, b) in zip(fnShape.domainValues, domElems) {
        if (try? isEqualLikeTlc(a, b)) != true {
          emit(TypedInst(.loadConst, dst: dst, imm: 0))
          return dst
        }
      }
      let fnShapeID = internFnShape(fnShape)
      let rngSetID = internSetShape(rngShape)
      var failJumps: [Int32] = []
      emit(TypedInst(.loadConst, dst: dst, imm: 1))
      for slot in fnShape.domainValues.indices {
        let keyReg = allocRegs(fnShape.keyWordCount)
        if fnShape.keyWordCount == 1 {
          emit(TypedInst(.loadConst, dst: keyReg, imm: fnShape.domainKeys[slot]))
        } else {
          let base = slot * fnShape.keyWordCount
          for w in 0..<fnShape.keyWordCount {
            emit(
              TypedInst(.loadConst, dst: keyReg + Int32(w), imm: fnShape.flatDomainKeys[base + w]))
          }
        }
        let valReg = allocRegs(fnShape.range.wordCount)
        if fnShape.isPacked {
          emit(TypedInst(.packedFnGet, dst: valReg, a: lhs.reg, b: keyReg, c: fnShapeID))
        } else {
          emit(
            TypedInst(
              fnShape.keyWordCount == 1 ? .fnGetScalar : .fnGetWords,
              dst: valReg, a: lhs.reg, b: keyReg, c: fnShapeID))
        }
        let okReg = allocRegs(1)
        let fullMask: UInt64 = rngShape.count == 64 ? UInt64.max : (UInt64(1) << rngShape.count) - 1
        let maskReg = allocRegs(1)
        emit(TypedInst(.loadConst, dst: maskReg, imm: Int64(bitPattern: fullMask)))
        emit(TypedInst(.bitSetContainsScalar, dst: okReg, a: valReg, b: maskReg, c: rngSetID))
        let jmp = currentCodePC()
        emit(TypedInst(.jumpIfFalse, a: okReg))
        failJumps.append(jmp)
      }
      let skipFail = currentCodePC()
      emit(TypedInst(.jump))
      let failPC = currentCodePC()
      for j in failJumps { patchJump(at: j, to: failPC) }
      emit(TypedInst(.loadConst, dst: dst, imm: 0))
      patchJump(at: skipFail, to: currentCodePC())
      return dst
    }
    if rhsExpr.kind == .apply, resolveBuiltinName(rhsExpr) == "Seq", rhsExpr.args.count == 1,
      let baseVal = tryEvalConstant(rhsExpr.args[0], locals: [:]),
      let elems = evalSortedSet(baseVal),
      let setShape = makeTypedSetShape(from: elems, atoms: atoms, seqPool: nil),
      !setShape.isWide
    {
      let lhs = try compileExprIntoStream(lhsExpr, ctx: ctx, expectedShape: nil)
      let sid = internSetShape(setShape)
      let fullMask: UInt64 = setShape.count == 64 ? UInt64.max : (UInt64(1) << setShape.count) - 1
      let maskReg = allocRegs(1)
      emit(TypedInst(.loadConst, dst: maskReg, imm: Int64(bitPattern: fullMask)))
      switch lhs.kind {
      case .composite(.smallSeq(let seqShape)):
        let seqID = internSeqShape(seqShape)
        emit(TypedInst(.seqInSet, dst: dst, a: lhs.reg, b: maskReg, c: seqID, imm: Int64(sid)))
        return dst
      case .composite(.pooledSeq(let seqShape)):
        emit(
          TypedInst(
            .pooledSeqInSet, dst: dst, a: lhs.reg, b: maskReg,
            c: Int32(seqShape.elementShape.wordCount), imm: Int64(sid)))
        return dst
      default:
        throw TypedDecline()
      }
    }
    if rhsExpr.kind == .apply, resolveBuiltinName(rhsExpr) == "..", rhsExpr.args.count == 2 {
      let lhs = try compileExprIntoStream(lhsExpr, ctx: ctx, expectedShape: .int)
      let lo = try compileExprIntoStream(rhsExpr.args[0], ctx: ctx, expectedShape: .int)
      let hi = try compileExprIntoStream(rhsExpr.args[1], ctx: ctx, expectedShape: .int)
      guard case .scalar(.int) = lhs.kind, case .scalar(.int) = lo.kind,
        case .scalar(.int) = hi.kind
      else {
        throw TypedDecline()
      }
      let ge = allocRegs(1)
      let le = allocRegs(1)
      emit(TypedInst(.geI32, dst: ge, a: lhs.reg, b: lo.reg))
      emit(TypedInst(.loadConst, dst: dst, imm: 0))
      let skip = currentCodePC()
      emit(TypedInst(.jumpIfFalse, a: ge))
      emit(TypedInst(.leI32, dst: le, a: lhs.reg, b: hi.reg))
      emit(TypedInst(.loadReg, dst: dst, a: le))
      patchJump(at: skip, to: currentCodePC())
      return dst
    }
    if let rhsVal = tryEvalConstant(rhsExpr, locals: [:]),
      let elems = evalSortedSet(rhsVal),
      let setShape = makeTypedSetShape(from: elems, atoms: atoms, seqPool: nil),
      !setShape.isWide
    {
      let lhs = try compileExprIntoStream(lhsExpr, ctx: ctx, expectedShape: nil)
      let sid = internSetShape(setShape)
      let fullMask: UInt64 = setShape.count == 64 ? UInt64.max : (UInt64(1) << setShape.count) - 1
      let maskReg = allocRegs(1)
      emit(TypedInst(.loadConst, dst: maskReg, imm: Int64(bitPattern: fullMask)))
      if case .scalar(let lhsShape) = lhs.kind, setShape.isHomogeneous,
        setShape.elementShapes[0] == lhsShape
      {
        emit(TypedInst(.bitSetContainsScalar, dst: dst, a: lhs.reg, b: maskReg, c: sid))
        return dst
      }
      if let sh = lhs.kind.shape, let shapeID = setShape.elementShapes.firstIndex(of: sh) {
        let bitReg = allocRegs(1)
        let saved = currentCodePC()
        emit(
          TypedInst(
            .bitSetLookupElement, dst: bitReg, a: lhs.reg, b: Int32(lhs.wordCount), c: sid,
            imm: Int64(shapeID)))
        _ = saved
        // For membership test against constant set, missing element means false (not deopt).
        code.removeLast()
        let okReg = try compileConstantElementMembership(
          lhsReg: lhs.reg, lhsShape: sh, setShape: setShape)
        emit(TypedInst(.loadReg, dst: dst, a: okReg))
        return dst
      }
      throw TypedDecline()
    }
    let rhs = try compileExprIntoStream(rhsExpr, ctx: ctx, expectedShape: nil)
    switch rhs.kind {
    case .composite(.bitSet(let setShape)):
      let sid = internSetShape(setShape)
      let lhs = try compileExprIntoStream(lhsExpr, ctx: ctx, expectedShape: nil)
      switch lhs.kind {
      case .bitSetElement(_, let lhsSetShape):
        guard lhsSetShape == setShape else { throw TypedDecline() }
        emit(TypedInst(.bitSetContainsElement, dst: dst, a: lhs.reg, b: rhs.reg))
        return dst
      case .scalar(let lhsShape):
        guard setShape.isHomogeneous, setShape.elementShapes[0] == lhsShape else {
          throw TypedDecline()
        }
        emit(TypedInst(.bitSetContainsScalar, dst: dst, a: lhs.reg, b: rhs.reg, c: sid))
        return dst
      default:
        let bitReg = try compileElementBitIndex(lhsExpr, setShape: setShape, ctx: ctx)
        emit(TypedInst(.bitSetContainsElement, dst: dst, a: bitReg, b: rhs.reg))
        return dst
      }
    case .composite(.bitSet128(let setShape)):
      let sid = internSetShape(setShape)
      let lhs = try compileExprIntoStream(lhsExpr, ctx: ctx, expectedShape: nil)
      switch lhs.kind {
      case .bitSetElement(_, let lhsSetShape):
        guard lhsSetShape == setShape else { throw TypedDecline() }
        emit(TypedInst(.bitSet128ContainsElement, dst: dst, a: lhs.reg, b: rhs.reg))
        return dst
      case .scalar(let lhsShape):
        guard setShape.isHomogeneous, setShape.elementShapes[0] == lhsShape else {
          throw TypedDecline()
        }
        emit(TypedInst(.bitSet128ContainsScalar, dst: dst, a: lhs.reg, b: rhs.reg, c: sid))
        return dst
      default:
        let bitReg = try compileElementBitIndex(lhsExpr, setShape: setShape, ctx: ctx)
        emit(TypedInst(.bitSet128ContainsElement, dst: dst, a: bitReg, b: rhs.reg))
        return dst
      }
    case .dynScalarSet(let elemShape, _):
      let lhs = try compileExprIntoStream(lhsExpr, ctx: ctx, expectedShape: nil)
      guard case .scalar(let lhsShape) = lhs.kind, lhsShape == elemShape else {
        throw TypedDecline()
      }
      emit(TypedInst(.dynSetContainsScalar, dst: dst, a: lhs.reg, b: rhs.reg))
      return dst
    default:
      throw TypedDecline()
    }
  }

  private func compileConstantElementMembership(
    lhsReg: Int32, lhsShape: TypedShape, setShape: TypedSetShape
  ) throws -> Int32 {
    let dst = allocRegs(1)
    let wc = lhsShape.wordCount
    var matchJumps: [Int32] = []
    for elemIdx in setShape.values.indices {
      let sid = Int(setShape.perElementShapeID[elemIdx])
      guard setShape.elementShapes[sid] == lhsShape else { continue }
      let offset = Int(setShape.keyOffsets[elemIdx])
      let constReg = allocRegs(wc)
      for w in 0..<wc {
        emit(TypedInst(.loadConst, dst: constReg + Int32(w), imm: setShape.flatKeys[offset + w]))
      }
      let eqReg = allocRegs(1)
      if wc == 1 {
        emit(TypedInst(.eqWord, dst: eqReg, a: lhsReg, b: constReg))
      } else {
        emit(TypedInst(.eqWords, dst: eqReg, a: lhsReg, b: constReg, c: Int32(wc)))
      }
      let jmp = currentCodePC()
      emit(TypedInst(.jumpIfTrue, a: eqReg))
      matchJumps.append(jmp)
    }
    emit(TypedInst(.loadConst, dst: dst, imm: 0))
    let skip = currentCodePC()
    emit(TypedInst(.jump))
    let hit = currentCodePC()
    for j in matchJumps { patchJump(at: j, to: hit) }
    emit(TypedInst(.loadConst, dst: dst, imm: 1))
    patchJump(at: skip, to: currentCodePC())
    return dst
  }

  private func compileElementBitIndex(
    _ expr: Expression, setShape: TypedSetShape, ctx: TypedCompileContext
  ) throws -> Int32 {
    if setShape.isHomogeneous, setShape.elementShapes[0].isScalar {
      let val = try compileExprIntoStream(expr, ctx: ctx, expectedShape: setShape.elementShapes[0])
      let bitReg = allocRegs(1)
      let sid = internSetShape(setShape)
      emit(TypedInst(.bitSetLookupScalar, dst: bitReg, a: val.reg, c: sid))
      return bitReg
    }
    let val = try compileExprIntoStream(expr, ctx: ctx, expectedShape: nil)
    if case .bitSetElement = val.kind { return val.reg }
    guard let sh = val.kind.shape,
      let shapeID = setShape.elementShapes.firstIndex(of: sh)
    else { throw TypedDecline() }
    let sid = internSetShape(setShape)
    let bitReg = allocRegs(1)
    emit(
      TypedInst(
        .bitSetLookupElement, dst: bitReg, a: val.reg, b: Int32(val.wordCount),
        c: sid, imm: Int64(shapeID)))
    return bitReg
  }

  private func compileQuantifierExpr(
    bounds: [Bound], boundIdx: Int, predicate: Expression, isForall: Bool, ctx: TypedCompileContext
  ) throws -> (reg: Int32, kind: TypedExprValueKind, wordCount: Int) {
    var infos: [IterationSetDesc] = []
    infos.reserveCapacity(bounds.count)
    for bound in bounds {
      guard bound.pattern.kind == .name else { throw TypedDecline() }
      infos.append(try describeIterationSet(bound.set, ctx: ctx))
    }
    return try compileQuantifierLoops(
      bounds: bounds, infos: infos, boundIdx: boundIdx, predicate: predicate, isForall: isForall,
      ctx: ctx)
  }

  private func compileQuantifierLoops(
    bounds: [Bound], infos: [IterationSetDesc], boundIdx: Int, predicate: Expression,
    isForall: Bool, ctx: TypedCompileContext
  ) throws -> (reg: Int32, kind: TypedExprValueKind, wordCount: Int) {
    if boundIdx >= bounds.count {
      return try compileExprIntoStream(predicate, ctx: ctx, expectedShape: .bool)
    }
    let bound = bounds[boundIdx]
    guard bound.pattern.kind == .name, let name = bound.pattern.name else { throw TypedDecline() }
    let dst = allocRegs(1)
    emit(TypedInst(.loadConst, dst: dst, imm: isForall ? 1 : 0))
    let info = infos[boundIdx]
    let elemReg = allocRegs(1)
    var inner = ctx
    inner.locals[name] = .value(reg: elemReg, kind: info.elemKind, wordCount: 1, typeVar: nil)
    let (loopInit, exitPC) = try emitInlineLoopHeader(info, elemReg: elemReg)
    let pred = try compileQuantifierLoops(
      bounds: bounds, infos: infos, boundIdx: boundIdx + 1, predicate: predicate,
      isForall: isForall, ctx: inner)
    let shortJump = currentCodePC()
    emit(TypedInst(isForall ? .jumpIfFalse : .jumpIfTrue, a: pred.reg))
    emit(TypedInst(.jump, imm: Int64(loopInit)))
    let shortPC = currentCodePC()
    patchJump(at: shortJump, to: shortPC)
    emit(TypedInst(.loadConst, dst: dst, imm: isForall ? 0 : 1))
    patchJump(at: exitPC, to: currentCodePC())
    return (dst, .scalar(.bool), 1)
  }

  private func emitInlineLoopHeader(
    _ info: IterationSetDesc, elemReg: Int32
  ) throws -> (nextPC: Int32, exitJumpPC: Int32) {
    switch info {
    case .constArray(let arrID, _):
      let idxReg = allocRegs(1)
      emit(TypedInst(.loopConstArrayInit, dst: idxReg))
      let nextPC = currentCodePC()
      emit(TypedInst(.loopConstArrayNext, dst: elemReg, a: idxReg, c: arrID))
      return (nextPC, nextPC)
    case .bitSet(_, _, let setReg, let sid, let shape):
      let maskReg = allocRegs(1)
      emit(TypedInst(.loopBitInit, dst: maskReg, a: setReg))
      let nextPC = currentCodePC()
      let cVal: Int32 = shape.isHomogeneous && shape.elementShapes[0].isScalar ? sid : -1
      emit(TypedInst(.loopBitNext, dst: elemReg, a: maskReg, c: cVal))
      return (nextPC, nextPC)
    case .bitSet128(_, _, let setReg, let sid, let shape):
      let maskReg = allocRegs(2)
      emit(TypedInst(.loopBit128Init, dst: maskReg, a: setReg))
      let nextPC = currentCodePC()
      let cVal: Int32 = shape.isHomogeneous && shape.elementShapes[0].isScalar ? sid : -1
      emit(TypedInst(.loopBit128Next, dst: elemReg, a: maskReg, c: cVal))
      return (nextPC, nextPC)
    case .range(_, _, let loReg, let hiReg):
      let pairReg = allocRegs(2)
      emit(TypedInst(.loopRangeInit, dst: pairReg, a: loReg, b: hiReg))
      let nextPC = currentCodePC()
      emit(TypedInst(.loopRangeNext, dst: elemReg, a: pairReg))
      return (nextPC, nextPC)
    case .dynScalarSet(_, _, let baseReg, _):
      let idxReg = allocRegs(1)
      emit(TypedInst(.loopDynSetInit, dst: idxReg))
      let nextPC = currentCodePC()
      emit(TypedInst(.loopDynSetNext, dst: elemReg, a: idxReg, b: baseReg))
      return (nextPC, nextPC)
    }
  }

  private func emitConstantValue(
    _ value: Value, expectedShape: TypedShape?
  ) throws -> (reg: Int32, kind: TypedExprValueKind, wordCount: Int) {
    let shape: TypedShape
    if let expectedShape {
      shape = expectedShape
    } else if let inferred = inferExactValueShape(value, atoms: atoms) {
      shape = inferred
    } else if let elems = evalSortedSet(value),
      let setShape = makeTypedSetShape(from: elems, atoms: atoms, seqPool: nil)
    {
      shape = setShape.isWide ? .bitSet128(setShape) : .bitSet(setShape)
    } else {
      throw TypedDecline()
    }
    guard let words = shape.encodeValue(value, atoms: atoms, seqPool: nil) else {
      throw TypedDecline()
    }
    let dst = allocRegs(words.count)
    for (offset, word) in words.enumerated() {
      emit(TypedInst(.loadConst, dst: dst + Int32(offset), imm: word))
    }
    return (dst, shape.isScalar ? .scalar(shape) : .composite(shape), words.count)
  }

  private func emitCopy(dst: Int32, src: Int32, count: Int) {
    if count == 0 || dst == src { return }
    if count == 1 {
      emit(TypedInst(.loadReg, dst: dst, a: src))
    } else {
      emit(TypedInst(.copyWords, dst: dst, a: src, c: Int32(count)))
    }
  }
}

// MARK: - Hash Table & Execution

@inline(__always)
func hashTypedWords(_ words: UnsafePointer<Int64>, _ count: Int) -> UInt64 {
  var h: UInt64 = 0x9e37_79b9_7f4a_7c15 ^ UInt64(count)
  var i = 0
  while i < count {
    var k = UInt64(bitPattern: words[i])
    k &*= 0xbf58_476d_1ce4_e5b9
    k ^= k >> 31
    h ^= k
    h &*= 0x94d0_49bb_1331_11eb
    i += 1
  }
  h ^= h >> 30
  h &*= 0xbf58_476d_1ce4_e5b9
  h ^= h >> 27
  return h == 0 ? 1 : h
}

@inline(__always)
func typedWordsEqual(_ a: UnsafePointer<Int64>, _ b: UnsafePointer<Int64>, _ count: Int) -> Bool {
  switch count {
  case 1: return a[0] == b[0]
  case 2: return a[0] == b[0] && a[1] == b[1]
  case 3: return a[0] == b[0] && a[1] == b[1] && a[2] == b[2]
  case 4: return a[0] == b[0] && a[1] == b[1] && a[2] == b[2] && a[3] == b[3]
  default:
    for i in 0..<count where a[i] != b[i] { return false }
    return true
  }
}

final class TypedStateStore {
  let stride: Int
  var dataPtr: UnsafeMutablePointer<Int64>
  var dataCapacity: Int
  var parentsPtr: UnsafeMutablePointer<Int32>
  var depthsPtr: UnsafeMutablePointer<Int32>
  var slotsPtr: UnsafeMutablePointer<UInt64>
  var slotCount: Int
  var mask: Int
  var count = 0

  init(stride: Int, initialCapacity: Int = 1024) {
    self.stride = stride
    let cap = max(initialCapacity, 16)
    dataCapacity = cap
    dataPtr = .allocate(capacity: cap * max(stride, 1))
    parentsPtr = .allocate(capacity: cap)
    depthsPtr = .allocate(capacity: cap)
    var sc = 16
    while sc < cap * 2 { sc <<= 1 }
    slotCount = sc
    mask = sc - 1
    slotsPtr = .allocate(capacity: sc)
    slotsPtr.initialize(repeating: 0, count: sc)
  }

  deinit {
    dataPtr.deallocate()
    parentsPtr.deallocate()
    depthsPtr.deallocate()
    slotsPtr.deallocate()
  }

  @inline(__always)
  func insert(
    _ words: UnsafePointer<Int64>, parent: Int32, depth: Int32
  ) -> (inserted: Bool, index: Int32) {
    let hash = hashTypedWords(words, stride)
    let tag = hash & 0xffff_ffff_0000_0000
    var slot = Int(truncatingIfNeeded: hash) & mask
    while true {
      let entry = slotsPtr[slot]
      if entry == 0 { break }
      if (entry & 0xffff_ffff_0000_0000) == tag {
        let idx = Int(entry & 0xffff_ffff) - 1
        if typedWordsEqual(dataPtr.advanced(by: idx * stride), words, stride) {
          return (false, Int32(idx))
        }
      }
      slot = (slot + 1) & mask
    }
    if (count + 1) * 2 >= slotCount {
      growSlots()
      slot = Int(truncatingIfNeeded: hash) & mask
      while slotsPtr[slot] != 0 { slot = (slot + 1) & mask }
    }
    if count >= dataCapacity {
      growData()
    }
    let idx = Int32(count)
    count += 1
    let dst = dataPtr.advanced(by: Int(idx) * stride)
    switch stride {
    case 1: dst[0] = words[0]
    case 2:
      dst[0] = words[0]
      dst[1] = words[1]
    case 3:
      dst[0] = words[0]
      dst[1] = words[1]
      dst[2] = words[2]
    case 4:
      dst[0] = words[0]
      dst[1] = words[1]
      dst[2] = words[2]
      dst[3] = words[3]
    default: dst.update(from: words, count: stride)
    }
    parentsPtr[Int(idx)] = parent
    depthsPtr[Int(idx)] = depth
    slotsPtr[slot] = tag | UInt64(idx + 1)
    return (true, idx)
  }

  @inline(__always)
  func copyState(at index: Int, into dst: UnsafeMutablePointer<Int64>) {
    let src = dataPtr.advanced(by: index * stride)
    switch stride {
    case 1: dst[0] = src[0]
    case 2:
      dst[0] = src[0]
      dst[1] = src[1]
    case 3:
      dst[0] = src[0]
      dst[1] = src[1]
      dst[2] = src[2]
    case 4:
      dst[0] = src[0]
      dst[1] = src[1]
      dst[2] = src[2]
      dst[3] = src[3]
    default: dst.update(from: src, count: stride)
    }
  }

  private func growData() {
    let newCap = dataCapacity * 2
    let nextData = UnsafeMutablePointer<Int64>.allocate(capacity: newCap * max(stride, 1))
    nextData.update(from: dataPtr, count: count * stride)
    dataPtr.deallocate()
    dataPtr = nextData

    let nextParents = UnsafeMutablePointer<Int32>.allocate(capacity: newCap)
    nextParents.update(from: parentsPtr, count: count)
    parentsPtr.deallocate()
    parentsPtr = nextParents

    let nextDepths = UnsafeMutablePointer<Int32>.allocate(capacity: newCap)
    nextDepths.update(from: depthsPtr, count: count)
    depthsPtr.deallocate()
    depthsPtr = nextDepths

    dataCapacity = newCap
  }

  private func growSlots() {
    let newSize = slotCount * 2
    let newMask = newSize - 1
    let nextSlots = UnsafeMutablePointer<UInt64>.allocate(capacity: newSize)
    nextSlots.initialize(repeating: 0, count: newSize)
    for idx in 0..<count {
      let hash = hashTypedWords(dataPtr.advanced(by: idx * stride), stride)
      let tag = hash & 0xffff_ffff_0000_0000
      var slot = Int(truncatingIfNeeded: hash) & newMask
      while nextSlots[slot] != 0 { slot = (slot + 1) & newMask }
      nextSlots[slot] = tag | UInt64(idx + 1)
    }
    slotsPtr.deallocate()
    slotsPtr = nextSlots
    slotCount = newSize
    mask = newMask
  }
}

enum TypedViolationKind {
  case none
  case initialInvariant(index: Int, state: [Int64])
  case successorInvariant(parentIndex: Int, invIndex: Int, state: [Int64], isNew: Bool)
  case deadlock(stateIndex: Int)
}

struct TypedInitSink: TypedSuccessorSink {
  let program: TypedProgram
  let store: TypedStateStore
  let vm: TypedVMState
  var generatedStates = 0
  var progressCounts: [Int] = []
  var hasExcludedState = false
  var violation: TypedViolationKind = .none

  mutating func emit(
    state: UnsafePointer<Int64>, next: UnsafePointer<Int64>, modifiedVars: UInt64
  ) -> TypedEmitStatus {
    if generatedStates > 1 && (generatedStates & (generatedStates - 1)) == 0 {
      progressCounts.append(generatedStates)
    }
    generatedStates += 1
    var isInModel = true
    for con in program.constraints {
      if !evalTypedCode(program, con.codeStart, con.codeEnd, state, next, vm) { return .deopt }
      if vm.regs[Int(con.resultReg)] == 0 {
        isInModel = false
        break
      }
    }
    if isInModel {
      let inserted = store.insert(state, parent: -1, depth: 1)
      if !inserted.inserted { return .ok }
    } else {
      hasExcludedState = true
    }
    for (idx, inv) in program.invariants.enumerated() {
      if !evalTypedCode(program, inv.codeStart, inv.codeEnd, state, next, vm) { return .deopt }
      if vm.regs[Int(inv.resultReg)] == 0 {
        var copy = [Int64](repeating: 0, count: program.layout.totalWords)
        for i in 0..<program.layout.totalWords { copy[i] = state[i] }
        violation = .initialInvariant(index: idx, state: copy)
        return .stop
      }
    }
    return .ok
  }
}

private struct TypedNextSink: TypedSuccessorSink {
  let program: TypedProgram
  let store: TypedStateStore
  let vm: TypedVMState
  var currentParentIndex = 0
  var currentDepth: Int32 = 1
  var generatedStates = 0
  var newStateCount = 0
  var successorCount = 0
  var maxDepth = 1
  var hasExcludedState = false
  var violation: TypedViolationKind = .none

  mutating func emit(
    state: UnsafePointer<Int64>, next: UnsafePointer<Int64>, modifiedVars: UInt64
  ) -> TypedEmitStatus {
    generatedStates += 1
    successorCount += 1
    var isInModel = true
    for con in program.constraints {
      if !evalTypedCode(program, con.codeStart, con.codeEnd, next, next, vm) { return .deopt }
      if vm.regs[Int(con.resultReg)] == 0 {
        isInModel = false
        break
      }
    }
    var isNew = false
    if isInModel {
      let res = store.insert(next, parent: Int32(currentParentIndex), depth: currentDepth + 1)
      isNew = res.inserted
      if isNew {
        newStateCount += 1
        if Int(currentDepth) + 1 > maxDepth { maxDepth = Int(currentDepth) + 1 }
      }
    } else {
      hasExcludedState = true
    }
    if isNew || !isInModel {
      for (idx, inv) in program.invariants.enumerated() {
        if (modifiedVars & inv.readsVars) == 0 { continue }
        if !evalTypedCode(program, inv.codeStart, inv.codeEnd, next, next, vm) { return .deopt }
        if vm.regs[Int(inv.resultReg)] == 0 {
          var copy = [Int64](repeating: 0, count: program.layout.totalWords)
          for i in 0..<program.layout.totalWords { copy[i] = next[i] }
          violation = .successorInvariant(
            parentIndex: currentParentIndex, invIndex: idx, state: copy, isNew: isNew)
          return .stop
        }
      }
    }
    return .ok
  }
}

func isTypedTierEligible(
  options: CheckOptions, config: ModelConfig, search: Search,
  hasLiveness: Bool
) throws -> Bool {
  if options.isTypedTierDisabled
    || ProcessInfo.processInfo.environment["TLA_DISABLE_TYPED"] == "1"
  {
    return false
  }
  if options.maxStoredValues != nil || options.maxHeapObjects != nil || options.coverage != nil
    || options.dump != nil || options.stateGraph != nil || options.isContinued == true
    || options.isViewPrinted == true
  {
    return false
  }
  if hasLiveness || !search.properties.liveness.isEmpty
    || !search.properties.initialPredicates.isEmpty
    || !search.properties.actionProperties.isEmpty || search.isSymmetric || search.isViewed
    || search.isFingerprintedLikeTlc || search.isNextReplayed
    || search.spec.scope != nil
  {
    return false
  }
  if config.periodic != nil || config.rlReward != nil || config.alias != nil
    || config.symmetry != nil || config.view != nil || !config.actionConstraints.isEmpty
    || !config.postconditions.isEmpty || !config.possible.isEmpty
  {
    return false
  }
  if !(options.moduleOperators?.isEmpty ?? true)
    || !(options.settings.runtimeInvariants?.isEmpty ?? true)
  {
    return false
  }
  let environment = search.environment
  if environment.variables.isEmpty || environment.variables.count > 64
    || options.allowsWideIntegers
  {
    return false
  }
  if search.spec.`init` == nil || search.spec.next == nil { return false }
  if try search.isImpure() { return false }
  return true
}

func runTypedTierIfEligible(search: StateSearch) throws -> CheckResult? {
  guard
    try isTypedTierEligible(
      options: search.options, config: search.config, search: search.search,
      hasLiveness: search.liveness != nil)
  else {
    return nil
  }
  let compiler = TypedCompiler(
    search: search.search, environment: search.environment, config: search.config)
  let program: TypedProgram
  do {
    program = try compiler.compile()
  } catch is TypedDecline {
    return nil
  }
  if ProcessInfo.processInfo.environment["TLA_TYPED_DIAGNOSTICS"] == "1" {
    writeStderr("TLA_TYPED_ACCEPTED\n")
  }
  return try executeTypedProgram(program, on: search)
}

func executeTypedProgram(_ program: TypedProgram, on search: StateSearch) throws -> CheckResult? {
  let stride = program.layout.totalWords
  let seqPool = program.usesSeqPool ? TypedSeqPool() : nil
  let vm = TypedVMState(registerCount: program.registerCount, seqPool: seqPool)
  let store = TypedStateStore(stride: stride)
  let curBuf = UnsafeMutablePointer<Int64>.allocate(capacity: max(stride, 1))
  let nextBuf = UnsafeMutablePointer<Int64>.allocate(capacity: max(stride, 1))
  curBuf.initialize(repeating: 0, count: max(stride, 1))
  nextBuf.initialize(repeating: 0, count: max(stride, 1))
  defer {
    curBuf.deinitialize(count: max(stride, 1))
    curBuf.deallocate()
    nextBuf.deinitialize(count: max(stride, 1))
    nextBuf.deallocate()
  }

  try search.options.onProgress?(.initialStatesStarted)
  search.didEmitInitialStatesStarted = true
  var initSink = TypedInitSink(program: program, store: store, vm: vm)
  let initStatus = executeTypedStmts(
    program, program.initStart, program.initEnd, curBuf, nextBuf, vm, &initSink)
  if initStatus == .deopt { return nil }
  // Replay failures in the interpreter so _TLCTrace sees the original states and actions.
  let needsBinaryTrace = search.options.traceSpec?.traceFile != nil
  if needsBinaryTrace && initStatus == .stop { return nil }
  for count in initSink.progressCounts {
    try search.options.onProgress?(.initialStatesProgress(InitialStatesProgress(count: count)))
  }
  if case .initialInvariant(let invIdx, let rawState) = initSink.violation {
    let decoded = rawState.withUnsafeBufferPointer { buffer in
      buffer.baseAddress.map { program.layout.decodeState($0, seqPool: seqPool) } ?? ValueArray()
    }
    search.runtime.generatedStates = initSink.generatedStates
    search.runtime.distinctStates = store.count + (initSink.hasExcludedState ? 1 : 0)
    search.runtime.queueSize = store.count
    search.runtime.diameter = 1
    search.hasExcludedState = initSink.hasExcludedState
    let behavior = try search.traceInitialViolation(decoded)
    return try search.reportViolation(
      .invariantViolation,
      Violation(
        name: program.invariantNames[invIdx], trace: behavior.trace,
        traceOutput: behavior.traceOutput, trailingOutput: behavior.trailingOutput,
        traceFailure: behavior.traceFailure),
      search.getStepState)
  }

  let initialStates = InitialStates(generated: initSink.generatedStates, distinct: store.count)
  try search.options.onProgress?(.initialStatesComputed(initialStates: initialStates))
  search.didEmitInitialStatesComputed = true
  var nextSink = TypedNextSink(program: program, store: store, vm: vm)
  nextSink.generatedStates = initSink.generatedStates
  nextSink.hasExcludedState = initSink.hasExcludedState
  nextSink.maxDepth = store.count == 0 ? 0 : 1
  var outDegrees = [Int](repeating: 0, count: outDegreeBuckets)

  var queueIdx = 0
  while queueIdx < store.count {
    store.copyState(at: queueIdx, into: curBuf)
    nextSink.currentParentIndex = queueIdx
    nextSink.currentDepth = store.depthsPtr[queueIdx]
    nextSink.newStateCount = 0
    nextSink.successorCount = 0
    let status = executeTypedStmts(
      program, program.nextStart, program.nextEnd, curBuf, nextBuf, vm, &nextSink)
    if status == .deopt { return nil }
    if needsBinaryTrace
      && (status == .stop || (nextSink.successorCount == 0 && program.isDeadlockChecked))
    {
      return nil
    }
    if case .successorInvariant(let parentIdx, let invIdx, let rawState, let isNew) = nextSink
      .violation
    {
      return try buildTypedViolationResult(
        program: program, store: store, seqPool: seqPool, search: search,
        initialStates: initialStates, outDegrees: outDegrees,
        generatedStates: nextSink.generatedStates, distinctStates: store.count,
        queuedStates: store.count - queueIdx - (isNew ? 2 : 1), depth: nextSink.maxDepth,
        hasExcludedState: nextSink.hasExcludedState, parentIndex: parentIdx,
        violatedName: program.invariantNames[invIdx], successorWords: rawState, isDeadlock: false)
    }
    if nextSink.successorCount == 0 && program.isDeadlockChecked {
      var partial = outDegrees
      partial[0] += 1
      return try buildTypedViolationResult(
        program: program, store: store, seqPool: seqPool, search: search,
        initialStates: initialStates, outDegrees: partial,
        generatedStates: nextSink.generatedStates, distinctStates: store.count,
        queuedStates: store.count - queueIdx - 1, depth: nextSink.maxDepth,
        hasExcludedState: nextSink.hasExcludedState, parentIndex: queueIdx,
        violatedName: "deadlock", successorWords: nil, isDeadlock: true)
    }
    outDegrees[min(nextSink.newStateCount, outDegreeBuckets - 1)] += 1
    queueIdx += 1
  }

  let distinct = store.count
  let generated = nextSink.generatedStates
  let distance = try computeTypedFingerprintDistance(
    program: program, store: store, seqPool: seqPool,
    options: search.options, distinctStates: distinct, generatedStates: generated)
  return CheckResult(
    status: .success,
    violation: nil,
    failure: nil,
    generatedStates: generated,
    distinctStates: distinct,
    queuedStates: 0,
    depth: generated == 0 ? 0 : max(nextSink.maxDepth, 1),
    initialStates: initialStates,
    outDegrees: outDegrees,
    fingerprintDistance: distance,
    traceSpec: nil,
    coverage: nil)
}

func computeTypedFingerprintDistance(
  program: TypedProgram,
  store: TypedStateStore,
  seqPool: TypedSeqPool?,
  options: CheckOptions,
  distinctStates: Int,
  generatedStates: Int
) throws -> Int64? {
  if options.isFingerprintDistanceSkipped == true
    || !isActualProbabilityShown(distinctStates, generatedStates)
  {
    return nil
  }
  let tables = try TypedFingerprintTables(polynomialIndex: getActiveFingerprintPolynomialIndex())
  let fingerprinter = try TypedStateFingerprinter(
    tables: tables, atoms: program.layout.atoms,
    shapes: program.layout.shapes, order: program.layout.tlcOrder)
  let stride = program.layout.totalWords
  return try getFingerprintDistance(distinctStates, generatedStates) { visit in
    var fps = [Int64](repeating: 0, count: distinctStates)
    let base = store.dataPtr
    for idx in 0..<distinctStates {
      fps[idx] = Int64(
        bitPattern: fingerprinter.fingerprintState(base.advanced(by: idx * stride), seqPool))
    }
    try visit(&fps)
  }
}

private func buildTypedViolationResult(
  program: TypedProgram,
  store: TypedStateStore,
  seqPool: TypedSeqPool?,
  search: StateSearch,
  initialStates: InitialStates,
  outDegrees: [Int],
  generatedStates: Int,
  distinctStates: Int,
  queuedStates: Int,
  depth: Int,
  hasExcludedState: Bool,
  parentIndex: Int,
  violatedName: String,
  successorWords: [Int64]?,
  isDeadlock: Bool
) throws -> CheckResult {
  var chain: [Int] = []
  var cur = parentIndex
  while cur >= 0 {
    chain.append(cur)
    cur = Int(store.parentsPtr[cur])
  }
  chain.reverse()
  let stride = program.layout.totalWords
  search.states = []
  search.parents = []
  search.actions = []
  search.stepActions = []
  search.depths = []
  let stateBuf = UnsafeMutablePointer<Int64>.allocate(capacity: max(stride, 1))
  defer { stateBuf.deallocate() }
  let nextActionName = search.config.next ?? search.search.spec.next?.name
  for (pos, idx) in chain.enumerated() {
    store.copyState(at: idx, into: stateBuf)
    let decoded = program.layout.decodeState(stateBuf, seqPool: seqPool)
    search.states.append(decoded)
    search.parents.append(pos - 1)
    search.actions.append(pos == 0 ? nil : nextActionName)
    search.stepActions.append(nil)
    search.depths.append(pos + 1)
  }
  search.fingerprintStates.items = search.states
  search.computedInitialStates = initialStates
  search.hasExcludedState = hasExcludedState
  search.outDegrees = outDegrees
  search.runtime.generatedStates = generatedStates
  search.runtime.distinctStates = distinctStates
  search.runtime.queueSize = queuedStates
  search.runtime.diameter = max(depth, 1)
  let lastPos = search.states.count - 1
  if isDeadlock {
    let trace = try search.traces.getStateTrace(lastPos)
    return search.withOutDegrees(
      try search.reportViolation(
        .deadlock,
        Violation(
          name: "deadlock", trace: trace.trace, traceOutput: trace.traceOutput,
          trailingOutput: trace.trailingOutput, traceFailure: trace.traceFailure)),
      outDegrees)
  }
  guard let successorWords else {
    throw TlaEvaluationError("Missing successor state for typed invariant violation")
  }
  let succDecoded = successorWords.withUnsafeBufferPointer { buffer in
    buffer.baseAddress.map { program.layout.decodeState($0, seqPool: seqPool) } ?? ValueArray()
  }
  let behavior = try search.getViolationTrace(
    lastPos, Successor(state: succDecoded, action: nextActionName), true, nil)
  return search.withOutDegrees(
    try search.reportViolation(
      .invariantViolation,
      Violation(
        name: violatedName, trace: behavior.trace, traceOutput: behavior.traceOutput,
        trailingOutput: behavior.trailingOutput, traceFailure: behavior.traceFailure)),
    outDegrees)
}
