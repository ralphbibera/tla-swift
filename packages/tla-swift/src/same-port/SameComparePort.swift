/// tla-ts src/typescript/same/compare.ts
import Foundation

struct SamePortOutcome {
  let throwsTerm: SamePortTerm
  let thrown: SamePortValue
  let returned: SamePortValue
}

struct SamePortStepClaim {
  let path: String
  let guardTerm: SamePortTerm
  let claim: SamePortTerm
}

struct SamePortComparison {
  let same: SamePortTerm
  let steps: [SamePortStepClaim]
  let gaps: [SamePortGap]
}

private struct SamePortMadePair {
  let left: Int
  let right: Int
  let guardTerm: SamePortTerm
}

func samePortGetOutcome(
  _ machine: SamePortMachine,
  _ returned: SamePortValue,
  _ exits: [SamePortExit]
) -> SamePortOutcome {
  let terms = machine.terms
  var thrown = machine.undefinedValue
  for exit in exits {
    thrown = samePortChooseValue(terms, exit.state.live, exit.value, thrown)
  }
  return SamePortOutcome(
    throwsTerm: terms.or(exits.map(\.state.live)),
    thrown: thrown,
    returned: returned)
}

func samePortCompareOutcomes(
  _ machine: SamePortMachine,
  _ left: SamePortOutcome,
  _ right: SamePortOutcome
) throws -> SamePortComparison {
  let terms = machine.terms
  var steps: [SamePortStepClaim] = []
  let pairs = OrderedMap<String?, [SamePortMadePair]>()
  var gaps: [SamePortGap] = []

  func stop(_ reason: String, _ guardTerm: SamePortTerm, _ path: String?) -> SamePortTerm {
    gaps.append(SamePortGap(guardTerm: guardTerm, reason: reason, node: nil, loopPath: path))
    return terms.trueTerm
  }

  func implies(_ guardTerm: SamePortTerm, _ claim: SamePortTerm) -> SamePortTerm {
    terms.not(terms.and(guardTerm, terms.not(claim)))
  }

  func isSameList<Entry>(
    _ lefts: [(guardTerm: SamePortTerm, value: Entry)],
    _ rights: [(guardTerm: SamePortTerm, value: Entry)],
    _ isSameEntry: (Entry, Entry, SamePortTerm) throws -> SamePortTerm
  ) throws -> SamePortTerm {
    var claims: [SamePortTerm] = []
    let width = rights.count + 1
    var reached = Array(repeating: terms.falseTerm, count: (lefts.count + 1) * width)
    reached[0] = terms.trueTerm
    for leftIndex in 0...lefts.count {
      for rightIndex in 0...rights.count {
        let here = reached[leftIndex * width + rightIndex]
        if here === terms.falseTerm { continue }
        if leftIndex == lefts.count || rightIndex == rights.count {
          if leftIndex < lefts.count {
            for entry in lefts[leftIndex...] {
              claims.append(terms.not(terms.and(here, entry.guardTerm)))
            }
          }
          if rightIndex < rights.count {
            for entry in rights[rightIndex...] {
              claims.append(terms.not(terms.and(here, entry.guardTerm)))
            }
          }
          continue
        }
        let leftEntry = lefts[leftIndex]
        let rightEntry = rights[rightIndex]
        func move(_ leftStep: Int, _ rightStep: Int, _ test: SamePortTerm) {
          let position = (leftIndex + leftStep) * width + rightIndex + rightStep
          reached[position] = terms.or(reached[position], terms.and(here, test))
        }
        let both = terms.and(here, leftEntry.guardTerm, rightEntry.guardTerm)
        if both !== terms.falseTerm {
          claims.append(implies(both, try isSameEntry(leftEntry.value, rightEntry.value, both)))
        }
        move(1, 1, try terms.apply(.equal, leftEntry.guardTerm, rightEntry.guardTerm))
        move(1, 0, terms.and(terms.not(leftEntry.guardTerm), rightEntry.guardTerm))
        move(0, 1, terms.and(leftEntry.guardTerm, terms.not(rightEntry.guardTerm)))
      }
    }
    return terms.and(claims)
  }

  func isSameElements(
    _ lefts: [SamePortGuardedValue],
    _ rights: [SamePortGuardedValue],
    _ guardTerm: SamePortTerm,
    _ path: String?
  ) throws -> SamePortTerm {
    try isSameList(
      lefts.map { ($0.guardTerm, $0.value) },
      rights.map { ($0.guardTerm, $0.value) }
    ) { leftValue, rightValue, both in
      try isSame(leftValue, rightValue, terms.and(guardTerm, both), path)
    }
  }

  func splitParts(_ parts: [SamePortPart]) -> (
    elements: [SamePortGuardedValue],
    part: SamePortPart?,
    rest: [SamePortPart]
  ) {
    let index = parts.firstIndex {
      if case .element = $0 { return false }
      return true
    }
    let before: [SamePortPart]
    if let index {
      before = Array(parts[..<index])
    } else {
      before = parts
    }
    var elements: [SamePortGuardedValue] = []
    for part in before {
      if case .element(let guardTerm, let value) = part {
        elements.append(SamePortGuardedValue(guardTerm: guardTerm, value: value))
      }
    }
    let pivot = before.count < parts.count ? parts[before.count] : nil
    let restStart = before.count + 1
    let rest = restStart < parts.count ? Array(parts[restStart...]) : []
    return (elements, pivot, rest)
  }

  func isSameArray(
    _ lefts: [SamePortPart],
    _ rights: [SamePortPart],
    _ guardTerm: SamePortTerm,
    _ path: String?
  ) throws -> SamePortTerm {
    let leftSplit = splitParts(lefts)
    let rightSplit = splitParts(rights)
    let isSameStart = try isSameElements(leftSplit.elements, rightSplit.elements, guardTerm, path)
    if leftSplit.part == nil && rightSplit.part == nil { return isSameStart }
    guard case .stream(let leftPath, let leftElements)? = leftSplit.part,
      case .stream(let rightPath, let rightElements)? = rightSplit.part,
      leftPath == rightPath
    else {
      return stop(
        "it doesn't compare arrays that come from loops over different arrays",
        guardTerm,
        path)
    }
    steps.append(
      SamePortStepClaim(
        path: leftPath,
        guardTerm: guardTerm,
        claim: try isSameElements(leftElements, rightElements, guardTerm, leftPath)))
    return terms.and(isSameStart, try isSameArray(leftSplit.rest, rightSplit.rest, guardTerm, path))
  }

  func isSameObject(
    _ leftId: Int,
    _ rightId: Int,
    _ guardTerm: SamePortTerm,
    _ path: String?
  ) throws -> SamePortTerm {
    let leftObject = try machine.getObject(leftId)
    let rightObject = try machine.getObject(rightId)
    let leftOrigin = leftObject.origin
    let rightOrigin = rightObject.origin
    if leftOrigin != nil || rightOrigin != nil {
      if leftOrigin?.path != rightOrigin?.path { return terms.falseTerm }
      guard let leftIndex = leftOrigin?.index, let rightIndex = rightOrigin?.index else {
        return terms.trueTerm
      }
      return try terms.apply(.equal, leftIndex, rightIndex)
    }
    let isStandIn =
      path != nil && (leftObject.standsFor != nil || rightObject.standsFor != nil)
    if leftObject.loopPath != path || rightObject.loopPath != path || isStandIn {
      return stop("it doesn't compare arrays that hold one object many times", guardTerm, path)
    }
    var made = pairs.get(path) ?? []
    made.append(SamePortMadePair(left: leftId, right: rightId, guardTerm: guardTerm))
    pairs.set(path, made)
    switch (leftObject.content, rightObject.content) {
    case (.error(let leftName, let leftMessage), .error(let rightName, let rightMessage)):
      return leftName == rightName
        ? try isSame(leftMessage, rightMessage, guardTerm, path) : terms.falseTerm
    case (.array(let leftParts), .array(let rightParts)):
      return try isSameArray(leftParts, rightParts, guardTerm, path)
    case (.record(let leftProperties), .record(let rightProperties)):
      return try isSameList(
        leftProperties.map { ($0.present, $0) },
        rightProperties.map { ($0.present, $0) }
      ) { leftProperty, rightProperty, both in
        leftProperty.key == rightProperty.key
          ? try isSame(leftProperty.value, rightProperty.value, terms.and(guardTerm, both), path)
          : terms.falseTerm
      }
    default:
      return terms.falseTerm
    }
  }

  func isSameItem(
    _ leftItem: SamePortItem,
    _ rightItem: SamePortItem,
    _ guardTerm: SamePortTerm,
    _ path: String?
  ) throws -> SamePortTerm {
    if leftItem.kindName != rightItem.kindName { return terms.falseTerm }
    switch (leftItem, rightItem) {
    case (.primitive(_, let leftTerm), .primitive(_, let rightTerm)):
      return try terms.apply(.equal, leftTerm, rightTerm)
    case (.reference(let leftId), .reference(let rightId)):
      return try isSameObject(leftId, rightId, guardTerm, path)
    case (.undefined, .undefined), (.null, .null):
      return terms.trueTerm
    default:
      return stop("it doesn't compare functions that a function returns", guardTerm, path)
    }
  }

  func isSame(
    _ leftValue: SamePortValue,
    _ rightValue: SamePortValue,
    _ guardTerm: SamePortTerm,
    _ path: String?
  ) throws -> SamePortTerm {
    var claims: [SamePortTerm] = []
    for leftEntry in leftValue {
      for rightEntry in rightValue {
        let both = terms.and(leftEntry.guardTerm, rightEntry.guardTerm)
        let inner = terms.and(guardTerm, both)
        if inner === terms.falseTerm {
          claims.append(terms.trueTerm)
        } else {
          claims.append(
            implies(both, try isSameItem(leftEntry.item, rightEntry.item, inner, path)))
        }
      }
    }
    return terms.and(claims)
  }

  func isSharedAlike(_ made: [SamePortMadePair]) -> SamePortTerm {
    var claims: [SamePortTerm] = []
    for index in 0..<made.count {
      let first = made[index]
      if index + 1 >= made.count { break }
      for second in made[(index + 1)...] {
        if (first.left == second.left) != (first.right == second.right) {
          claims.append(terms.not(terms.and(first.guardTerm, second.guardTerm)))
        }
      }
    }
    return terms.and(claims)
  }

  let throwsBoth = terms.and(left.throwsTerm, right.throwsTerm)
  let returnsBoth = terms.and(terms.not(left.throwsTerm), terms.not(right.throwsTerm))
  let isSameResult = terms.and(
    try terms.apply(.equal, left.throwsTerm, right.throwsTerm),
    implies(throwsBoth, try isSame(left.thrown, right.thrown, throwsBoth, nil)),
    implies(returnsBoth, try isSame(left.returned, right.returned, returnsBoth, nil)))
  for (path, made) in pairs.entries {
    if let path {
      steps.append(
        SamePortStepClaim(path: path, guardTerm: terms.trueTerm, claim: isSharedAlike(made)))
    }
  }
  let found = pairs.get(nil) ?? []
  var all: [SamePortMadePair] = []
  for (_, made) in pairs.entries { all.append(contentsOf: made) }
  for first in found {
    var isUnclear = false
    for second in all {
      if try machine.canBeOne(first.left, second.left)
        || machine.canBeOne(first.right, second.right)
      {
        isUnclear = true
        break
      }
    }
    if isUnclear {
      _ = stop(
        "it doesn't model which of a loop's objects a result holds", first.guardTerm, nil)
    }
  }
  return SamePortComparison(
    same: terms.and(isSameResult, isSharedAlike(found)),
    steps: steps,
    gaps: gaps)
}
