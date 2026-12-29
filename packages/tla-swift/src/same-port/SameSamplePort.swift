/// tla-ts src/typescript/same/sample.ts
import Foundation

// Minimal placeholders for typescript/same/inputs.ts and typescript/same/loops.ts
struct SamePortElementSymbols {
  let position: SamePortTerm
  let symbols: [SamePortTerm]
}

struct SamePortInput {
  let given: [SamePortValue]
  let conditions: [SamePortTerm]
  let symbols: OrderedMap<SamePortTerm, [SamePortConstant]?>
  let elements: OrderedMap<String, SamePortElementSymbols>
}

struct SamePortLoopVariable {
  let current: SamePortTerm
  let next: SamePortTerm
  let initial: SamePortTerm
  let final: SamePortTerm
}

struct SamePortLoopRecord {
  let path: String
  let variables: [SamePortLoopVariable]
}

struct SamePortLoopSample {
  let steps: OrderedMap<String, [SamePortAssignment]>
}

private let sampleNumbers: [Double] = [
  0,
  -0.0,
  1,
  -1,
  2,
  0.1,
  0.5,
  10,
  .nan,
  .infinity,
  -.infinity,
  2_147_483_648.0,
  9_007_199_254_740_992.0,
  1e21,
  5e-324,
  Double.greatestFiniteMagnitude,
]

private let sampleTexts: [[UInt16]] = [
  [],
  Array("a".utf16),
  Array("b".utf16),
  Array("ab".utf16),
  Array("A".utf16),
  Array(" ".utf16),
  Array(" a ".utf16),
  Array("0".utf16),
  [0xD800],
]

private let loopSampleCount = 60
private let longestSampleCount = 4

private final class SamplePicker {
  private var seed: Int32 = 1

  func pick<Entry>(_ entries: [Entry]) -> Entry {
    seed = (seed &* 1_103_515_245 &+ 12_345) & 0x7fff_ffff
    let index = Int((UInt32(bitPattern: seed) >> 8) % UInt32(entries.count))
    return entries[index]
  }
}

private func getSimplicity(_ constant: SamePortConstant) -> Double {
  guard case .number(let number) = constant,
    number.isFinite && number == number.rounded(.towardZero) && abs(number) <= 1000
  else { return .infinity }
  let isNonNegative = (number == 0 && number.sign == .plus) || number > 0
  return abs(number) + (isNonNegative ? 0 : 0.5)
}

private func addSameValueZeroNumber(_ set: OrderedSet<SamePortConstant>, _ number: Double) {
  set.add(.number(number == 0 ? 0.0 : number))
}

private func getConstants(
  _ terms: [SamePortTerm]
) throws -> [SamePortSort: [SamePortConstant]] {
  let numbers = OrderedSet<SamePortConstant>()
  for value in sampleNumbers { addSameValueZeroNumber(numbers, value) }
  let texts = OrderedSet<SamePortConstant>(sampleTexts.map { .string($0) })
  for term in terms {
    guard case .literal(let value) = term.kind else { continue }
    switch value {
    case .string(let units):
      texts.add(.string(units))
      texts.add(.string(units + Array("a".utf16)))
      texts.add(.string(samePortUpperCase(units)))
    case .number(let number):
      addSameValueZeroNumber(numbers, number)
      addSameValueZeroNumber(numbers, number + 1)
      addSameValueZeroNumber(numbers, number - 1)
    case .bool:
      break
    }
  }
  var numberList = numbers.items
  numberList.append(.number(-0.0))
  let ordered = try ArraySort.sort(numberList) { left, right in
    let difference = getSimplicity(left) - getSimplicity(right)
    if difference.isNaN { return 0 }
    return difference < 0 ? -1 : difference > 0 ? 1 : 0
  }
  return [
    .bool: [.bool(false), .bool(true)],
    .int: [.number(0)],
    .num: ordered,
    .string: texts.items,
  ]
}

private func pickAssignment(
  _ symbols: [SamePortTerm],
  _ input: SamePortInput,
  _ constants: [SamePortSort: [SamePortConstant]],
  _ picker: SamplePicker
) -> SamePortAssignment {
  let assignment = SamePortAssignment()
  for symbol in symbols {
    let listed = input.symbols.get(symbol) ?? nil
    let pool = listed ?? constants[symbol.sort] ?? []
    assignment.set(symbol, picker.pick(pool))
  }
  return assignment
}

