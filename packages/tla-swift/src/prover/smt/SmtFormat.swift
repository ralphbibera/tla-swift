import Foundation

private let SPELLED: [String: String] = [
  "\\": "backslash_",
  "+": "plussign_",
  "-": "hyphen_",
  "*": "asterisk_",
  "/": "slash_",
  "%": "percentsign_",
  "^": "circumflexaccent_",
  "&": "ampersand_",
  "@": "atsign_",
  "#": "pound_",
  "$": "dollarsign_",
  "(": "leftparenthesis_",
  ")": "rightparenthesis_",
  "|": "verticalbar_",
  ".": "period_",
  ":": "colon_",
  "?": "questionmark_",
  "!": "exclamationmark_",
  "<": "lessthansign_",
  ">": "greaterthansign_",
  "=": "equalsign_",
  " ": "space_",
]

private let SPELLED_ORDER = [
  "\\", "+", "-", "*", "/", "%", "^", "&", "@", "#", "$", "(", ")", "|", ".", ":", "?",
  "!", "<", ">", "=", " ",
]

private let UNSPELLED: [String: String] = Dictionary(
  uniqueKeysWithValues: SPELLED_ORDER.compactMap { key in
    SPELLED[key].map { ($0, key) }
  })

private let SPELLED_WORD_ORDER: [(String, String)] = SPELLED_ORDER.compactMap { key in
  SPELLED[key].map { ($0, key) }
}

private let ASCII_CLASS: [UInt8] = {
  var table = [UInt8](repeating: 0, count: 128)
  for c in 65...90 { table[c] = 1 }
  for c in 97...122 { table[c] = 1 }
  for c in 48...57 { table[c] = 1 }
  table[126] = 1
  table[44] = 1
  table[95] = 2
  return table
}()

private func utf16Units(_ text: String) -> [UInt16] {
  Array(text.utf16)
}

private func stringFromUnits(_ units: ArraySlice<UInt16>) -> String {
  String(decoding: units, as: UTF16.self)
}

private func stringFromUnit(_ unit: UInt16) -> String {
  String(decoding: [unit], as: UTF16.self)
}

private func hexCode(_ unit: UInt16) -> String {
  String(unit, radix: 16)
}

private func spellUnit(_ unit: UInt16) -> String {
  let text = stringFromUnit(unit)
  return SPELLED[text] ?? "u\(hexCode(unit))_"
}

private func isAsciiWordUnit(_ unit: UInt16) -> Bool {
  guard unit < 128 else { return false }
  let cls = ASCII_CLASS[Int(unit)]
  return cls == 1 || cls == 2
}

func formatName(_ name: String) -> String {
  let units = utf16Units(name)
  var hasUnderscore = false
  for unit in units {
    let cls = unit < 128 ? ASCII_CLASS[Int(unit)] : 0
    if cls == 1 { continue }
    if cls == 2 {
      hasUnderscore = true
      continue
    }
    var replaced = ""
    for inner in units {
      if isAsciiWordUnit(inner) {
        replaced += stringFromUnit(inner)
      } else {
        replaced += spellUnit(inner)
      }
    }
    return "smt__" + replaced.replacingOccurrences(of: "_", with: "__")
  }
  if !hasUnderscore { return "smt__\(name)" }
  var out = "smt__"
  var last = 0
  var position = units.firstIndex(of: 95)
  while let current = position {
    out += stringFromUnits(units[last..<current]) + "__"
    last = current + 1
    position = last < units.count ? units[last...].firstIndex(of: 95) : nil
  }
  out += stringFromUnits(units[last...])
  return out
}

func formatLabel(_ label: String) -> String {
  if !label.contains("|") && !label.contains("\\") { return label }
  var out = ""
  for unit in utf16Units(label) {
    if unit == 124 || unit == 92 {
      out += spellUnit(unit)
    } else {
      out += stringFromUnit(unit)
    }
  }
  return out
}

