/// tla-ts src/typescript/spec/proof-slice.ts
import Foundation

struct SliceModule {
  let name: String
  let text: String
}

struct SliceOptions {
  let roots: [String]
  let isCut: (String) -> Bool
  let replaced: OrderedMap<String, String>
}

struct Unfolding {
  let domain: String
  let body: String
  let unfold: String
  let premise: String?
  let enter: String?
  let condition: Expression?
}

struct Slice {
  let constants: [String]
  let variables: [String]
  let cut: [OperatorParam]
  let units: [String]
  let defined: OrderedSet<String>
  let recursive: OrderedSet<String>
  let unfoldings: OrderedMap<String, Unfolding>
  let definitions: OrderedMap<String, Definition>
}

private struct Pooled {
  let definition: Definition
  let text: String
  let references: [String]
}

private let sliceHookNames: Set<String> = [
  "CallCode",
  "LoopIteration",
  "CallBuiltin",
  "InstantiateCode",
  "SourceUnits",
  "RunBody",
  "ResumeCode",
  "HostTimeZone",
  "HostFileLocation",
  "HostFilePath",
  "HostModulePackageJson",
  "HostReactFile",
  "HostProcess",
  "HostBuiltinModule",
  "HostNavigator",
  "HostEntryFrames",
  "HostDefaultStackTraceLimit",
  "HostDateFormat",
  "HostLocale",
  "HostRealmFact",
  "HostParseDate",
  "HostCalendarYear",
  "HostCalendarMonthDay",
  "HostIntl",
  "HostLearn",
  "HostDomOwners",
  "IsEmptyFunctionCode",
  "IsRuntimeNamedClass",
  "ModuleNode",
  "ModuleDeclarations",
]

private func isAsciiIdentByte(_ byte: UInt8) -> Bool {
  (byte >= 0x41 && byte <= 0x5a)
    || (byte >= 0x61 && byte <= 0x7a)
    || (byte >= 0x30 && byte <= 0x39)
    || byte == 0x5f
}

private func isPlainIdentifier(_ name: String) -> Bool {
  let bytes = Array(name.utf8)
  guard !bytes.isEmpty else { return false }
  return bytes.allSatisfy(isAsciiIdentByte)
}

private func hasAtLeastFourEquals(_ line: String) -> Bool {
  let bytes = Array(line.utf8)
  guard bytes.count >= 4 else { return false }
  return bytes[0] == 0x3d && bytes[1] == 0x3d && bytes[2] == 0x3d && bytes[3] == 0x3d
}

private func trimTrailingAsciiWhitespace(_ text: String) -> String {
  var bytes = Array(text.utf8)
  while let last = bytes.last,
    last == 0x20 || last == 0x09 || last == 0x0d || last == 0x0a || last == 0x0c || last == 0x0b
  {
    bytes.removeLast()
  }
  return String(decoding: bytes, as: UTF8.self)
}

private func replaceHookNames(_ text: String, _ getHook: (String) -> String) -> String {
  let bytes = Array(text.utf8)
  var output: [UInt8] = []
  output.reserveCapacity(bytes.count)
  var index = 0
  while index < bytes.count {
    let byte = bytes[index]
    if isAsciiIdentByte(byte) && (index == 0 || !isAsciiIdentByte(bytes[index - 1])) {
      var end = index + 1
      while end < bytes.count && isAsciiIdentByte(bytes[end]) {
        end += 1
      }
      if end < bytes.count && bytes[end] == 0x28 {
        let token = String(decoding: bytes[index..<end], as: UTF8.self)
        if sliceHookNames.contains(token) {
          output.append(contentsOf: getHook(token).utf8)
          index = end
          continue
        }
      }
      output.append(contentsOf: bytes[index..<end])
      index = end
      continue
    }
    output.append(byte)
    index += 1
  }
  return String(decoding: output, as: UTF8.self)
}

private func slicePatternNames(_ pattern: BoundPattern) -> [String] {
  if pattern.kind == .name {
    return pattern.name.map { [$0] } ?? []
  }
  return pattern.names
}

private func sliceBoundNames(_ bounds: [Bound]) -> [String] {
  bounds.flatMap { slicePatternNames($0.pattern) }
}

