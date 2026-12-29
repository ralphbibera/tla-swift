/// tla-ts src/prover/smt/table.ts

private let constantAxioms: [String] = [
  "ChooseDef", "ChooseExt", "SetExt", "SubsetEqDef", "SubsetEqIntro", "SubsetEqElim", "UnionDef",
  "UnionIntro", "UnionElim", "SubsetDef", "SubsetDefAlt", "SubsetIntro", "SubsetElim", "CupDef",
  "CapDef", "SetMinusDef", "SetStDef", "NatSetDef", "IntPlusTyping", "IntUminusTyping",
  "IntMinusTyping", "IntTimesTyping", "IntQuotientTyping", "IntRemainderTyping", "IntExpTyping",
  "NatPlusTyping", "NatTimesTyping", "IntRangeDef", "NonNegIsPos", "LteqReflexive",
  "LteqTransitive", "LteqAntisym", "FunExt", "FunConstrIsafcn", "FunSetDef", "FunSetIntro",
  "FunSetElim1", "FunSetElim2", "FunSetImIntro", "FunSetSubs", "FunDomDef", "FunAppDef",
  "FunTyping", "FunExceptIsafcn", "FunExceptDomDef", "FunExceptAppDef1", "FunExceptAppDef2",
  "FunExceptTyping", "FunImDef", "FunImIntro", "FunImElim", "SeqSetIntro", "SeqSetElim1",
  "SeqSetElim2", "SeqLenDef", "SeqCatTyping", "SeqCatLen", "SeqCatApp1", "SeqCatApp2",
  "SeqAppendTyping", "SeqAppendLen", "SeqAppendApp1", "SeqAppendApp2", "SeqHeadDef",
  "SeqTailTyping", "SeqTailLen", "SeqTailApp", "SeqSubseqTyping", "SeqSubseqLen", "SeqSubseqApp",
  "SeqSelectseqTyping", "SeqSelectseqLen", "SeqSelectseqNil", "SeqSelectseqApp",
  "SeqSelectseqAppend", "DisjointTrigger", "EmptyComprehensionTrigger", "CompareSetOfTrigger",
]

private let blockAxioms: [String] = [
  "EnumDef", "EnumDefIntro", "EnumDefElim", "SetOfDef", "SetOfIntro", "SetOfElim", "StrLitIsstr",
  "StrLitDistinct", "IntLitIsint", "IntLitDistinct", "IntLitZeroCmp", "TupIsafcn", "TupDomDef",
  "TupAppDef", "TupExcept", "ProductDef", "ProductIntro", "ProductElim", "RecIsafcn", "RecDomDef",
  "RecAppDef", "RecExcept", "RecSetDef", "RecSetIntro", "RecSetElim", "SeqTupTyping", "SeqTupLen",
  "CastInj", "CastInjAlt", "TypeGuard", "TypeGuardIntro", "TypeGuardElim", "Typing",
  "ExtTrigEqDef", "ExtTrigEqTrigger", "AssertIsSetOf",
]

let typedSymbols: [String] = [
  "TIntPlus", "TIntUminus", "TIntMinus", "TIntTimes", "TIntQuotient", "TIntRemainder", "TIntLteq",
]

private let axiomRanks: [String: Int] = {
  var ranks: [String: Int] = [:]
  for (i, name) in constantAxioms.enumerated() { ranks[name] = i }
  for (i, name) in blockAxioms.enumerated() { ranks[name] = constantAxioms.count + i }
  return ranks
}()

private let missingAxiomRank = constantAxioms.count - 1

indirect enum AxiomArgument: Equatable {
  case number(Int)
  case bigint(SmtBigInteger)
  case string(String)
  case array([AxiomArgument])
}

struct SmtBigInteger: Comparable {
  let magnitude: BigInteger
  let isNegative: Bool
  let text: String

  init(_ decimal: String) {
    let units = Array(decimal.utf8)
    let negative = units.first == 45
    let digits = units.dropFirst(negative || units.first == 43 ? 1 : 0).drop(while: { $0 == 48 })
    var magnitude = BigInteger(0)
    for digit in digits where digit >= 48 && digit <= 57 {
      magnitude = magnitude.multiplied(by: 10).adding(BigInteger(Int(digit - 48)))
    }
    self.magnitude = magnitude
    isNegative = negative && !digits.isEmpty
    text =
      (isNegative ? "-" : "") + (digits.isEmpty ? "0" : String(decoding: digits, as: UTF8.self))
  }