let TLA_PREFIX = formatName("TLA__")
private let CODED_PREFIX = "\(TLA_PREFIX)!"

private func hasPossibleSpelled(_ text: String) -> Bool {
  let units = utf16Units(text)
  var index = units.firstIndex(of: 95)
  while let current = index {
    if current >= 5 {
      let c1 = units[current - 1]
      let c2 = units[current - 2]
      if (c1 == 110 && (c2 == 103 || c2 == 101 || c2 == 111))
        || (c1 == 104 && c2 == 115)
        || (c1 == 107 && (c2 == 115 || c2 == 114))
        || (c1 == 116 && c2 == 110)
        || (c1 == 100 && (c2 == 110 || c2 == 111))
        || (c1 == 115 && c2 == 105)
        || (c1 == 114 && c2 == 97)
        || (c1 == 101 && c2 == 99)
      {
        return true
      }
    }
    index = current + 1 < units.count ? units[(current + 1)...].firstIndex(of: 95) : nil
  }
  return false
}

private func decodeCodedSymbol(_ symbol: String) -> String {
  let units = utf16Units(symbol)
  let start = utf16Units(CODED_PREFIX).count
  var out = ""
  var i = start
  while i < units.count {
    if units[i] == 46 {
      var j = i + 1
      while j < units.count {
        let unit = units[j]
        let isHex = (unit >= 48 && unit <= 57) || (unit >= 97 && unit <= 102)
        if !isHex { break }
        j += 1
      }
      if j > i + 1 && j < units.count && units[j] == 46 {
        let digits = stringFromUnits(units[(i + 1)..<j])
        let value = UInt64(digits, radix: 16) ?? 0
        out += stringFromUnit(UInt16(truncatingIfNeeded: value))
        i = j + 1
        continue
      }
    }
    out += stringFromUnit(units[i])
    i += 1
  }
  return out
}

private func findToken(_ prefix: String, from start: Int, in units: [UInt16]) -> Int {
  let needle = utf16Units(prefix)
  if needle.isEmpty { return start <= units.count ? start : -1 }
  if start >= units.count { return -1 }
  var i = start
  while i + needle.count <= units.count {
    if Array(units[i..<(i + needle.count)]) == needle { return i }
    i += 1
  }
  return -1
}

private func replaceDoubleUnderscores(_ text: String) -> String {
  let units = utf16Units(text)
  var out = ""
  var i = 0
  while i < units.count {
    if units[i] == 95 && i + 1 < units.count && units[i + 1] == 95 {
      out += "_"
      i += 2
    } else {
      out += stringFromUnit(units[i])
      i += 1
    }
  }
  return out
}

private func replaceSpelledWords(_ text: String) -> String {
  let units = utf16Units(text)
  let words = SPELLED_WORD_ORDER.map { (utf16Units($0.0), $0.1) }
  var out = ""
  var i = 0
  while i < units.count {
    var matched = false
    for (wordUnits, replacement) in words {
      if i + wordUnits.count <= units.count
        && Array(units[i..<(i + wordUnits.count)]) == wordUnits
      {
        out += replacement
        i += wordUnits.count
        matched = true
        break
      }
    }
    if !matched {
      out += stringFromUnit(units[i])
      i += 1
    }
  }
  return out
}

private func decodeTlaName(_ symbol: String) -> String? {
  let units = utf16Units(symbol)
  let prefixUnits = utf16Units(TLA_PREFIX)
  if units.count < prefixUnits.count
    || Array(units[0..<prefixUnits.count]) != prefixUnits
  {
    return nil
  }
  if units.count > prefixUnits.count && units[prefixUnits.count] == 33 {
    return decodeCodedSymbol(symbol)
  }
  let rest = stringFromUnits(units[prefixUnits.count...])
  if !rest.contains("_") { return rest }
  let unescaped = replaceDoubleUnderscores(rest)
  if !hasPossibleSpelled(unescaped) { return unescaped }
  return replaceSpelledWords(unescaped)
}

