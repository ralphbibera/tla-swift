/// tla-ts src/typescript/names.ts
import Foundation

private let tlaNamesKeywords: Set<String> = [
  "ACTION",
  "ASSUME",
  "ASSUMPTION",
  "AXIOM",
  "BY",
  "CASE",
  "CHOOSE",
  "CONSTANT",
  "CONSTANTS",
  "COROLLARY",
  "DEF",
  "DEFINE",
  "DEFS",
  "DOMAIN",
  "ELSE",
  "ENABLED",
  "EXCEPT",
  "EXTENDS",
  "HAVE",
  "HIDE",
  "IF",
  "IN",
  "INSTANCE",
  "LAMBDA",
  "LEMMA",
  "LET",
  "LOCAL",
  "MODULE",
  "NEW",
  "OBVIOUS",
  "OMITTED",
  "ONLY",
  "OTHER",
  "PICK",
  "PROOF",
  "PROPOSITION",
  "PROVE",
  "QED",
  "RECURSIVE",
  "SF_",
  "STATE",
  "SUBSET",
  "SUFFICES",
  "TAKE",
  "TEMPORAL",
  "THEN",
  "THEOREM",
  "UNCHANGED",
  "UNION",
  "USE",
  "VARIABLE",
  "VARIABLES",
  "WF_",
  "WITH",
  "WITNESS",
]

private let tlaNamesStandardOperators: [String] = [
  "BOOLEAN",
  "FALSE",
  "STRING",
  "TRUE",
  "Nat",
  "Int",
  "Seq",
  "Len",
  "Append",
  "Head",
  "Tail",
  "SubSeq",
  "SelectSeq",
  "Cardinality",
  "IsFiniteSet",
]

private let tlaNamesReserved: Set<String> = {
  var set = tlaNamesKeywords
  for op in tlaNamesStandardOperators { set.insert(op) }
  for extra in [
    "Print",
    "PrintT",
    "Assert",
    "JavaTime",
    "TLCGet",
    "TLCSet",
    "Permutations",
    "SortSeq",
    "RandomElement",
    "Any",
    "ToString",
    "TLCEval",
    "Init",
    "Next",
    "Spec",
    "vars",
    "Ref",
    "Big",
    "Limbs",
    "BuiltIns",
    "UsedBuiltIns",
    "ConstantFunctions",
    "UsedConstantFunctions",
    "SourceTexts",
    "UsedSourceTexts",
    "Null",
    "Undefined",
    "Unresolvable",
    "Perms",
    "Rem",
    "Quot",
  ] {
    set.insert(extra)
  }
  return set
}()

final class Names {
  private let getFreshHandler: (String) -> String
  private let getFreshIndexHandler: (String) -> Int

  init(
    getFresh: @escaping (String) -> String,
    getFreshIndex: @escaping (String) -> Int
  ) {
    self.getFreshHandler = getFresh
    self.getFreshIndexHandler = getFreshIndex
  }

  func getFresh(_ base: String) -> String {
    getFreshHandler(base)
  }

  func getFreshIndex(_ base: String) -> Int {
    getFreshIndexHandler(base)
  }
}

private func isAsciiLetterUnit(_ unit: UInt16) -> Bool {
  (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A)
}

private func isAsciiDigitUnit(_ unit: UInt16) -> Bool {
  unit >= 0x30 && unit <= 0x39
}

private func isAsciiWordUnit(_ unit: UInt16) -> Bool {
  isAsciiLetterUnit(unit) || isAsciiDigitUnit(unit) || unit == 0x5F
}

private func isLineTerminatorUnit(_ unit: UInt16) -> Bool {
  unit == 0x0A || unit == 0x0D || unit == 0x2028 || unit == 0x2029
}

/// Matches `/^(?![SW]F_)\w*[A-Za-z]\w*$/`.
private func matchesFieldNamePattern(_ name: String) -> Bool {
  let units = Array(name.utf16)
  if units.isEmpty { return false }
  if units.count >= 3 && (units[0] == 0x53 || units[0] == 0x57) && units[1] == 0x46
    && units[2] == 0x5F
  {
    return false
  }
  var hasLetter = false
  for unit in units {
    if !isAsciiWordUnit(unit) { return false }
    if isAsciiLetterUnit(unit) { hasLetter = true }
  }
  return hasLetter
}