private func sliceAddNames(_ bound: OrderedSet<String>, _ names: [String]) -> OrderedSet<String> {
  if names.isEmpty { return bound }
  let copy = OrderedSet(bound.items)
  for name in names { copy.add(name) }
  return copy
}

private func sliceCollectReferences(
  _ expression: Expression, _ bound: OrderedSet<String>, _ found: OrderedSet<String>
) {
  func visit(_ inner: Expression) {
    sliceCollectReferences(inner, bound, found)
  }
  func visitBounds(_ bounds: [Bound]) {
    for item in bounds { visit(item.set) }
  }
  switch expression.kind {
  case .number, .decimal, .string, .exceptAt:
    return
  case .identifier:
    if let name = expression.name, !bound.has(name) { found.add(name) }
  case .apply:
    if let operatorName = expression.operatorName, !bound.has(operatorName) {
      found.add(operatorName)
    }
    for argument in expression.args { visit(argument) }
  case .operatorReference:
    if let operatorName = expression.operatorName, !bound.has(operatorName) {
      found.add(operatorName)
    }
  case .lambda:
    if let body = expression.body {
      sliceCollectReferences(body, sliceAddNames(bound, expression.params), found)
    }
  case .and, .or:
    for operand in expression.operands { visit(operand) }
  case .prime, .unchanged, .enabled, .always, .eventually, .selection:
    if let inner = expression.expression { visit(inner) }
  case .ifThenElse:
    if let condition = expression.condition { visit(condition) }
    if let consequent = expression.consequent { visit(consequent) }
    if let alternative = expression.alternative { visit(alternative) }
  case .caseOf:
    for arm in expression.arms {
      visit(arm.condition)
      visit(arm.body)
    }
    if let other = expression.other { visit(other) }
  case .letIn:
    let inner = sliceAddNames(bound, expression.definitions.map(\.name))
    for definition in expression.definitions {
      sliceCollectDefinitionReferences(definition, inner, found)
    }
    if let body = expression.body {
      sliceCollectReferences(body, inner, found)
    }
  case .forall, .exists:
    visitBounds(expression.bounds)
    if let body = expression.body {
      sliceCollectReferences(
        body, sliceAddNames(bound, sliceBoundNames(expression.bounds)), found)
    }
  case .unboundedQuantifier:
    if let body = expression.body {
      sliceCollectReferences(body, sliceAddNames(bound, expression.names ?? []), found)
    }
  case .choose:
    if let set = expression.set { visit(set) }
    if let body = expression.body {
      let names = expression.pattern.map(slicePatternNames) ?? []
      sliceCollectReferences(body, sliceAddNames(bound, names), found)
    }
  case .setEnumeration, .tuple:
    for element in expression.elements { visit(element) }
  case .setFilter:
    if let boundItem = expression.bound {
      visit(boundItem.set)
      if let predicate = expression.predicate {
        sliceCollectReferences(
          predicate, sliceAddNames(bound, slicePatternNames(boundItem.pattern)), found)
      }
    }
  case .setMap:
    visitBounds(expression.bounds)
    if let inner = expression.expression {
      sliceCollectReferences(
        inner, sliceAddNames(bound, sliceBoundNames(expression.bounds)), found)
    }
  case .functionConstruction:
    visitBounds(expression.bounds)
    if let body = expression.body {
      sliceCollectReferences(
        body, sliceAddNames(bound, sliceBoundNames(expression.bounds)), found)
    }
  case .functionSet:
    if let domain = expression.domain { visit(domain) }
    if let range = expression.range { visit(range) }
  case .record, .recordSet:
    for field in expression.fields { visit(field.value) }
  case .except:
    if let function = expression.function { visit(function) }
    for update in expression.updates {
      for step in update.path where step.kind == .index {
        for argument in step.args { visit(argument) }
      }
      visit(update.value)
    }
  case .enabledVariable:
    if let substitution = expression.substitution { visit(substitution) }
  case .functionApplication:
    if let function = expression.function { visit(function) }
    for argument in expression.args { visit(argument) }
  case .bracket:
    for argument in expression.args { visit(argument) }
  case .fieldAccess:
    if let record = expression.record { visit(record) }
  case .product:
    for factor in expression.factors { visit(factor) }
  case .boxAction, .angleAction:
    if let action = expression.action { visit(action) }
    if let sub = expression.`subscript` { visit(sub) }
  case .weakFairness, .strongFairness:
    if let sub = expression.`subscript` { visit(sub) }
    if let action = expression.action { visit(action) }
  case .label:
    if let body = expression.body {
      sliceCollectReferences(body, sliceAddNames(bound, expression.params), found)
    }
  case .subexpression:
    for selector in expression.selectors {
      if selector.kind == .name, let name = selector.name { found.add(name) }
      if selector.kind == .name || selector.kind == .bound {
        for argument in selector.args { visit(argument) }
      }
    }
  }
}