private let knownTlaNames: [String: String] = {
  var names: [String] = [
    "Mem", "SetExtTrigger", "SubsetEq", "Cup", "Cap", "SetMinus", "Subset", "Union",
    "Tt_Idv", "Cast_Bool", "BoolSet", "StrSet", "IntSet", "NatSet", "Cast_Int", "Proj_Int",
    "IntLteq", "IntPlus", "IntMinus", "IntRange", "FunApp", "FunDom", "FunIsafcn", "FunSet",
    "FunExcept", "TrigEq_Set$Idv$", "IsSetOf", "Seq", "Len", "Cat", "Append", "Head", "Tail",
    "SubSeq", "Tuple_0",
  ]
  names += (1...16).map { "Tuple_\($0)" }
  names += (0...16).map { "SetEnum_\($0)" }
  names += (0...16).map { "Product_\($0)" }
  names += [
    "IntTimes", "IntExp", "IntQuotient", "IntRemainder", "IntUminus", "BSeq",
    "TIntPlus", "TIntMinus", "TIntTimes", "TIntUminus", "TIntLteq", "TIntLt", "TIntGteq",
    "TIntGt", "SetEnum_0", "SetEnum_1", "SetEnum_2", "SetEnum_3", "Tuple_1", "Tuple_2",
    "Tuple_3", "IntLit_0", "IntLit_1", "TIntLit_0", "TIntLit_1",
  ]
  var map: [String: String] = [:]
  for name in names {
    let symbol = formatName("TLA__\(name)")
    if decodeTlaName(symbol) == name {
      map[symbol] = name
    } else {
      map[codedTlaName(name)] = name
    }
  }
  return map
}()

func getTlaName(_ symbol: String) -> String? {
  if let known = knownTlaNames[symbol] { return known }
  return decodeTlaName(symbol)
}

func isKnownTlaName(_ symbol: String) -> Bool {
  knownTlaNames[symbol] != nil
}

private func codedTlaName(_ name: String) -> String {
  var out = CODED_PREFIX
  for unit in utf16Units(name) {
    let isWord = (unit >= 48 && unit <= 57) || (unit >= 65 && unit <= 90)
      || (unit >= 97 && unit <= 122)
    if isWord {
      out += stringFromUnit(unit)
    } else {
      out += ".\(hexCode(unit))."
    }
  }
  return out
}

func tla(_ name: String) -> String {
  let symbol = formatName("TLA__\(name)")
  return decodeTlaName(symbol) == name ? symbol : codedTlaName(name)
}

let MEM = tla("Mem")
let SET_EXT_TRIGGER = tla("SetExtTrigger")
let SUBSET_EQ = tla("SubsetEq")
let CUP = tla("Cup")
let CAP = tla("Cap")
let SET_MINUS = tla("SetMinus")
let SUBSET = tla("Subset")
let UNION = tla("Union")
let TT_IDV = tla("Tt_Idv")
let CAST_BOOL = tla("Cast_Bool")
let BOOL_SET = tla("BoolSet")
let STR_SET = tla("StrSet")
let INT_SET = tla("IntSet")
let NAT_SET = tla("NatSet")
let CAST_INT = tla("Cast_Int")
let PROJ_INT = tla("Proj_Int")
let INT_LTEQ = tla("IntLteq")
let INT_PLUS = tla("IntPlus")
let INT_MINUS = tla("IntMinus")
let INT_RANGE = tla("IntRange")
let FUN_APP = tla("FunApp")
let FUN_DOM = tla("FunDom")
let FUN_ISAFCN = tla("FunIsafcn")
let FUN_SET = tla("FunSet")
let FUN_EXCEPT = tla("FunExcept")
let TRIG_EQ = tla("TrigEq_Set$Idv$")
let IS_SET_OF = tla("IsSetOf")
let SEQ = tla("Seq")
let LEN = tla("Len")
let CAT = tla("Cat")
let APPEND = tla("Append")
let HEAD = tla("Head")
let TAIL = tla("Tail")
let SUB_SEQ = tla("SubSeq")
let TUPLE_0 = tla("Tuple_0")
let TUPLE_SYMS: [String] = (0...16).map { n in n == 0 ? TUPLE_0 : tla("Tuple_\(n)") }
let SET_ENUM_SYMS: [String] = (0...16).map { tla("SetEnum_\($0)") }
let PRODUCT_SYMS: [String] = (0...16).map { tla("Product_\($0)") }
let STRLIT_PREFIX = "\(TLA_PREFIX)StrLit__"

