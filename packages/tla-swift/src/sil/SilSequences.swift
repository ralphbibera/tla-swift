/// Library functions that take every element of a sequence before they do anything else. The value is
/// the place of the sequence among the arguments and among the type arguments.
let silDrains: [String: (argument: Int, type: Int)] = [
  "@$sSaySayxGqd__c7ElementQyd__RszSTRd__lufC": (0, 1),
  "@$sSa6append10contentsOfyqd__n_t7ElementQyd__RszSTRd__lF": (0, 1),
  "@$sShyShyxGqd__nc7ElementQyd__RszSTRd__lufC": (0, 1),
  "@$sSh9formUnionyyqd__n7ElementQyd__RszSTRd__lF": (0, 1),
  "@$sSh5unionyShyxGqd__n7ElementQyd__RszSTRd__lF": (0, 1),
  "@$sSTsSL7ElementRpzrlE6sortedSayABGyF": (0, 0),
]

let silSequenceModule = #"""
  SilIndexed(start, end, after(_), item(_)) ==
    IF end < start \/ \E silI \in start..(end - 1) : after(silI) # silI + 1
    THEN Assert(FALSE, "tla-swift can't model a Collection whose index(after:) doesn't count up to endIndex")
    ELSE [silI \in 1..(end - start) |-> item(start + silI - 1)]
  """#

extension SilModule {
  /// The functions with which the sequences of the program give their elements.
  mutating func findSequenceFunctions() {
    let names = nominals.declared.filter { !$0.value.isForeign }.flatMap { name, _ in
      ["makeIterator()", "next()", "startIndex.getter", "endIndex.getter", "index(after:)"]
        .map { "\(name).\($0)" } + ["\(name).subscript.getter"]
    }
    let known = Set(names)
    sequenceFunctions = order.filter { symbol in
      functions[symbol].map { known.contains(silWithoutArguments($0.name)) } == true
    }
  }

  /// The function of the program that a type declares itself, such as `next()`.
  func declared(_ member: String, of type: String) -> SilFunction? {
    let name = "\(silWithoutArguments(type)).\(member)"
    return order.lazy.compactMap { self.functions[$0] }.first {
      silWithoutArguments($0.name) == name && !isSilCopy($0.symbol)
    }
  }
}