private func sliceCollectDefinitionReferences(
  _ definition: Definition, _ bound: OrderedSet<String>, _ found: OrderedSet<String>
) {
  if definition.kind == .function {
    for item in definition.bounds { sliceCollectReferences(item.set, bound, found) }
    sliceCollectReferences(
      definition.body, sliceAddNames(bound, sliceBoundNames(definition.bounds)), found)
    return
  }
  sliceCollectReferences(
    definition.body, sliceAddNames(bound, definition.params.map(\.name)), found)
}

private func sliceMapBounds(_ bounds: [Bound], _ transform: (Expression) -> Expression) -> [Bound] {
  bounds.map { Bound(pattern: $0.pattern, set: transform($0.set)) }
}

private func sliceMapChildren(
  _ expression: Expression, _ transform: (Expression) -> Expression
) -> Expression {
  switch expression.kind {
  case .number, .decimal, .string, .exceptAt, .identifier, .operatorReference, .subexpression:
    return expression
  case .apply:
    let copy = expression.copy()
    copy.args = expression.args.map(transform)
    return copy
  case .lambda:
    let copy = expression.copy()
    copy.body = expression.body.map(transform)
    return copy
  case .and, .or:
    let copy = expression.copy()
    copy.operands = expression.operands.map(transform)
    return copy
  case .prime, .unchanged, .enabled, .always, .eventually, .selection:
    let copy = expression.copy()
    copy.expression = expression.expression.map(transform)
    return copy
  case .ifThenElse:
    let copy = expression.copy()
    copy.condition = expression.condition.map(transform)
    copy.consequent = expression.consequent.map(transform)
    copy.alternative = expression.alternative.map(transform)
    return copy
  case .caseOf:
    let copy = expression.copy()
    copy.arms = expression.arms.map {
      CaseArm(condition: transform($0.condition), body: transform($0.body), range: $0.range)
    }
    copy.other = expression.other.map(transform)
    return copy
  case .letIn:
    let copy = expression.copy()
    copy.definitions = expression.definitions.map { definition in
      let mapped = cloneDefinition(definition, body: transform(definition.body))
      if definition.kind == .function {
        mapped.bounds = sliceMapBounds(definition.bounds, transform)
      }
      return mapped
    }
    copy.body = expression.body.map(transform)
    return copy
  case .forall, .exists:
    let copy = expression.copy()
    copy.bounds = sliceMapBounds(expression.bounds, transform)
    copy.body = expression.body.map(transform)
    return copy
  case .unboundedQuantifier, .label:
    let copy = expression.copy()
    copy.body = expression.body.map(transform)
    return copy
  case .choose:
    let copy = expression.copy()
    copy.set = expression.set.map(transform)
    copy.body = expression.body.map(transform)
    return copy
  case .setEnumeration, .tuple:
    let copy = expression.copy()
    copy.elements = expression.elements.map(transform)
    return copy
  case .setFilter:
    let copy = expression.copy()
    if let boundItem = expression.bound {
      copy.bound = Bound(pattern: boundItem.pattern, set: transform(boundItem.set))
    }
    copy.predicate = expression.predicate.map(transform)
    return copy
  case .setMap:
    let copy = expression.copy()
    copy.bounds = sliceMapBounds(expression.bounds, transform)
    copy.expression = expression.expression.map(transform)
    return copy
  case .functionConstruction:
    let copy = expression.copy()
    copy.bounds = sliceMapBounds(expression.bounds, transform)
    copy.body = expression.body.map(transform)
    return copy
  case .functionSet:
    let copy = expression.copy()
    copy.domain = expression.domain.map(transform)
    copy.range = expression.range.map(transform)
    return copy
  case .record, .recordSet:
    let copy = expression.copy()
    copy.fields = expression.fields.map {
      RecordField(name: $0.name, value: transform($0.value), location: $0.location)
    }
    return copy
  case .except:
    let copy = expression.copy()
    copy.function = expression.function.map(transform)
    copy.updates = expression.updates.map { update in
      ExceptUpdate(
        path: update.path.map { step in
          step.kind == .index
            ? ExceptPathStep(
              kind: step.kind, name: step.name, args: step.args.map(transform),
              tupleRange: step.tupleRange)
            : step
        },
        value: transform(update.value),
        range: update.range)
    }
    return copy
  case .enabledVariable:
    let copy = expression.copy()
    copy.substitution = expression.substitution.map(transform)
    return copy
  case .functionApplication:
    let copy = expression.copy()
    copy.function = expression.function.map(transform)
    copy.args = expression.args.map(transform)
    return copy
  case .bracket:
    let copy = expression.copy()
    copy.args = expression.args.map(transform)
    return copy
  case .fieldAccess:
    let copy = expression.copy()
    copy.record = expression.record.map(transform)
    return copy
  case .product:
    let copy = expression.copy()
    copy.factors = expression.factors.map(transform)
    return copy
  case .boxAction, .angleAction:
    let copy = expression.copy()
    copy.action = expression.action.map(transform)
    copy.`subscript` = expression.`subscript`.map(transform)
    return copy
  case .weakFairness, .strongFairness:
    let copy = expression.copy()
    copy.`subscript` = expression.`subscript`.map(transform)
    copy.action = expression.action.map(transform)
    return copy
  }
}