func isPlainStrLitSymbol(_ symbol: String) -> Bool {
  let units = utf16Units(symbol)
  let prefixUnits = utf16Units(STRLIT_PREFIX)
  let len = units.count
  if len <= prefixUnits.count || Array(units[0..<prefixUnits.count]) != prefixUnits {
    return false
  }
  for i in prefixUnits.count..<len {
    let c = units[i]
    if c >= 128 || ASCII_CLASS[Int(c)] != 1 { return false }
  }
  return true
}

func tlaStrLit(_ value: String) -> String {
  for unit in utf16Units(value) {
    if unit >= 128 || ASCII_CLASS[Int(unit)] != 1 { return tla("StrLit_\(value)") }
  }
  return STRLIT_PREFIX + value
}

let NATIVE_OPERATORS: [String: String] = [
  tla("TIntPlus"): "+",
  tla("TIntMinus"): "-",
  tla("TIntTimes"): "*",
  tla("TIntUminus"): "-",
  tla("TIntLteq"): "<=",
  tla("TIntLt"): "<",
  tla("TIntGteq"): ">=",
  tla("TIntGt"): ">",
]

let BUILTIN_SYMBOLS: [ObligationBuiltin: String] = [
  .cup: CUP,
  .cap: CAP,
  .setminus: SET_MINUS,
  .subset: SUBSET,
  .union: UNION,
  .domain: FUN_DOM,
  .plus: INT_PLUS,
  .minus: INT_MINUS,
  .times: tla("IntTimes"),
  .exp: tla("IntExp"),
  .quotient: tla("IntQuotient"),
  .remainder: tla("IntRemainder"),
  .uminus: tla("IntUminus"),
  .range: INT_RANGE,
  .seq: SEQ,
  .len: LEN,
  .bseq: tla("BSeq"),
  .cat: CAT,
  .append: APPEND,
  .head: HEAD,
  .tail: TAIL,
  .subseq: SUB_SEQ,
]

func getSmtNames(_ prefix: String, _ count: Int) -> [String] {
  (0..<count).map { "\(prefix)\($0 + 1)" }
}

func getVariable(_ name: String, _ depth: Int, _ sort: String = "Idv") -> String {
  "\(name)\(sort == "Idv" ? "" : ":\(sort)")#\(depth)"
}

private func isWordUnit(_ unit: UInt16) -> Bool {
  (unit >= 48 && unit <= 57) || (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122)
    || unit == 95
}

func getVariableSort(_ variable: String) -> String? {
  let units = utf16Units(variable)
  var i = units.count
  while i > 0 && units[i - 1] >= 48 && units[i - 1] <= 57 { i -= 1 }
  if i == units.count || i == 0 || units[i - 1] != 35 { return nil }
  let hash = i - 1
  var start = hash
  while start > 0 && isWordUnit(units[start - 1]) { start -= 1 }
  if start == hash || start == 0 || units[start - 1] != 58 { return nil }
  return stringFromUnits(units[start..<hash])
}

func getBinders(_ variables: [String], _ sort: String = "Idv") -> String {
  variables.map { "(\($0) \(getVariableSort($0) ?? sort))" }.joined(separator: " ")
}

func forall(
  _ variables: [String], _ body: String, _ patterns: [[String]] = [], _ sort: String = "Idv"
) -> String {
  if variables.isEmpty { return body }
  let binder = getBinders(variables, sort)
  if patterns.isEmpty { return "(forall (\(binder)) \(body))" }
  let patternText = patterns.map { ":pattern (\($0.joined(separator: " ")))" }.joined(separator: " ")
  return "(forall (\(binder)) (! \(body) \(patternText)))"
}

