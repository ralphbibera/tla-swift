import Foundation

private let CONSTANT_AXIOMS: [String] = [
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

private let BLOCK_AXIOMS: [String] = [
  "EnumDef", "EnumDefIntro", "EnumDefElim", "SetOfDef", "SetOfIntro", "SetOfElim", "StrLitIsstr",
  "StrLitDistinct", "IntLitIsint", "IntLitDistinct", "IntLitZeroCmp", "TupIsafcn", "TupDomDef",
  "TupAppDef", "TupExcept", "ProductDef", "ProductIntro", "ProductElim", "RecIsafcn", "RecDomDef",
  "RecAppDef", "RecExcept", "RecSetDef", "RecSetIntro", "RecSetElim", "SeqTupTyping", "SeqTupLen",
  "CastInj", "CastInjAlt", "TypeGuard", "TypeGuardIntro", "TypeGuardElim", "Typing",
  "ExtTrigEqDef", "ExtTrigEqTrigger", "AssertIsSetOf",
]

let TYPED_SYMBOLS: [String] = [
  "TIntPlus", "TIntUminus", "TIntMinus", "TIntTimes", "TIntQuotient", "TIntRemainder", "TIntLteq",
]

private let AXIOM_RANKS: [String: Int] = {
  var ranks: [String: Int] = [:]
  for (i, name) in CONSTANT_AXIOMS.enumerated() { ranks[name] = i }
  for (i, name) in BLOCK_AXIOMS.enumerated() { ranks[name] = CONSTANT_AXIOMS.count + i }
  return ranks
}()

private let MISSING_AXIOM_RANK = CONSTANT_AXIOMS.count - 1

indirect enum SmtAxiomArgument: Equatable {
  case number(Int)
  case bigint(Int64)
  case string(String)
  case array([SmtAxiomArgument])
}

struct SmtAxiom {
  var name: String
  var args: [SmtAxiomArgument]
  var label: String
  var formula: String?
  var resolvedFormula: String?
  var boundNames: [String]?
  var key: String
  var rank: Int
}

private func serializeArg(_ arg: SmtAxiomArgument) -> String {
  switch arg {
  case .number(let value): return String(value)
  case .bigint(let value): return "\"\(value)n\""
  case .string(let value): return jsonString(value)
  case .array(let items): return "[" + items.map(serializeArg).joined(separator: ",") + "]"
  }
}

private func serializeArgs(_ args: [SmtAxiomArgument]) -> String {
  "[" + args.map(serializeArg).joined(separator: ",") + "]"
}

private func jsText(_ arg: SmtAxiomArgument) -> String {
  switch arg {
  case .number(let value): return String(value)
  case .bigint(let value): return String(value)
  case .string(let value): return value
  case .array(let items): return items.map(jsText).joined(separator: ",")
  }
}

private func formatAxiomLabel(_ name: String, _ args: [SmtAxiomArgument]) -> String {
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
  let flat = args.flatMap { arg -> [SmtAxiomArgument] in
    if case .array(let items) = arg { return items }
    return [arg]
  }
  let pieces = [name] + flat.map(jsText)
  return formatLabel(pieces.joined(separator: " "))
}

func axiom(
  _ name: String, _ args: [SmtAxiomArgument], _ formula: String?, _ label: String? = nil,
  _ preResolve: Bool? = nil
) -> SmtAxiom {
  let shouldPreResolve = preResolve ?? args.isEmpty
  let key = args.isEmpty ? "\(name) []" : "\(name) \(serializeArgs(args))"
  var entry = SmtAxiom(
    name: name, args: args,
    label: label != nil ? formatLabel(label!) : formatAxiomLabel(name, args),
    formula: formula, resolvedFormula: nil, boundNames: nil, key: key,
    rank: AXIOM_RANKS[name] ?? MISSING_AXIOM_RANK)
  if shouldPreResolve, let formula, !formula.contains("(let") {
    let pre = preResolveStaticFormula(formula)
    entry.resolvedFormula = pre.resolved
    entry.boundNames = pre.boundNames
  }
  return entry
}

func groundAxiom(
  _ name: String, _ args: [SmtAxiomArgument], _ formula: String, _ label: String? = nil
) -> SmtAxiom {
  let key = args.isEmpty ? "\(name) []" : "\(name) \(serializeArgs(args))"
  return SmtAxiom(
    name: name, args: args,
    label: label != nil ? formatLabel(label!) : formatAxiomLabel(name, args),
    formula: formula, resolvedFormula: formula, boundNames: [], key: key,
    rank: AXIOM_RANKS[name] ?? MISSING_AXIOM_RANK)
}

func getAxiomKey(_ entry: SmtAxiom) -> String { entry.key }

private func compareNames(_ left: String, _ right: String) -> Int {
  let leftUnits = Array(left.utf16)
  let rightUnits = Array(right.utf16)
  for (first, second) in zip(leftUnits, rightUnits) where first != second {
    return first < second ? -1 : 1
  }
  return leftUnits.count - rightUnits.count
}

private func compareAxiomArguments(_ left: SmtAxiomArgument, _ right: SmtAxiomArgument) -> Int {
  switch (left, right) {
  case (.number(let leftNumber), .number(let rightNumber)):
    return leftNumber - rightNumber
  case (.bigint(let leftNumber), .bigint(let rightNumber)):
    return leftNumber < rightNumber ? -1 : leftNumber > rightNumber ? 1 : 0
  case (.string(let leftName), .string(let rightName)):
    return compareNames(leftName, rightName)
  case (.array(let leftItems), .array(let rightItems)):
    let shared = min(leftItems.count, rightItems.count)
    for index in 0..<shared {
      let comparison = compareAxiomArguments(leftItems[index], rightItems[index])
      if comparison != 0 { return comparison }
    }
    return leftItems.count - rightItems.count
  default:
    return 0
  }
}

func compareAxioms(_ left: SmtAxiom, _ right: SmtAxiom) -> Int {
  if left.rank != right.rank { return left.rank - right.rank }
  let shared = min(left.args.count, right.args.count)
  for index in 0..<shared {
    let comparison = compareAxiomArguments(left.args[index], right.args[index])
    if comparison != 0 { return comparison }
  }
  return left.args.count - right.args.count
}