private func sliceMapExpression(
  _ expression: Expression, _ rewrite: (Expression) -> Expression
) -> Expression {
  rewrite(sliceMapChildren(expression) { inner in sliceMapExpression(inner, rewrite) })
}

private func cloneDefinition(_ definition: Definition, body: Expression) -> Definition {
  let copy = Definition(
    kind: definition.kind,
    name: definition.name,
    body: body,
    isLocal: definition.isLocal,
    isRecursive: definition.isRecursive,
    location: definition.location)
  copy.sourceName = definition.sourceName
  copy.params = definition.params
  copy.bodyRange = definition.bodyRange
  copy.head = definition.head
  copy.theoremRange = definition.theoremRange
  copy.bounds = definition.bounds
  copy.isSelfReferential = definition.isSelfReferential
  copy.statement = definition.statement
  copy.isLetSubstitute = definition.isLetSubstitute
  copy.standardDefinition = definition.standardDefinition
  return copy
}

private func compareUtf16Strings(_ left: String, _ right: String) -> Int {
  let a = Array(left.utf16)
  let b = Array(right.utf16)
  let count = min(a.count, b.count)
  for index in 0..<count {
    if a[index] != b[index] {
      return a[index] < b[index] ? -1 : 1
    }
  }
  if a.count != b.count {
    return a.count < b.count ? -1 : 1
  }
  return 0
}

private func getUnitTexts(_ text: String, _ module: Module) throws -> OrderedMap<Int, String> {
  let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
  var starts: [Int] = []
  var rawEnds: [Int] = []
  for unit in module.units {
    if unit.kind == .definition, let definition = unit.definition {
      let line = definition.location.line
      if line > 0 {
        starts.append(line)
        rawEnds.append(line)
      }
    } else if unit.kind == .module, let submodule = unit.module {
      let line = submodule.location.line
      if line > 0 { rawEnds.append(line) }
    } else {
      let line = unit.location.line
      if line > 0 { rawEnds.append(line) }
    }
  }
  var lastSeparator = -1
  for index in stride(from: lines.count - 1, through: 0, by: -1) {
    if hasAtLeastFourEquals(lines[index]) {
      lastSeparator = index
      break
    }
  }
  let endMarker = lastSeparator + 1
  if endMarker > 0 { rawEnds.append(endMarker) }
  let ends = try ArraySort.sort(rawEnds) { left, right in left - right }
  let result = OrderedMap<Int, String>()
  for start in starts {
    let end = ends.first(where: { $0 > start }) ?? (lines.count + 1)
    let sliceStart = max(0, min(start - 1, lines.count))
    let sliceEnd = max(sliceStart, min(end - 1, lines.count))
    let body = lines[sliceStart..<sliceEnd].joined(separator: "\n")
    result.set(start, trimTrailingAsciiWhitespace(body))
  }
  return result
}

