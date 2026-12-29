/// tla-ts src/contracts/domains.ts
import Foundation

// Supporting helpers from `typescript/context.ts` and `typescript/proof-domains.ts`.
// Concrete SwiftSyntax/TypeScript adapters conform to `ContractDetailedType` and
// `ContractDetailedTypeChecker` where richer compiler metadata is required.

func isTypeReference(_ type: any ContractType) -> Bool {
  guard type.flags.contains(.object), let detailed = type as? any ContractDetailedType else {
    return false
  }
  return detailed.objectFlags.contains(.reference)
}

func isGlobalType(
  _ checker: any ContractTypeChecker,
  _ type: any ContractType,
  _ names: [String]
) -> Bool {
  guard let detailedChecker = checker as? any ContractDetailedTypeChecker,
    let symbol = type.symbol,
    names.contains(symbol.name),
    let resolved = detailedChecker.resolveName(symbol.name, nil, .type, false)
  else {
    return false
  }
  return ObjectIdentifier(resolved) == ObjectIdentifier(symbol)
}

func formatProofString(_ value: String, _ node: any ContractNode) throws -> String {
  if !isContractTlaString(value) {
    let encoded = try encodeJsonStringLiteral(value)
    throw TlaTypeScriptError(
      "tla-ts can't prove a string with a character TLA+ strings lack: \(encoded)",
      node
    )
  }
  return printerFormatString(value)
}

private func encodeJsonStringLiteral(_ value: String) throws -> String {
  let data = try JSONEncoder().encode(value)
  return String(decoding: data, as: UTF8.self)
}

func isSetType(_ checker: any ContractTypeChecker, _ type: any ContractType) -> Bool {
  isGlobalType(checker, type, ["Set", "ReadonlySet"])
}

private func isMapType(_ checker: any ContractTypeChecker, _ type: any ContractType) -> Bool {
  isGlobalType(checker, type, ["Map", "ReadonlyMap"])
}

private func isEveryMember(_ type: any ContractType, _ flags: ContractTypeFlags) -> Bool {
  if type.isUnionType {
    return type.unionTypes.allSatisfy { isEveryMember($0, flags) }
  }
  return !type.flags.intersection(flags).isEmpty
}

func isBooleanType(_ type: any ContractType) -> Bool {
  isEveryMember(type, .booleanLike)
}

func isNumberType(_ type: any ContractType) -> Bool {
  isEveryMember(type, [.numberLike, .bigIntLike])
}

func isStringType(_ type: any ContractType) -> Bool {
  isEveryMember(type, .stringLike)
}

func isPrimitiveType(_ type: any ContractType) -> Bool {
  if type.isUnionType {
    return type.unionTypes.allSatisfy(isPrimitiveType)
  }
  return isBooleanType(type) || isNumberType(type) || isStringType(type)
}

func getIndexValueType(_ checker: any ContractTypeChecker, _ type: any ContractType)
  -> (any ContractType)?
{
  if let detailedChecker = checker as? any ContractDetailedTypeChecker {
    return detailedChecker.getIndexInfoOfType(type, .string)?.type
  }
  return checker.getIndexTypeOfType(type, .string)
}

private func getUnprovableKind(_ checker: any ContractTypeChecker, _ type: any ContractType)
  -> String?
{
  if type.flags.contains(.any) { return "any" }
  if type.flags.contains(.unknown) { return "unknown" }
  if type.flags.contains(.never) { return "never" }
  if !type.flags.intersection([.undefined, .void]).isEmpty { return "undefined" }
  if type.flags.contains(.null) { return "null" }
  if !type.flags.intersection(.esSymbolLike).isEmpty { return "a symbol" }
  if !type.flags.intersection(.enumLike).isEmpty { return "an enum" }
  if isMapType(checker, type) { return "a Map" }
  if !type.getCallSignatures().isEmpty { return "a function" }
  if let declaration = type.symbol?.valueDeclaration, declaration is any ContractClassLike {
    return "an instance of a class"
  }
  return nil
}

private func getLiteralDomain(
  _ checker: any ContractTypeChecker,
  _ type: any ContractType,
  _ node: any ContractNode
) throws -> String? {
  if type.isStringLiteralType, let value = type.stringLiteralValue {
    return try formatProofString(value, node)
  }
  if let detailed = type as? any ContractDetailedType {
    if type.flags.contains(.numberLiteral), case .number(let value) = detailed.literalValue {
      guard value.isFinite && value.rounded(.towardZero) == value else { return nil }
      if value == 0 { return "0" }
      guard value >= Double(Int64.min) && value < 9_223_372_036_854_775_808.0 else { return nil }
      return String(Int64(value))
    }
    if type.flags.contains(.bigIntLiteral), case .bigInt(let value) = detailed.literalValue {
      return "\(value.negative ? "-" : "")\(value.base10Value)"
    }
  }
  if type.flags.contains(.booleanLiteral),
    let detailedChecker = checker as? any ContractDetailedTypeChecker
  {
    return detailedChecker.typeToString(type) == "true" ? "TRUE" : "FALSE"
  }
  return nil
}

private func describeType(_ checker: any ContractTypeChecker, _ type: any ContractType) -> String {
  if let detailedChecker = checker as? any ContractDetailedTypeChecker {
    return detailedChecker.typeToString(type)
  }
  return type.symbol?.name ?? "unknown"
}