func conjoin(_ items: [String]) -> String {
  items.isEmpty ? "true" : items.count == 1 ? items[0] : "(and \(items.joined(separator: " ")))"
}

func disjoin(_ items: [String]) -> String {
  items.isEmpty ? "false" : items.count == 1 ? items[0] : "(or \(items.joined(separator: " ")))"
}

func call(_ symbol: String, _ args: [String]) -> String {
  args.isEmpty ? symbol : "(\(symbol) \(args.joined(separator: " ")))"
}

private let IDV_ARG_LISTS = ["()", "(Idv)", "(Idv Idv)", "(Idv Idv Idv)", "(Idv Idv Idv Idv)"]

func declare(_ symbol: String, _ arity: Int, _ sort: String = "Idv", _ argSort: String = "Idv") -> String {
  if argSort == "Idv" && arity < IDV_ARG_LISTS.count {
    return "(declare-fun \(symbol) \(IDV_ARG_LISTS[arity]) \(sort))"
  }
  return "(declare-fun \(symbol) (\(Array(repeating: argSort, count: arity).joined(separator: " "))) \(sort))"
}

func getClosing(_ text: String, _ from: Int) -> Int {
  let units = utf16Units(text)
  var depth = 0
  var index = from
  while index < units.count {
    if units[index] == 40 { depth += 1 }
    if units[index] == 41 { depth -= 1 }
    if depth == 0 { return index }
    index += 1
  }
  return units.count
}

func replaceTokens(
  _ text: String, _ replacements: [String: String], onlyPrefix: String? = nil
) -> String {
  let units = utf16Units(text)
  let len = units.count
  if let onlyPrefix {
    let prefixLen = utf16Units(onlyPrefix).count
    var pos = findToken(onlyPrefix, from: 0, in: units)
    if pos == -1 { return text }
    var outUnits: [UInt16] = []
    var lastEnd = 0
    while pos != -1 {
      let previous = pos > 0 ? units[pos - 1] : 0
      if pos == 0 || previous <= 32 || previous == 40 || previous == 41 {
        var end = pos + prefixLen
        while end < len {
          let ch = units[end]
          if ch <= 32 || ch == 40 || ch == 41 { break }
          end += 1
        }
        let token = stringFromUnits(units[pos..<end])
        if let rep = replacements[token], rep != token {
          outUnits.append(contentsOf: units[lastEnd..<pos])
          outUnits.append(contentsOf: utf16Units(rep))
          lastEnd = end
        }
        pos = findToken(onlyPrefix, from: end, in: units)
      } else {
        pos = findToken(onlyPrefix, from: pos + prefixLen, in: units)
      }
    }
    if lastEnd == 0 { return text }
    outUnits.append(contentsOf: units[lastEnd..<units.count])
    return String(decoding: outUnits, as: UTF16.self)
  }
  var outUnits: [UInt16] = []
  var lastEnd = 0
  var i = 0
  while i < len {
    let c = units[i]
    if c <= 32 || c == 40 || c == 41 {
      i += 1
      continue
    }
    let start = i
    i += 1
    while i < len {
      let ch = units[i]
      if ch <= 32 || ch == 40 || ch == 41 { break }
      i += 1
    }
    let token = stringFromUnits(units[start..<i])
    if let rep = replacements[token], rep != token {
      outUnits.append(contentsOf: units[lastEnd..<start])
      outUnits.append(contentsOf: utf16Units(rep))
      lastEnd = i
    }
  }
  if lastEnd == 0 { return text }
  outUnits.append(contentsOf: units[lastEnd..<units.count])
  return String(decoding: outUnits, as: UTF16.self)
}

func replaceToken(_ text: String, _ token: String, _ replacement: String) -> String {
  replaceTokens(text, [token: replacement])
}