private func renameHooks(_ expression: Expression, _ getHook: (String) -> String) -> Expression {
  sliceMapExpression(expression) { inner in
    guard inner.kind == .apply,
      let operatorName = inner.operatorName,
      sliceHookNames.contains(operatorName)
    else {
      return inner
    }
    let copy = inner.copy()
    copy.operatorName = getHook(operatorName)
    return copy
  }
}

private func sortFields(_ definition: Definition) throws -> (definition: Definition, text: String)?
{
  var isSorted = true
  let body = try sliceMapExpressionThrowing(definition.body) { inner in
    guard inner.kind == .record || inner.kind == .recordSet else { return inner }
    let fields = try ArraySort.sort(inner.fields) { left, right in
      compareUtf16Strings(left.name, right.name) < 0 ? -1 : 1
    }
    var isUnchanged = true
    if fields.count == inner.fields.count {
      for index in 0..<fields.count {
        if fields[index].name != inner.fields[index].name
          || fields[index].value !== inner.fields[index].value
        {
          isUnchanged = false
          break
        }
      }
    } else {
      isUnchanged = false
    }
    if isUnchanged { return inner }
    isSorted = false
    let copy = inner.copy()
    copy.fields = fields
    return copy
  }
  if isSorted { return nil }
  let sorted = cloneDefinition(definition, body: body)
  guard let text = try printOperator(sorted) else { return nil }
  return (sorted, text)
}