/// The TLA+ set of the values a TypeScript type takes, with number as Int.
/// Renamed from `getDomain` to avoid colliding with `src/ValuesExcept.swift` and `src/sany/Linter.swift`.
func proofGetDomain(
  _ checker: any ContractTypeChecker,
  _ type: any ContractType,
  _ node: any ContractNode
) throws -> String {
  if type.flags.contains(.boolean) { return "BOOLEAN" }
  if let literal = try getLiteralDomain(checker, type, node) { return "{\(literal)}" }
  if type.isUnionType {
    var literals: [String] = []
    var allLiterals = true
    for member in type.unionTypes {
      if let literal = try getLiteralDomain(checker, member, node) {
        literals.append(literal)
      } else {
        allLiterals = false
        break
      }
    }
    if allLiterals { return "{\(literals.joined(separator: ", "))}" }
    let memberDomains = try type.unionTypes.map { try proofGetDomain(checker, $0, node) }
    return memberDomains.joined(separator: " \\cup ")
  }
  if !type.flags.intersection([.number, .bigInt]).isEmpty { return "Int" }
  if type.flags.contains(.string) { return "STRING" }
  let detailedChecker = checker as? any ContractDetailedTypeChecker
  let typeArguments = isTypeReference(type) ? (detailedChecker?.getTypeArguments(type) ?? []) : []
  if detailedChecker?.isTupleType(type) == true {
    if typeArguments.isEmpty { return "{<<>>}" }
    let elementDomains = try typeArguments.map { try proofGetDomain(checker, $0, node) }
    return elementDomains.joined(separator: " \\X ")
  }
  if checker.isArrayType(type) {
    guard let first = typeArguments.first else {
      throw TlaTypeScriptError("tla-ts can't prove an array without an element type", node)
    }
    return "Seq(\(try proofGetDomain(checker, first, node)))"
  }
  if isSetType(checker, type) {
    guard let first = typeArguments.first else {
      throw TlaTypeScriptError("tla-ts can't prove a Set without an element type", node)
    }
    if !isPrimitiveType(first) {
      throw TlaTypeScriptError(
        "tla-ts can't prove a Set of objects, which JavaScript compares by identity: keep numbers, strings or booleans in it",
        node
      )
    }
    return "SUBSET \(try proofGetDomain(checker, first, node))"
  }
  let unprovable = getUnprovableKind(checker, type)
  let kind = unprovable ?? describeType(checker, type)
  if unprovable != nil || !type.flags.contains(.object) {
    throw TlaTypeScriptError("tla-ts can't prove a value of type \(kind)", node)
  }
  if let indexValue = getIndexValueType(checker, type) {
    return "[STRING -> \(try proofGetDomain(checker, indexValue, node))]"
  }
  let properties = type.getProperties()
  if properties.isEmpty {
    throw TlaTypeScriptError(
      "tla-ts can't prove a value of type \(kind), which has no fields",
      node
    )
  }
  let fields = try properties.map { property -> String in
    if property.flags.contains(.optional) {
      throw TlaTypeScriptError(
        "tla-ts can't prove an optional field: give \(property.name) a value in every \(kind)",
        node
      )
    }
    let fieldDomain = try proofGetDomain(checker, checker.getTypeOfSymbol(property), node)
    return "\(property.name): \(fieldDomain)"
  }
  return "[\(fields.joined(separator: ", "))]"
}

// MARK: - contracts/domains.ts

func isObjectType(_ type: any ContractType) -> Bool {
  !isPrimitiveType(type)
    && !type.flags.intersection([.object, .union, .intersection]).isEmpty
}

func isOpaqueType(_ type: any ContractType) -> Bool {
  !type.flags.intersection([.typeParameter, .unknown]).isEmpty
}

private func isVoidType(_ type: any ContractType) -> Bool {
  !type.flags.intersection([.void, .undefined]).isEmpty
}

func getKeySet(
  _ checker: any ContractTypeChecker,
  _ type: any ContractType,
  _ node: any ContractNode
) throws -> String {
  if checker.isArrayLikeType(type)
    || isPrimitiveType(type)
    || !checker.getIndexInfosOfType(type).isEmpty
  {
    throw TlaTypeScriptError(
      "tla-ts needs an array, or a record whose type lists its keys, such as Record<Account, number>: a Record<string, number> has no value for most strings",
      node
    )
  }
  let formatted = try type.getProperties().map { try formatProofString($0.name, node) }
  return "{\(formatted.joined(separator: ", "))}"
}

func getValueDomain(
  _ checker: any ContractTypeChecker,
  _ type: any ContractType,
  _ node: any ContractNode
) throws -> String? {
  if isOpaqueType(type) { return nil }
  if isVoidType(type) { return "{\"undefined\"}" }
  if checker.isArrayType(type) && isTypeReference(type),
    let detailedChecker = checker as? any ContractDetailedTypeChecker
  {
    let typeArguments = detailedChecker.getTypeArguments(type)
    if let first = typeArguments.first,
      let elements = try getValueDomain(checker, first, node)
    {
      return "Seq(\(elements))"
    }
  }
  if isPrimitiveType(type)
    || checker.isArrayLikeType(type)
    || type.isUnionType
    || type.getProperties().isEmpty
  {
    return try proofGetDomain(checker, type, node)
  }
  let keys = try getKeySet(checker, type, node)
  let fields = try type.getProperties().map { property -> (name: String, domain: String?) in
    (
      name: property.name,
      domain: try getValueDomain(checker, checker.getTypeOfSymbol(property), node)
    )
  }
  if let firstField = fields.first,
    fields.allSatisfy({ $0.domain == firstField.domain })
  {
    return "[\(keys) -> \(firstField.domain ?? "undefined")]"
  }
  let rendered = fields.map { field in
    "\(field.name): \(field.domain ?? "undefined")"
  }
  return "[\(rendered.joined(separator: ", "))]"
}
