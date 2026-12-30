let silSorted = "@$sSTsSL7ElementRpzrlE6sortedSayABGyF"
let silArrayOfSequence = "@$sSaySayxGqd__c7ElementQyd__RszSTRd__lufC"

let silSortingModule = #"""
  RECURSIVE SilAnyOrder(_)
  SilAnyOrder(set) ==
    IF set = {} THEN <<>>
    ELSE LET one == CHOOSE silItem \in set : TRUE IN <<one>> \o SilAnyOrder(set \ {one})
  SilSort(s, less(_, _), isStrict) ==
    LET places == 1..Len(s)
        before == [silI \in places |-> {silJ \in places : less(s[silJ], s[silI])}]
        rank == [silI \in places |->
          Cardinality(before[silI] \cup {silJ \in places : silJ <= silI /\ silI \notin before[silJ]})]
    IN IF \/ \E silI, silJ \in places : silI \in before[silJ] /\ silJ \in before[silI]
          \/ \E silI, silJ, silK \in places : silI \in before[silJ] /\ silI \notin before[silK] /\ silK \notin before[silJ]
       THEN Assert(FALSE, "tla-swift can't model sorting with a < that is not an order")
       ELSE IF isStrict /\ \E silI, silJ \in places : silI # silJ /\ silI \notin before[silJ] /\ silJ \notin before[silI]
       THEN Assert(FALSE, "tla-swift can't model the order of equal elements of a set")
       ELSE [silN \in places |-> s[CHOOSE silI \in places : rank[silI] = silN]]
  """#

extension SilModule {
  /// Whether calls to a function never use its body.
  func isDescribed(_ symbol: String) -> Bool {
    guard let copy = copies[symbol] else { return isSilDescribed(symbol) }
    return isSilDescribed(copy.base)
      || canonicalSymbol(copy.base) == silArrayOfSequence
        && copy.types.count > 1 && silUnordered(copy.types[1]) != nil
  }
}

func silSortedElement(_ type: String) -> String? {
  if type.hasPrefix("Dictionary<"), type.hasSuffix(">.Keys") {
    return silSplit(String(type.dropFirst("Dictionary<".count).dropLast(">.Keys".count))).first
  }
  let kinds = ["Array<", "ContiguousArray<", "ArraySlice<", "Set<"]
  guard let kind = kinds.first(where: type.hasPrefix), type.hasSuffix(">") else { return nil }
  return String(type.dropFirst(kind.count).dropLast())
}

/// The calls of sorted() that are the only readers of the array that `made` returned, or nil when
/// something else reads it too.
func silSortsReading(
  _ made: Int, in function: SilFunction, isSorted: (Int) -> Bool
) -> [Int]? {
  let instructions = function.blocks.flatMap(\.instructions)
  var sorts: [Int] = []
  var waiting = [made]
  var seen: Set<Int> = []
  while let id = waiting.popLast() {
    guard seen.insert(id).inserted else { continue }
    for use in instructions where use.operands.contains(id) {
      switch use.name {
      case "debug_value", "retain_value", "release_value", "destroy_value", "destroy_addr",
        "dealloc_stack", "end_borrow":
        continue
      case "load", "load_borrow", "copy_value", "begin_borrow", "move_value":
        waiting += use.results
      case "store" where use.operands.count == 2:
        let slot = use.operands[1]
        let writers = instructions.filter { $0.name == "store" && $0.operands.last == slot }
        guard writers.count == 1,
          instructions.contains(where: { $0.name == "alloc_stack" && $0.results == [slot] })
        else { return nil }
        waiting.append(slot)
      case "apply":
        guard use.operands.count == 2, use.operands[1] == id, isSorted(use.operands[0]) else {
          return nil
        }
        sorts += use.results
      default: return nil
      }
    }
  }
  return sorts
}
