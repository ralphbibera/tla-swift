/// tla-ts src/contracts/language.ts
import Foundation

// SwiftSyntax hook: the core AST, symbol, and type-checker protocols (`ContractNode`,
// `ContractSourceFile`, `ContractSymbol`, `ContractSignature`, `ContractIndexInfo`,
// `ContractType`, `ContractTypeChecker`, `ContractSyntaxKind`, `ContractSymbolFlags`,
// `ContractTypeFlags`, `ContractIndexKind`, `TlaTypeScriptError`) live in `ContractProgram.swift`.
// This file extends those flags and defines companion protocols for richer compiler metadata
// used by `ContractDomains.swift`, `ContractModuleWriter.swift`, `ContractReplay.swift`,
// and `ContractVerify.swift`.

extension ContractTypeFlags {
  // Bits 0..2 (`object`, `union`, `intersection`) are declared in `ContractProgram.swift`.
  static let any = ContractTypeFlags(rawValue: 1 << 3)
  static let unknown = ContractTypeFlags(rawValue: 1 << 4)
  static let string = ContractTypeFlags(rawValue: 1 << 5)
  static let number = ContractTypeFlags(rawValue: 1 << 6)
  static let boolean = ContractTypeFlags(rawValue: 1 << 7)
  static let enumFlag = ContractTypeFlags(rawValue: 1 << 8)
  static let bigInt = ContractTypeFlags(rawValue: 1 << 9)
  static let stringLiteral = ContractTypeFlags(rawValue: 1 << 10)
  static let numberLiteral = ContractTypeFlags(rawValue: 1 << 11)
  static let booleanLiteral = ContractTypeFlags(rawValue: 1 << 12)
  static let enumLiteral = ContractTypeFlags(rawValue: 1 << 13)
  static let bigIntLiteral = ContractTypeFlags(rawValue: 1 << 14)
  static let esSymbol = ContractTypeFlags(rawValue: 1 << 15)
  static let uniqueEsSymbol = ContractTypeFlags(rawValue: 1 << 16)
  static let void = ContractTypeFlags(rawValue: 1 << 17)
  static let undefined = ContractTypeFlags(rawValue: 1 << 18)
  static let null = ContractTypeFlags(rawValue: 1 << 19)
  static let never = ContractTypeFlags(rawValue: 1 << 20)
  static let typeParameter = ContractTypeFlags(rawValue: 1 << 21)

  static let stringLike: ContractTypeFlags = [.string, .stringLiteral]
  static let numberLike: ContractTypeFlags = [.number, .numberLiteral]
  static let bigIntLike: ContractTypeFlags = [.bigInt, .bigIntLiteral]
  static let booleanLike: ContractTypeFlags = [.boolean, .booleanLiteral]
  static let esSymbolLike: ContractTypeFlags = [.esSymbol, .uniqueEsSymbol]
  static let enumLike: ContractTypeFlags = [.enumFlag, .enumLiteral]
}

extension ContractSymbolFlags {
  // Bits 0..1 (`alias`, `valueModule`) are declared in `ContractProgram.swift`.
  static let optional = ContractSymbolFlags(rawValue: 1 << 2)
  static let type = ContractSymbolFlags(rawValue: 1 << 3)
}

struct ContractObjectFlags: OptionSet, Sendable, Hashable {
  let rawValue: UInt64

  static let reference = ContractObjectFlags(rawValue: 1 << 0)
}

struct ContractLineAndCharacter: Equatable, Sendable {
  let line: Int
  let character: Int
}

struct ContractBigIntLiteralValue: Equatable, Sendable {
  let negative: Bool
  let base10Value: String
}

enum ContractLiteralValue: Equatable, Sendable {
  case string(String)
  case number(Double)
  case bigInt(ContractBigIntLiteralValue)
}

/// Companion protocol for nodes carrying source byte/UTF-16 offsets (for diagnostics).
protocol ContractLocationNode: ContractNode {
  var start: Int { get }
}

/// Companion protocol for source files exposing text and line/character lookup.
protocol ContractTextSourceFile: ContractSourceFile {
  var fileText: String { get }
  func lineAndCharacter(of position: Int) -> ContractLineAndCharacter
}

/// Companion protocol for import declarations exposing imported binding names.
protocol ContractImportNamesDeclaration: ContractImportDeclaration {
  var importedNames: [String] { get }
}

/// Companion protocol for types exposing object reference flags and literal values.
protocol ContractDetailedType: ContractType {
  var objectFlags: ContractObjectFlags { get }
  var literalValue: ContractLiteralValue? { get }
}

/// Companion protocol for signatures exposing their return type.
protocol ContractDetailedSignature: ContractSignature {
  var returnType: any ContractType { get }
}

