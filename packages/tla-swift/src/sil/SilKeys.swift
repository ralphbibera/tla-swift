/// Sets, dictionaries and arrays whose elements have an == of their own. The model keeps an element
/// by all that it holds. So each call first puts the element that a collection has in the place of
/// one that is equal to it, as Swift keeps the first of two equal keys.
let silKeyModule = #"""
  SilKeyIn(set, x, same(_, _), hash(_, _)) ==
    LET found == {silK \in set : same(silK, x)}
    IN IF ~same(x, x) \/ Cardinality(found) > 1 \/ {silK \in set : same(x, silK)} # found
       THEN Assert(FALSE, "tla-swift can't model a collection whose == is not an equivalence")
       ELSE IF found = {} THEN x
       ELSE LET known == CHOOSE silK \in found : TRUE
            IN IF hash(<<>>, known) = hash(<<>>, x) THEN known
               ELSE Assert(FALSE, "tla-swift can't model equal keys that hash different values, which Swift can find or miss")
  SilKeysFrom(set, items, same(_, _), hash(_, _)) ==
    LET made[silI \in 1..Len(items)] ==
          SilKeyIn(set \cup {made[silJ] : silJ \in 1..(silI - 1)}, items[silI], same, hash)
    IN [silI \in 1..Len(items) |-> made[silI]]
  SilItemIn(items, x, same(_, _)) ==
    LET found == {silI \in 1..Len(items) : same(items[silI], x)}
    IN IF ~same(x, x) \/ {silI \in 1..Len(items) : same(x, items[silI])} # found
       THEN Assert(FALSE, "tla-swift can't model a collection whose == is not an equivalence")
       ELSE IF found = {} THEN x
       ELSE items[CHOOSE silI \in found : \A silJ \in found : silI <= silJ]
  """#

/// Where a call of a library function takes what it compares with the elements of a collection.
enum SilKeyUse {
  /// The argument that holds one element, and the one that holds the collection.
  case element(Int, in: Int)
  /// One that replaces the element that it is equal to.
  case replacement(Int, in: Int)
  /// An argument with more elements, which are compared with a set.
  case elements(Int, in: Int)
  /// All elements of a new set, or all pairs of a new dictionary.
  case new(Int)
  case newPairs(Int)
  /// The elements of an array.
  case item(Int, in: Int)
}

/// Calls of a set or dictionary that compare no elements.
let silKeyFreeCalls: Set<String> = [
  "@$sSh5countSivg", "@$sSh7isEmptySbvg", "@$sSD5countSivg", "@$sSD7isEmptySbvg",
  "@$sSD4keysSD4KeysVyxq__Gvg", "@$sSD6valuesSD6ValuesVyxq__Gvg", "@$sSD4KeysV5countSivg",
  "@$sSD4KeysV7isEmptySbvg", "@$sSD6ValuesV5countSivg", "@$sSD6ValuesV7isEmptySbvg",
  "@$sS2hyxGycfC", "@$sS2Dyxq_GycfC", "@$sSh15minimumCapacityShyxGSi_tcfC",
  "@$sSD15minimumCapacitySDyxq_GSi_tcfC", "@$sSh15reserveCapacityyySiF",
  "@$sSD15reserveCapacityyySiF", "@$sSh9removeAll15keepingCapacityySb_tF",
  "@$sSD9removeAll15keepingCapacityySb_tF", "@$sSh9removeAll15keepingCapacityySb_tFfA_",
  "@$sSD9removeAll15keepingCapacityySb_tFfA_",
]

func silKeyUse(_ symbol: String, type: String) -> SilKeyUse? {
  switch symbol {
  case "@$sSh6insertySb8inserted_x17memberAfterInserttxnF", "@$sSDyq_Sgxcis",
    "@$sSD11updateValue_6forKeyq_Sgq_n_xtF":
    return .element(1, in: 2)
  case "@$sSh8containsySbxF", "@$sSh6removeyxSgxF", "@$sSDyq_Sgxcig",
    "@$sSD11removeValue6forKeyq_Sgx_tF":
    return .element(0, in: 1)
  case "@$sSh6update4withxSgxn_tF": return .replacement(0, in: 1)
  case "@$sSh12arrayLiteralShyxGxd_tcfC", "@$sShyShyxGqd__nc7ElementQyd__RszSTRd__lufC":
    return .new(0)
  case "@$sSD17dictionaryLiteralSDyxq_Gx_q_td_tcfC": return .newPairs(0)
  case "@$sSh16formIntersectionyyqd__7ElementQyd__RszSTRd__lF",
    "@$sSh9formUnionyyqd__n7ElementQyd__RszSTRd__lF",
    "@$sSh8subtractyyqd__7ElementQyd__RszSTRd__lF",
    "@$sSh5unionyShyxGqd__n7ElementQyd__RszSTRd__lF",
    "@$sSh12intersectionyShyxGqd__7ElementQyd__RszSTRd__lF",
    "@$sSh11subtractingyShyxGqd__7ElementQyd__RszSTRd__lF",
    "@$sSh12intersectionyShyxGABF", "@$sSh11subtractingyShyxGABF", "@$sSh8subtractyyShyxGF",
    "@$sSh8isSubset2ofSbqd___t7ElementQyd__RszSTRd__lF", "@$sSh8isSubset2ofSbShyxG_tF",
    "@$sSh10isSuperset2ofSbShyxG_tF", "@$sSh10isSuperset2ofSbqd__n_t7ElementQyd__RszSTRd__lF",
    "@$sSh10isDisjoint4withSbqd___t7ElementQyd__RszSTRd__lF", "@$sSh10isDisjoint4withSbShyxG_tF",
    "@$sSh2eeoiySbShyxG_ABtFZ":
    return .elements(0, in: 1)
  case "@$sSTsSQ7ElementRpzrlE8containsySbABF",
    "@$sSlsSQ7ElementRpzrlE10firstIndex2of0C0QzSgAB_tF":
    if type.hasPrefix("Dictionary<"), type.hasSuffix(">.Keys") { return .element(0, in: 1) }
    return isArrayType(type) ? .item(0, in: 1) : nil
  default: return nil
  }
}

/// What a call that feeds a hasher adds to it. Only whether two hashers got the same values counts.
func silHasherEffect(_ symbol: String, type: String) -> SilEffect? {
  func add(_ value: String, to hasher: Int, _ type: String) -> SilEffect {
    SilEffect(writes: [hasher: "Append($\(hasher), [t |-> \"\(type)\", v |-> \(value)])"])
  }
  if symbol == "@$sSOySOyXlcfC" { return SilEffect(result: "$0") }
  if symbol == "@$ss6HasherV7combineyyxSHRzlF" { return add("$0", to: 1, type) }
  if symbol.hasPrefix("@$ss6HasherV8_combineyy"), symbol.hasSuffix("F") {
    return add("$0", to: 1, String(symbol.dropFirst(23).dropLast()))
  }
  let plain = [
    "Si": "Int", "Su": "UInt", "SS": "String", "Sb": "Bool", "Sd": "Double", "Sf": "Float",
    "SJ": "Character", "SO": "ObjectIdentifier",
  ]
  let end = "4hash4into".count + "ys6HasherVz_tF".count
  guard symbol.hasPrefix("@$s"), symbol.hasSuffix("4hash4intoys6HasherVz_tF"),
    let name = plain[String(symbol.dropFirst(3).dropLast(end))]
  else { return nil }
  return add("$1", to: 0, name)
}

extension SilModule {
  /// The functions that a collection calls to compare keys, when one of them can be an object.
  mutating func findObjectKeys() {
    let hasObjectKeys = nominals.declared.contains { name, nominal in
      nominal.kind == .object && dispatch.conformances[name]?.contains("Equatable") == true
    }
    guard hasObjectKeys else { return }
    objectKeys = order.filter { symbol in
      guard let name = functions[symbol]?.name else { return false }
      return [
        "protocol witness for static Equatable.==", "protocol witness for Hashable.hash(into:)",
      ]
      .contains(where: name.hasPrefix)
    }
  }

  func comparesKeys(_ base: String) -> Bool {
    ["@$sSh", "@$sSD", "@$ss6HasherV"].contains(where: base.hasPrefix) || base.contains("SQ")
  }

  /// Why the == or the hash of a key can change while a collection holds the key.
  func keyRefusal(_ functions: [String]) -> String? {
    for instruction in findReachable(functions, in: self).flatMap(\.blocks).flatMap(\.instructions)
    {
      switch instruction.name {
      case "ref_element_addr":
        guard let path = silBetween(instruction.text + " ", "#", " "),
          let dot = path.lastIndex(of: ".")
        else { return "reads an object in a way that is not translated yet" }
        let field = path[path.index(after: dot)...].prefix {
          $0.isLetter || $0.isNumber || $0 == "_"
        }
        let isConstant =
          nominals[String(path[..<dot])]?.constantFields.contains(String(field)) == true
        if !isConstant { return "reads \(path), which can change while a collection holds the key" }
      case "global_addr":
        let symbol = String(instruction.text.prefix { $0 != " " })
        if globals.first(where: { $0.symbol == symbol })?.isConstant != true {
          return "reads a global variable"
        }
      case "load_weak", "ref_tail_addr", "objc_method":
        return "reads an object in a way that is not translated yet"
      default: break
      }
    }
    return nil
  }
}