func isFieldName(_ name: String) throws -> Bool {
  matchesFieldNamePattern(name) && !tlaNamesKeywords.contains(name)
}

func isDefinitionName(_ name: String) throws -> Bool {
  try isFieldName(name) && !tlaNamesStandardOperators.contains(name)
}

/// Matches `/^(.+)_([1-9]\d*)$/`.
private func matchNumberedName(_ name: String) -> (base: String, number: Int)? {
  let units = Array(name.utf16)
  guard units.count >= 3 else { return nil }
  for unit in units where isLineTerminatorUnit(unit) { return nil }
  var suffixStart = units.count
  while suffixStart > 0 && isAsciiDigitUnit(units[suffixStart - 1]) {
    suffixStart -= 1
  }
  guard suffixStart < units.count, suffixStart >= 2 else { return nil }
  guard units[suffixStart - 1] == 0x5F else { return nil }
  guard units[suffixStart] >= 0x31 && units[suffixStart] <= 0x39 else { return nil }
  let base = String(decoding: units[0..<(suffixStart - 1)], as: UTF16.self)
  let digits = String(decoding: units[suffixStart..<units.count], as: UTF16.self)
  guard let number = Int(digits) else { return nil }
  return (base: base, number: number)
}

private func getNameBase(_ base: String) -> String {
  var sanitized = Array(base.utf16)
  for index in 0..<sanitized.count {
    if !isAsciiWordUnit(sanitized[index]) {
      sanitized[index] = 0x5F
    }
  }
  let text = String(decoding: sanitized, as: UTF16.self)
  guard let first = sanitized.first else { return "v\(text)" }
  let startsValid = isAsciiLetterUnit(first) || first == 0x5F
  let hasLetter = sanitized.contains(where: isAsciiLetterUnit)
  return startsValid && hasLetter ? text : "v\(text)"
}

private func getNumberedName(_ name: String, _ index: Int) -> String {
  index == 0 ? name : "\(name)_\(index)"
}

func getFreshName(_ base: String, _ index: Int) throws -> String {
  getNumberedName(getNameBase(base), index)
}

func createNames(_ reserved: OrderedSet<String>) throws -> Names {
  let nextIndices = OrderedMap<String, Int>()
  let numberedBases = OrderedSet<String>()
  func addNumberedBase(_ name: String) {
    if let numbered = matchNumberedName(name) {
      numberedBases.add(numbered.base)
    }
  }
  for name in tlaNamesReserved { addNumberedBase(name) }
  for name in reserved { addNumberedBase(name) }
  func isUsed(_ candidate: String, _ index: Int) -> Bool {
    let numbered = index == 0 ? matchNumberedName(candidate) : nil
    if nextIndices.has(candidate) { return true }
    if let numbered {
      return (nextIndices.get(numbered.base) ?? 0) > numbered.number
    }
    return false
  }
  func getIndex(_ name: String, _ startIndex: Int) -> Int {
    var index = startIndex
    while true {
      if index > 0 && !numberedBases.has(name) { return index }
      let candidate = getNumberedName(name, index)
      if isUsed(candidate, index) || tlaNamesReserved.contains(candidate) || reserved.has(candidate)
      {
        index += 1
        continue
      }
      return index
    }
  }
  func takeIndex(_ name: String) -> Int {
    let nextIndex = nextIndices.get(name)
    if nextIndex == nil { addNumberedBase(name) }
    let index = getIndex(name, nextIndex ?? 0)
    nextIndices.set(name, index + 1)
    return index
  }
  return Names(
    getFresh: { base in
      let name = getNameBase(base)
      return getNumberedName(name, takeIndex(name))
    },
    getFreshIndex: { base in
      takeIndex(getNameBase(base))
    }
  )
}