private func sliceMapChildrenThrowing(
  _ expression: Expression, _ transform: (Expression) throws -> Expression
) throws -> Expression {
  switch expression.kind {
  case .number, .decimal, .string, .exceptAt, .identifier, .operatorReference, .subexpression:
    return expression
  case .apply:
    let copy = expression.copy()
    copy.args = try expression.args.map(transform)
    return copy
  case .lambda:
    let copy = expression.copy()
    copy.body = try expression.body.map(transform)
    return copy
  case .and, .or:
    let copy = expression.copy()
    copy.operands = try expression.operands.map(transform)
    return copy
  case .prime, .unchanged, .enabled, .always, .eventually, .selection:
    let copy = expression.copy()
    copy.expression = try expression.expression.map(transform)
    return copy
  case .ifThenElse:
    let copy = expression.copy()
    copy.condition = try expression.condition.map(transform)
    copy.consequent = try expression.consequent.map(transform)
    copy.alternative = try expression.alternative.map(transform)
    return copy
  case .caseOf:
    let copy = expression.copy()
    copy.arms = try expression.arms.map {
      CaseArm(condition: try transform($0.condition), body: try transform($0.body), range: $0.range)
    }
    copy.other = try expression.other.map(transform)
    return copy
  case .letIn:
    let copy = expression.copy()
    copy.definitions = try expression.definitions.map { definition in
      let mapped = cloneDefinition(definition, body: try transform(definition.body))
      if definition.kind == .function {
        mapped.bounds = try definition.bounds.map {
          Bound(pattern: $0.pattern, set: try transform($0.set))
        }
      }
      return mapped
    }
    copy.body = try expression.body.map(transform)
    return copy
  case .forall, .exists:
    let copy = expression.copy()
    copy.bounds = try expression.bounds.map {
      Bound(pattern: $0.pattern, set: try transform($0.set))
    }
    copy.body = try expression.body.map(transform)
    return copy
  case .unboundedQuantifier, .label:
    let copy = expression.copy()
    copy.body = try expression.body.map(transform)
    return copy
  case .choose:
    let copy = expression.copy()
    copy.set = try expression.set.map(transform)
    copy.body = try expression.body.map(transform)
    return copy
  case .setEnumeration, .tuple:
    let copy = expression.copy()
    copy.elements = try expression.elements.map(transform)
    return copy
  case .setFilter:
    let copy = expression.copy()
    if let boundItem = expression.bound {
      copy.bound = Bound(pattern: boundItem.pattern, set: try transform(boundItem.set))
    }
    copy.predicate = try expression.predicate.map(transform)
    return copy
  case .setMap:
    let copy = expression.copy()
    copy.bounds = try expression.bounds.map {
      Bound(pattern: $0.pattern, set: try transform($0.set))
    }
    copy.expression = try expression.expression.map(transform)
    return copy
  case .functionConstruction:
    let copy = expression.copy()
    copy.bounds = try expression.bounds.map {
      Bound(pattern: $0.pattern, set: try transform($0.set))
    }
    copy.body = try expression.body.map(transform)
    return copy
  case .functionSet:
    let copy = expression.copy()
    copy.domain = try expression.domain.map(transform)
    copy.range = try expression.range.map(transform)
    return copy
  case .record, .recordSet:
    let copy = expression.copy()
    copy.fields = try expression.fields.map {
      RecordField(name: $0.name, value: try transform($0.value), location: $0.location)
    }
    return copy
  case .except:
    let copy = expression.copy()
    copy.function = try expression.function.map(transform)
    copy.updates = try expression.updates.map { update in
      ExceptUpdate(
        path: try update.path.map { step in
          step.kind == .index
            ? ExceptPathStep(
              kind: step.kind, name: step.name, args: try step.args.map(transform),
              tupleRange: step.tupleRange)
            : step
        },
        value: try transform(update.value),
        range: update.range)
    }
    return copy
  case .enabledVariable:
    let copy = expression.copy()
    copy.substitution = try expression.substitution.map(transform)
    return copy
  case .functionApplication:
    let copy = expression.copy()
    copy.function = try expression.function.map(transform)
    copy.args = try expression.args.map(transform)
    return copy
  case .bracket:
    let copy = expression.copy()
    copy.args = try expression.args.map(transform)
    return copy
  case .fieldAccess:
    let copy = expression.copy()
    copy.record = try expression.record.map(transform)
    return copy
  case .product:
    let copy = expression.copy()
    copy.factors = try expression.factors.map(transform)
    return copy
  case .boxAction, .angleAction:
    let copy = expression.copy()
    copy.action = try expression.action.map(transform)
    copy.`subscript` = try expression.`subscript`.map(transform)
    return copy
  case .weakFairness, .strongFairness:
    let copy = expression.copy()
    copy.`subscript` = try expression.`subscript`.map(transform)
    copy.action = try expression.action.map(transform)
    return copy
  }
}

private func sliceMapExpressionThrowing(
  _ expression: Expression, _ rewrite: (Expression) throws -> Expression
) throws -> Expression {
  try rewrite(
    try sliceMapChildrenThrowing(expression) { inner in
      try sliceMapExpressionThrowing(inner, rewrite)
    })
}

private func getShape(_ name: String, _ arity: Int) -> String {
  arity == 0
    ? name
    : "\(name)(\(Array(repeating: "_", count: arity).joined(separator: ", ")))"
}

private func getComponents(
  _ graph: OrderedMap<String, [String]>, _ roots: [String]
) -> [[String]] {
  let indices = OrderedMap<String, Int>()
  let lows = OrderedMap<String, Int>()
  let onStack = OrderedSet<String>()
  var stack: [String] = []
  var components: [[String]] = []
  var counter = 0
  for root in roots {
    if !graph.has(root) || indices.has(root) { continue }
    var frames: [(name: String, next: Int)] = [(root, 0)]
    indices.set(root, counter)
    lows.set(root, counter)
    counter += 1
    stack.append(root)
    onStack.add(root)
    while let frameIndex = frames.indices.last {
      let frameName = frames[frameIndex].name
      let nextEdge = frames[frameIndex].next
      let edges = graph.get(frameName) ?? []
      if nextEdge < edges.count {
        frames[frameIndex].next = nextEdge + 1
        let target = edges[nextEdge]
        if !indices.has(target) {
          indices.set(target, counter)
          lows.set(target, counter)
          counter += 1
          stack.append(target)
          onStack.add(target)
          frames.append((target, 0))
        } else if onStack.has(target) {
          lows.set(frameName, min(lows.get(frameName) ?? 0, indices.get(target) ?? 0))
        }
        continue
      }
      frames.removeLast()
      if let parentIndex = frames.indices.last {
        let parent = frames[parentIndex].name
        lows.set(parent, min(lows.get(parent) ?? 0, lows.get(frameName) ?? 0))
      }
      if lows.get(frameName) != indices.get(frameName) { continue }
      var component: [String] = []
      while let member = stack.popLast() {
        onStack.delete(member)
        component.append(member)
        if member == frameName { break }
      }
      components.append(component.reversed())
    }
  }
  return components
}