/// Companion protocol for type checkers exposing tuple, generic argument, signature, and name resolution APIs.
protocol ContractDetailedTypeChecker: ContractTypeChecker {
  func isTupleType(_ type: any ContractType) -> Bool
  func getIndexInfoOfType(_ type: any ContractType, _ kind: ContractIndexKind)
    -> (any ContractIndexInfo)?
  func getTypeArguments(_ type: any ContractType) -> [any ContractType]
  func getSignatureFromDeclaration(_ node: any ContractNode) -> (any ContractSignature)?
  func typeToString(_ type: any ContractType) -> String
  func resolveName(
    _ name: String,
    _ location: (any ContractNode)?,
    _ meaning: ContractSymbolFlags,
    _ excludeGlobals: Bool
  ) -> (any ContractSymbol)?
}

/// Mirrors `skipCasts` from `tla-ts/src/typescript/context.ts`.
func skipCasts(_ node: any ContractSyntaxExpression) -> any ContractSyntaxExpression {
  var current = node
  while true {
    if let paren = current as? any ContractParenthesizedExpression {
      current = paren.expression
    } else if let nonNull = current as? any ContractNonNullExpression {
      current = nonNull.expression
    } else if let asExpr = current as? any ContractAsExpression {
      current = asExpr.expression
    } else if let satisfies = current as? any ContractSatisfiesExpression {
      current = satisfies.expression
    } else if let assertion = current as? any ContractTypeAssertionExpression {
      current = assertion.expression
    } else {
      return current
    }
  }
}

/// Extracts the identifier text from a `ContractPropertyName`, if it is an identifier.
func contractPropertyNameText(_ name: any ContractPropertyName) -> String? {
  (name as? any ContractIdentifier)?.text
}

/// Extracts the identifier text from an object literal element's property name, if present.
func contractObjectElementName(_ element: any ContractObjectLiteralElement) -> String? {
  if let assignment = element as? any ContractPropertyAssignment {
    return contractPropertyNameText(assignment.name)
  }
  if let shorthand = element as? any ContractShorthandPropertyAssignment {
    return shorthand.name.text
  }
  return nil
}

/// Extracts the text of a `ContractBindingName`, or `defaultName` if it is a destructuring pattern.
func contractBindingNameText(_ name: any ContractBindingName, default defaultName: String = "value")
  -> String
{
  (name as? any ContractIdentifier)?.text ?? defaultName
}

/// Mirrors `TLA.Exit<Result>` from `contracts/language.ts`.
enum TlaContractExit<Result> {
  case ok(value: Result)
  case error(error: any Error)
}

/// Mirrors `TLA.Call<Parameters, Result>` from `contracts/language.ts`.
struct TlaContractCall<Parameters, Result> {
  let args: Parameters
  let exit: TlaContractExit<Result>
}

/// All operator names exposed on the `TLA` language interface.
let contractLanguageOperators: Set<String> = [
  "contract",
  "loopInvariant",
  "forall",
  "exists",
  "choose",
  "eq",
  "Nat",
  "Int",
  "Real",
  "BOOLEAN",
  "STRING",
  "div",
  "mod",
  "divide",
  "range",
  "Set",
  "Record",
  "Tuple",
  "Seq",
  "Fn",
  "SUBSET",
  "UNION",
  "isIn",
  "isSubset",
  "union",
  "intersection",
  "difference",
  "filter",
  "map",
  "Cardinality",
  "IsFiniteSet",
  "mapsTo",
  "apply",
  "except",
  "SubSeq",
  "domain",
  "enabled",
  "always",
  "eventually",
  "leadsTo",
  "WF",
  "SF",
  "whilePlus",
  "cdot",
  "EE",
  "AA",
  "INSTANCE",
  "assume",
  "theorem",
  "label",
]

func isContractTlaString(_ text: String) -> Bool {
  for code in text.utf16 {
    if code < 0x20 {
      if code != 9 && code != 10 && code != 12 && code != 13 { return false }
    } else if code > 0x7E {
      return false
    }
  }
  return true
}

func contractCollapseWhitespace(_ text: String) -> String {
  var result = ""
  result.reserveCapacity(text.count)
  var isInSpace = false
  for scalar in text.unicodeScalars {
    if CharacterSet.whitespacesAndNewlines.contains(scalar) {
      if !isInSpace {
        result.append(" ")
        isInSpace = true
      }
    } else {
      isInSpace = false
      result.unicodeScalars.append(scalar)
    }
  }
  return result
}

func contractSplitNonWord(_ text: String) -> [String] {
  var parts: [String] = []
  var current: [UInt16] = []
  for unit in text.utf16 {
    let isWord =
      (unit >= 0x41 && unit <= 0x5A)
      || (unit >= 0x61 && unit <= 0x7A)
      || (unit >= 0x30 && unit <= 0x39)
      || unit == 0x5F
    if isWord {
      current.append(unit)
    } else {
      parts.append(String(decoding: current, as: UTF16.self))
      current.removeAll(keepingCapacity: true)
    }
  }
  parts.append(String(decoding: current, as: UTF16.self))
  return parts
}