func samePortFindCounterexample(
  _ claim: SamePortTerm,
  _ input: SamePortInput,
  _ attempts: Int
) throws -> SamePortAssignment? {
  let terms = samePortGetSubterms([claim])
  let constants = try getConstants(terms)
  let picker = SamplePicker()
  func isFalse(_ assignment: SamePortAssignment) throws -> Bool {
    try samePortEvaluateTerms(terms, assignment).get(claim) == .bool(false)
  }
  let symbolKeys = input.symbols.entries.map(\.key)
  for _ in 0..<attempts {
    var assignment = pickAssignment(symbolKeys, input, constants, picker)
    if !(try isFalse(assignment)) { continue }
    var hasChanged = true
    while hasChanged {
      hasChanged = false
      for (symbol, listed) in input.symbols.entries {
        let candidates = listed ?? constants[symbol.sort] ?? []
        for constant in candidates {
          if let current = assignment.get(symbol), samePortIsObjectSame(current, constant) {
            break
          }
          let smaller = assignment.copy()
          smaller.set(symbol, constant)
          if !(try isFalse(smaller)) { continue }
          assignment = smaller
          hasChanged = true
          break
        }
      }
    }
    return assignment
  }
  return nil
}

func samePortFindBroken(
  _ assumed: [SamePortTerm],
  _ claims: [SamePortTerm],
  _ assignment: SamePortAssignment
) throws -> OrderedSet<SamePortTerm> {
  let terms = samePortGetSubterms(assumed + claims)
  let constants = try getConstants(terms)
  let broken = OrderedSet<SamePortTerm>()
  func addBroken(_ tried: SamePortAssignment) throws {
    let values = try samePortEvaluateTerms(terms, tried)
    guard assumed.allSatisfy({ values.get($0)?.isTrue == true }) else { return }
    for claim in claims where values.get(claim)?.isTrue != true {
      broken.add(claim)
    }
  }
  try addBroken(assignment)
  for (symbol, _) in assignment.entries {
    for constant in constants[symbol.sort] ?? [] {
      let next = assignment.copy()
      next.set(symbol, constant)
      try addBroken(next)
    }
  }
  return broken
}

func samePortSampleLoops(
  _ loops: [SamePortLoopRecord],
  _ input: SamePortInput,
  _ roots: [SamePortTerm]
) throws -> [SamePortLoopSample] {
  let constants = try getConstants(samePortGetSubterms(roots))
  let picker = SamplePicker()
  let elementSymbols = OrderedSet<SamePortTerm>()
  for (_, element) in input.elements.entries {
    for symbol in element.symbols { elementSymbols.add(symbol) }
  }
  let evaluators = loops.map { loop in
    (
      initials: samePortGetSubterms(loop.variables.map(\.initial)),
      nexts: samePortGetSubterms(loop.variables.map(\.next))
    )
  }
  func createSteps(
    _ element: SamePortElementSymbols, _ outer: SamePortAssignment
  ) -> [SamePortAssignment] {
    let length = picker.pick([0, 1, 2, longestSampleCount]) + 1
    var list: [SamePortAssignment] = []
    list.reserveCapacity(length)
    for index in 0..<length {
      let step = outer.copy()
      let picked = pickAssignment(element.symbols, input, constants, picker)
      for (symbol, value) in picked.entries { step.set(symbol, value) }
      step.set(element.position, .number(Double(index)))
      list.append(step)
    }
    return list
  }
  let outerSymbols = input.symbols.entries.map(\.key).filter { !elementSymbols.has($0) }
  var samples: [SamePortLoopSample] = []
  samples.reserveCapacity(loopSampleCount)
  for _ in 0..<loopSampleCount {
    let outer = pickAssignment(outerSymbols, input, constants, picker)
    let steps = OrderedMap<String, [SamePortAssignment]>()
    for (path, element) in input.elements.entries {
      steps.set(path, createSteps(element, outer))
    }
    for (index, loop) in loops.enumerated() {
      guard let own = steps.get(loop.path), !own.isEmpty else {
        throw TlaInvariantError("Missing loop steps for \(loop.path)")
      }
      let starts = try samePortEvaluateTerms(evaluators[index].initials, own[0])
      for variable in loop.variables {
        guard let value = starts.get(variable.initial) else {
          throw TlaInvariantError("Missing initial value for \(samePortGetName(variable.initial))")
        }
        own[0].set(variable.current, value)
      }
      if own.count > 1 {
        for position in 0..<(own.count - 1) {
          let values = try samePortEvaluateTerms(evaluators[index].nexts, own[position])
          for variable in loop.variables {
            guard let value = values.get(variable.next) else {
              throw TlaInvariantError("Missing next value for \(samePortGetName(variable.next))")
            }
            own[position + 1].set(variable.current, value)
          }
        }
      }
      let last = own[own.count - 1]
      var finals: [(final: SamePortTerm, value: SamePortConstant)] = []
      for variable in loop.variables {
        guard let value = last.get(variable.current) else {
          throw TlaInvariantError("Missing final value for \(samePortGetName(variable.current))")
        }
        finals.append((variable.final, value))
      }
      for (_, list) in steps.entries {
        for step in list {
          for found in finals { step.set(found.final, found.value) }
        }
      }
    }
    samples.append(SamePortLoopSample(steps: steps))
  }
  return samples
}