private func isStateful(
  _ name: String, _ pool: OrderedMap<String, Pooled>, _ variables: OrderedSet<String>
) -> Bool {
  let seen = OrderedSet<String>()
  var pending: [String] = [name]
  while let current = pending.popLast() {
    if seen.has(current) { continue }
    seen.add(current)
    for reference in pool.get(current)?.references ?? [] {
      if variables.has(reference) { return true }
      pending.append(reference)
    }
  }
  return false
}

func getSlice(_ modules: [SliceModule], _ options: SliceOptions) throws -> Slice {
  let pool = OrderedMap<String, Pooled>()
  let constants = OrderedMap<String, Int>()
  let replacedArities = OrderedMap<String, Int>()
  var variables: [String] = []
  let getHook: (String) -> String = { name in
    options.replaced.get(name) ?? "Program\(name)"
  }
  for source in modules {
    let module = try parse(source.text, .tlc)
    let texts = try getUnitTexts(source.text, module)
    let isProgram = source.name == "ProgramCode"
    for declaration in module.constants {
      if options.replaced.has(declaration.name) {
        replacedArities.set(declaration.name, declaration.arity)
      } else {
        constants.set(declaration.name, declaration.arity)
      }
    }
    for declaration in module.variables {
      variables.append(declaration.name)
    }
    for definition in module.definitions {
      if !isProgram && sliceHookNames.contains(definition.name) { continue }
      guard let text = texts.get(definition.location.line) else {
        throw TlaTypeScriptPortError(
          "tla-ts can't find the text of \(definition.name) in \(source.name)")
      }
      let found = OrderedSet<String>()
      let rendered =
        isProgram || definition.kind != .operatorDef
        ? definition
        : cloneDefinition(definition, body: renameHooks(definition.body, getHook))
      sliceCollectDefinitionReferences(rendered, OrderedSet<String>(), found)
      let sorted = rendered.kind == .operatorDef ? try sortFields(rendered) : nil
      pool.set(
        definition.name,
        Pooled(
          definition: sorted?.definition ?? rendered,
          text: sorted?.text ?? (isProgram ? text : replaceHookNames(text, getHook)),
          references: found.items))
    }
  }
  for entry in options.replaced.entries {
    let name = entry.key
    let replacement = entry.value
    let target = pool.get(replacement)?.definition
    let arity =
      target?.kind == .operatorDef ? target?.params.count : replacedArities.get(name)
    let paramCount = arity ?? 0
    var params: [OperatorParam] = []
    for index in 0..<paramCount {
      params.append(OperatorParam(name: "p\(index + 1)", arity: 0))
    }
    let location = Point(line: 0, column: 0)
    let head =
      params.isEmpty ? "" : "(\(params.map(\.name).joined(separator: ", ")))"
    let body: Expression
    if params.isEmpty {
      body = Expression(kind: .identifier, location: location)
      body.name = replacement
    } else {
      body = Expression(kind: .apply, location: location)
      body.operatorName = replacement
      body.args = params.map { param in
        let identifier = Expression(kind: .identifier, location: location)
        identifier.name = param.name
        return identifier
      }
    }
    let definition = Definition(
      kind: .operatorDef,
      name: name,
      body: body,
      isLocal: false,
      isRecursive: false,
      location: location)
    definition.params = params
    pool.set(
      name,
      Pooled(
        definition: definition,
        text: "\(name)\(head) == \(replacement)\(head)",
        references: [replacement]))
  }
  let graph = OrderedMap<String, [String]>()
  var cut: [OperatorParam] = []
  var pending = options.roots
  while let name = pending.popLast() {
    if graph.has(name) { continue }
    guard let pooled = pool.get(name) else { continue }
    if options.isCut(name) {
      graph.set(name, [])
      let definition = pooled.definition
      cut.append(
        OperatorParam(
          name: name, arity: definition.kind == .function ? 0 : definition.params.count))
      continue
    }
    let edges = pooled.references.filter { pool.has($0) }
    graph.set(name, edges)
    pending.append(contentsOf: edges)
  }
  let taken = OrderedSet(pool.entries.map(\.key))
  let getName: (String) -> String = { base in
    var name = base
    var suffix = 1
    while taken.has(name) {
      name = "\(base)\(suffix)"
      suffix += 1
    }
    taken.add(name)
    return name
  }
  let isCutName = OrderedSet(cut.map(\.name))
  var units: [String] = []
  let defined = OrderedSet<String>()
  let recursive = OrderedSet<String>()
  let unfoldings = OrderedMap<String, Unfolding>()
  let variableSet = OrderedSet(variables)
  for component in getComponents(graph, options.roots) {
    let members = component.filter { !isCutName.has($0) }
    guard let head = members.first else { continue }
    let isCyclic = members.count > 1 || (graph.get(head) ?? []).contains(head)
    if isCyclic {
      if let stateful = members.first(where: { isStateful($0, pool, variableSet) }) {
        throw TlaTypeScriptPortError(
          "tla-ts can't prove a spec whose recursive \(stateful) reads its state")
      }
      let shapes = members.map { name -> String in
        let definition = pool.get(name)?.definition
        return getShape(name, definition?.kind == .operatorDef ? definition?.params.count ?? 0 : 0)
      }
      units.append("RECURSIVE \(shapes.joined(separator: ", "))")
      for name in members { recursive.add(name) }
    }
    for name in members {
      guard let pooled = pool.get(name) else { continue }
      defined.add(name)
      units.append(pooled.text)
    }
    if !isCyclic { continue }
    let cycle = OrderedMap<String, CycleMember>()
    for name in members {
      guard let definition = pool.get(name)?.definition, definition.kind == .operatorDef else {
        continue
      }
      let isPlain = isPlainIdentifier(name) && definition.params.allSatisfy { $0.arity == 0 }
      let domain = isPlain ? getName("JsDomain_\(name)") : nil
      cycle.set(name, CycleMember(definition: definition, domain: domain))
    }
    let domains = cycle.entries.compactMap { entry -> String? in
      guard let domain = entry.value.domain else { return nil }
      return getShape(domain, entry.value.definition.params.count)
    }
    if !domains.isEmpty {
      units.append("CONSTANTS \(domains.joined(separator: ", "))")
    }
    for entry in cycle.entries {
      let name = entry.key
      let member = entry.value
      guard let axioms = try getRecursionAxioms(name, cycle, getName),
        let domain = member.domain
      else {
        continue
      }
      units.append(contentsOf: axioms.units)
      unfoldings.set(
        name,
        Unfolding(
          domain: domain,
          body: axioms.body,
          unfold: axioms.unfold,
          premise: axioms.premise,
          enter: axioms.enter,
          condition: axioms.condition))
    }
  }
  let definitions = OrderedMap<String, Definition>()
  for entry in graph.entries {
    if let definition = pool.get(entry.key)?.definition {
      definitions.set(entry.key, definition)
    }
  }
  return Slice(
    constants: constants.entries.map { getShape($0.key, $0.value) },
    variables: variableSet.items,
    cut: cut,
    units: units,
    defined: defined,
    recursive: recursive,
    unfoldings: unfoldings,
    definitions: definitions)
}

func printSliceExpression(_ expression: Expression) throws -> String {
  let definition = Definition(
    kind: .operatorDef,
    name: "Printed",
    body: expression,
    isLocal: false,
    isRecursive: false,
    location: expression.location)
  let printed = try printDefinition(definition)
  let prefix = "Printed =="
  guard printed.hasPrefix(prefix) else { return printed }
  var rest = printed.dropFirst(prefix.count)
  while let first = rest.first,
    first == " " || first == "\t" || first == "\n" || first == "\r" || first == "\u{0c}"
      || first == "\u{0b}"
  {
    rest = rest.dropFirst()
  }
  return String(rest)
}