  static func < (left: SmtBigInteger, right: SmtBigInteger) -> Bool {
    if left.isNegative != right.isNegative { return left.isNegative }
    return left.isNegative ? right.magnitude < left.magnitude : left.magnitude < right.magnitude
  }
}

struct Axiom {
  var name: String
  var args: [AxiomArgument]
  var label: String
  var formula: String?
  var resolvedFormula: String?
  var boundNames: [String]?
  var key: String
  var rank: Int
}

private func serializeAxiomString(_ text: String) -> String {
  var result = "\""
  for scalar in text.unicodeScalars {
    switch scalar.value {
    case 8: result += "\\b"
    case 9: result += "\\t"
    case 10: result += "\\n"
    case 12: result += "\\f"
    case 13: result += "\\r"
    case 34: result += "\\\""
    case 92: result += "\\\\"
    case 0..<32:
      let hex = String(scalar.value, radix: 16)
      result += "\\u" + String(repeating: "0", count: 4 - hex.utf16.count) + hex
    default: result.unicodeScalars.append(scalar)
    }
  }
  return result + "\""
}

private func serializeArg(_ arg: AxiomArgument) -> String {
  switch arg {
  case .number(let value): return String(value)
  case .bigint(let value): return "\"\(value.text)n\""
  case .string(let value): return serializeAxiomString(value)
  case .array(let items): return "[" + items.map(serializeArg).joined(separator: ",") + "]"
  }
}

private func serializeArgs(_ args: [AxiomArgument]) -> String {
  if args.count == 1 { return "[\(serializeArg(args[0]))]" }
  if args.count == 2 { return "[\(serializeArg(args[0])),\(serializeArg(args[1]))]" }
  return "[" + args.map(serializeArg).joined(separator: ",") + "]"
}

private func jsText(_ arg: AxiomArgument) -> String {
  switch arg {
  case .number(let value): return String(value)
  case .bigint(let value): return value.text
  case .string(let value): return value
  case .array(let items): return items.map(jsText).joined(separator: ",")
  }
}

private func formatAxiomLabel(_ name: String, _ args: [AxiomArgument]) -> String {
  if args.isEmpty { return formatLabel(name) }
  if args.count == 1 {
    if case .array = args[0] {
    } else {
      return formatLabel("\(name) \(jsText(args[0]))")
    }
  }
  if args.count == 2 {
    if case .array = args[0] {
    } else if case .array = args[1] {
    } else {
      return formatLabel("\(name) \(jsText(args[0])) \(jsText(args[1]))")
    }
  }
  let flat = args.flatMap { arg -> [AxiomArgument] in
    if case .array(let items) = arg { return items }
    return [arg]
  }
  let pieces = [name] + flat.map(jsText)
  return formatLabel(pieces.joined(separator: " "))
}

func axiom(
  _ name: String, _ args: [AxiomArgument], _ formula: String?, _ label: String? = nil,
  _ preResolve: Bool? = nil
) -> Axiom {
  let shouldPreResolve = preResolve ?? args.isEmpty
  var entry = Axiom(
    name: name, args: args,
    label: label.map(formatLabel) ?? formatAxiomLabel(name, args),
    formula: formula, resolvedFormula: nil, boundNames: nil,
    key: args.isEmpty ? "\(name) []" : "\(name) \(serializeArgs(args))",
    rank: axiomRanks[name] ?? missingAxiomRank)
  if shouldPreResolve, let formula, !formula.contains("(let") {
    let pre = preResolveStaticFormula(formula)
    entry.resolvedFormula = pre.resolved
    entry.boundNames = pre.boundNames
  }
  return entry
}

func groundAxiom(
  _ name: String, _ args: [AxiomArgument], _ formula: String, _ label: String? = nil
) -> Axiom {
  return Axiom(
    name: name, args: args,
    label: label.map(formatLabel) ?? formatAxiomLabel(name, args),
    formula: formula, resolvedFormula: formula, boundNames: [],
    key: args.isEmpty ? "\(name) []" : "\(name) \(serializeArgs(args))",
    rank: axiomRanks[name] ?? missingAxiomRank)
}

func getAxiomKey(_ entry: Axiom) -> String { entry.key }

func compareAxioms(_ left: Axiom, _ right: Axiom) -> Int {
  if left.rank != right.rank { return left.rank - right.rank }
  return compareValues(.array(left.args), .array(right.args))
}
