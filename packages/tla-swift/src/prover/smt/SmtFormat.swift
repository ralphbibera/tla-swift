/// tla-ts src/prover/smt/format.ts

private let spelled: [UInt16: String] = [
  92: "backslash_",
  43: "plussign_",
  45: "hyphen_",
  42: "asterisk_",
  47: "slash_",
  37: "percentsign_",
  94: "circumflexaccent_",
  38: "ampersand_",
  64: "atsign_",
  35: "pound_",
  36: "dollarsign_",
  40: "leftparenthesis_",
  41: "rightparenthesis_",
  124: "verticalbar_",
  46: "period_",
  58: "colon_",
  63: "questionmark_",
  33: "exclamationmark_",
  60: "lessthansign_",
  62: "greaterthansign_",
  61: "equalsign_",
  32: "space_",
]

private func getHexCode(_ character: UInt16) -> String {
  String(character, radix: 16)
}

// Deviation from tlapm: it leaves the characters it has no word for, such as an apostrophe.
private func spell(_ character: UInt16) -> String {
  spelled[character] ?? "u\(getHexCode(character))_"
}

// 0 = special, 1 = safe ASCII word/~/,, 2 = underscore '_'
private func getAsciiClass(_ character: UInt16) -> Int {
  if character >= 65 && character <= 90 { return 1 }
  if character >= 97 && character <= 122 { return 1 }
  if character >= 48 && character <= 57 { return 1 }
  if character == 126 { return 1 }  // '~'
  if character == 44 { return 1 }  // ','
  if character == 95 { return 2 }  // '_'
  return 0
}

private func doubleUnderscores(_ units: [UInt16]) -> String {
  var out: [UInt16] = []
  for unit in units {
    if unit == 95 {
      out.append(95)
      out.append(95)
    } else {
      out.append(unit)
    }
  }
  return String(decoding: out, as: UTF16.self)
}

func formatName(_ name: String) -> String {
  let units = Array(name.utf16)
  let len = units.count
  var hasUnderscore = false
  for i in 0..<len {
    let c = units[i]
    let cls = getAsciiClass(c)
    if cls == 1 { continue }
    if cls == 2 {
      hasUnderscore = true
      continue
    }
    var replaced: [UInt16] = []
    for unit in units {
      if getAsciiClass(unit) == 0 {
        replaced.append(contentsOf: Array(spell(unit).utf16))
      } else {
        replaced.append(unit)
      }
    }
    return "smt__\(doubleUnderscores(replaced))"
  }
  if !hasUnderscore { return "smt__\(name)" }
  var out = "smt__"
  var last = 0
  var pos = units.firstIndex(of: 95) ?? -1
  while pos != -1 {
    out += "\(String(decoding: units[last..<pos], as: UTF16.self))__"
    last = pos + 1
    pos = units[last...].firstIndex(of: 95) ?? -1
  }
  return out + String(decoding: units[last...], as: UTF16.self)
}

// Deviation from tlapm: a "|" in a string ends the label early, and the script runs what follows.
func formatLabel(_ label: String) -> String {
  let units = Array(label.utf16)
  if units.contains(124) || units.contains(92) {
    var out: [UInt16] = []
    for unit in units {
      if unit == 124 || unit == 92 {
        out.append(contentsOf: Array(spell(unit).utf16))
      } else {
        out.append(unit)
      }
    }
    return String(decoding: out, as: UTF16.self)
  }
  return label
}

let tlaPrefix: String = formatName("TLA__")

private let codedPrefix: String = tlaPrefix + "!"

private let unspelled: [(word: [UInt16], character: UInt16)] = [
  (Array("backslash_".utf16), 92),
  (Array("plussign_".utf16), 43),
  (Array("hyphen_".utf16), 45),
  (Array("asterisk_".utf16), 42),
  (Array("slash_".utf16), 47),
  (Array("percentsign_".utf16), 37),
  (Array("circumflexaccent_".utf16), 94),
  (Array("ampersand_".utf16), 38),
  (Array("atsign_".utf16), 64),
  (Array("pound_".utf16), 35),
  (Array("dollarsign_".utf16), 36),
  (Array("leftparenthesis_".utf16), 40),
  (Array("rightparenthesis_".utf16), 41),
  (Array("verticalbar_".utf16), 124),
  (Array("period_".utf16), 46),
  (Array("colon_".utf16), 58),
  (Array("questionmark_".utf16), 63),
  (Array("exclamationmark_".utf16), 33),
  (Array("lessthansign_".utf16), 60),
  (Array("greaterthansign_".utf16), 62),
  (Array("equalsign_".utf16), 61),
  (Array("space_".utf16), 32),
]

private func hasPossibleSpelled(_ text: [UInt16]) -> Bool {
  var idx = text.firstIndex(of: 95) ?? -1
  while idx != -1 {
    if idx >= 5 {
      let c1 = text[idx - 1]
      let c2 = text[idx - 2]
      if (c1 == 110 && (c2 == 103 || c2 == 101 || c2 == 111))  // gn, en, on
        || (c1 == 104 && c2 == 115)  // sh
        || (c1 == 107 && (c2 == 115 || c2 == 114))  // sk, rk
        || (c1 == 116 && c2 == 110)  // nt
        || (c1 == 100 && (c2 == 110 || c2 == 111))  // nd, od
        || (c1 == 115 && c2 == 105)  // is
        || (c1 == 114 && c2 == 97)  // ar
        || (c1 == 101 && c2 == 99)  // ce
      {
        return true
      }
    }
    idx = text[(idx + 1)...].firstIndex(of: 95) ?? -1
  }
  return false
}

func getTlaName(_ symbol: String) -> String? {
  let units = Array(symbol.utf16)
  let prefix = Array(tlaPrefix.utf16)
  if !units.starts(with: prefix) { return nil }
  if units.count > prefix.count && units[prefix.count] == 33 {
    var result: [UInt16] = []
    var index = prefix.count + 1
    while index < units.count {
      if units[index] == 46 {
        var end = index + 1
        while end < units.count
          && ((units[end] >= 48 && units[end] <= 57) || (units[end] >= 97 && units[end] <= 102))
        {
          end += 1
        }
        if end > index + 1 && end < units.count && units[end] == 46 {
          var value = 0
          for digitIndex in (index + 1)..<end {
            let digit =
              units[digitIndex] <= 57 ? Int(units[digitIndex] - 48) : Int(units[digitIndex] - 87)
            value = (value << 4 | digit) & 0xffff
          }
          result.append(UInt16(truncatingIfNeeded: value))
          index = end + 1
        } else {
          result.append(46)
          index += 1
        }
      } else {
        result.append(units[index])
        index += 1
      }
    }
    return String(decoding: result, as: UTF16.self)
  }
  let rest = Array(units[prefix.count...])
  if !rest.contains(95) { return String(decoding: rest, as: UTF16.self) }
  var unescaped: [UInt16] = []
  var i = 0
  while i < rest.count {
    if i + 1 < rest.count && rest[i] == 95 && rest[i + 1] == 95 {
      unescaped.append(95)
      i += 2
    } else {
      unescaped.append(rest[i])
      i += 1
    }
  }
  if !hasPossibleSpelled(unescaped) { return String(decoding: unescaped, as: UTF16.self) }
  var out: [UInt16] = []
  var index = 0
  while index < unescaped.count {
    var matched = false
    for entry in unspelled {
      if unescaped[index...].starts(with: entry.word) {
        out.append(entry.character)
        index += entry.word.count
        matched = true
        break
      }
    }
    if !matched {
      out.append(unescaped[index])
      index += 1
    }
  }
  return String(decoding: out, as: UTF16.self)
}

func tla(_ name: String) -> String {
  let symbol = formatName("TLA__\(name)")
  if (getTlaName(symbol).map { Array($0.utf16) }) == Array(name.utf16) {
    return symbol
  }
  let units = Array(name.utf16)
  var out: [UInt16] = []
  for unit in units {
    let isWord =
      (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122) || (unit >= 48 && unit <= 57)
    if isWord {
      out.append(unit)
    } else {
      out.append(contentsOf: Array(".\(getHexCode(unit)).".utf16))
    }
  }
  return codedPrefix + String(decoding: out, as: UTF16.self)
}

let mem = tla("Mem")
let setExtTrigger = tla("SetExtTrigger")
let subsetEq = tla("SubsetEq")
let cup = tla("Cup")
let cap = tla("Cap")
let setMinus = tla("SetMinus")
let subset = tla("Subset")
let union = tla("Union")
let ttIdv = tla("Tt_Idv")
let castBool = tla("Cast_Bool")
let boolSet = tla("BoolSet")
let strSet = tla("StrSet")
let intSet = tla("IntSet")
let natSet = tla("NatSet")
let castInt = tla("Cast_Int")
let projInt = tla("Proj_Int")
let intLteq = tla("IntLteq")
let intPlus = tla("IntPlus")
let intMinus = tla("IntMinus")
let intRange = tla("IntRange")
let funApp = tla("FunApp")
let funDom = tla("FunDom")
let funIsafcn = tla("FunIsafcn")
let funSet = tla("FunSet")
let funExcept = tla("FunExcept")
let trigEq = tla("TrigEq_Set$Idv$")
let isSetOf = tla("IsSetOf")
let seq = tla("Seq")
let len = tla("Len")
let cat = tla("Cat")
let append = tla("Append")
let head = tla("Head")
let tail = tla("Tail")
let subSeq = tla("SubSeq")
let tuple0 = tla("Tuple_0")

let tupleSyms: [String] = (0...16).map { $0 == 0 ? tuple0 : tla("Tuple_\($0)") }

let setEnumSyms: [String] = (0...16).map { tla("SetEnum_\($0)") }

let productSyms: [String] = (0...16).map { tla("Product_\($0)") }

let strlitPrefix: String = tlaPrefix + "StrLit__"

func isPlainStrLitSymbol(_ sym: String) -> Bool {
  let units = Array(sym.utf16)
  let prefix = Array(strlitPrefix.utf16)
  if units.count <= prefix.count || !units.starts(with: prefix) { return false }
  for i in prefix.count..<units.count {
    let c = units[i]
    if c >= 128 || getAsciiClass(c) != 1 { return false }
  }
  return true
}

func tlaStrLit(_ value: String) -> String {
  let units = Array(value.utf16)
  for i in 0..<units.count {
    let c = units[i]
    if c >= 128 || getAsciiClass(c) != 1 { return tla("StrLit_\(value)") }
  }
  return strlitPrefix + value
}

let knownTlaNames: OrderedMap<String, String> = {
  let names = OrderedMap<String, String>()
  let list = [
    "Mem",
    "SetExtTrigger",
    "SubsetEq",
    "Cup",
    "Cap",
    "SetMinus",
    "Subset",
    "Union",
    "Tt_Idv",
    "Cast_Bool",
    "BoolSet",
    "StrSet",
    "IntSet",
    "NatSet",
    "Cast_Int",
    "Proj_Int",
    "IntLteq",
    "IntPlus",
    "IntMinus",
    "IntRange",
    "FunApp",
    "FunDom",
    "FunIsafcn",
    "FunSet",
    "FunExcept",
    "TrigEq_Set$Idv$",
    "IsSetOf",
    "Seq",
    "Len",
    "Cat",
    "Append",
    "Head",
    "Tail",
    "SubSeq",
    "Tuple_0",
    "Tuple_1",
    "Tuple_2",
    "Tuple_3",
    "Tuple_4",
    "Tuple_5",
    "Tuple_6",
    "Tuple_7",
    "Tuple_8",
    "Tuple_9",
    "Tuple_10",
    "Tuple_11",
    "Tuple_12",
    "Tuple_13",
    "Tuple_14",
    "Tuple_15",
    "Tuple_16",
    "SetEnum_0",
    "SetEnum_1",
    "SetEnum_2",
    "SetEnum_3",
    "SetEnum_4",
    "SetEnum_5",
    "SetEnum_6",
    "SetEnum_7",
    "SetEnum_8",
    "SetEnum_9",
    "SetEnum_10",
    "SetEnum_11",
    "SetEnum_12",
    "SetEnum_13",
    "SetEnum_14",
    "SetEnum_15",
    "SetEnum_16",
    "Product_0",
    "Product_1",
    "Product_2",
    "Product_3",
    "Product_4",
    "Product_5",
    "Product_6",
    "Product_7",
    "Product_8",
    "Product_9",
    "Product_10",
    "Product_11",
    "Product_12",
    "Product_13",
    "Product_14",
    "Product_15",
    "Product_16",
    "IntTimes",
    "IntExp",
    "IntQuotient",
    "IntRemainder",
    "IntUminus",
    "BSeq",
    "TIntPlus",
    "TIntMinus",
    "TIntTimes",
    "TIntUminus",
    "TIntLteq",
    "TIntLt",
    "TIntGteq",
    "TIntGt",
    "SetEnum_0",
    "SetEnum_1",
    "SetEnum_2",
    "SetEnum_3",
    "Tuple_1",
    "Tuple_2",
    "Tuple_3",
    "IntLit_0",
    "IntLit_1",
    "TIntLit_0",
    "TIntLit_1",
  ]
  for name in list {
    names.set(tla(name), name)
  }
  return names
}()

let nativeOperators: OrderedMap<String, String> = {
  let map = OrderedMap<String, String>()
  let entries: [(String, String)] = [
    ("TIntPlus", "+"),
    ("TIntMinus", "-"),
    ("TIntTimes", "*"),
    ("TIntUminus", "-"),
    ("TIntLteq", "<="),
    ("TIntLt", "<"),
    ("TIntGteq", ">="),
    ("TIntGt", ">"),
  ]
  for entry in entries {
    map.set(tla(entry.0), entry.1)
  }
  return map
}()

func getNames(_ prefix: String, _ count: Int) -> [String] {
  (0..<count).map { index in "\(prefix)\(index + 1)" }
}

func getVariable(_ name: String, _ depth: Int, _ sort: String = "Idv") -> String {
  let suffix = sort == "Idv" ? "" : ":" + sort
  return "\(name)\(suffix)#\(depth)"
}

func getVariableSort(_ variable: String) -> String? {
  let units = Array(variable.utf16)
  var index = units.count
  var digits = 0
  while index > 0 {
    let c = units[index - 1]
    if c >= 48 && c <= 57 {
      index -= 1
      digits += 1
    } else {
      break
    }
  }
  if digits == 0 { return nil }
  if index == 0 || units[index - 1] != 35 { return nil }
  index -= 1
  let wordEnd = index
  while index > 0 {
    let c = units[index - 1]
    if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95 {
      index -= 1
    } else {
      break
    }
  }
  if index == wordEnd { return nil }
  if index == 0 || units[index - 1] != 58 { return nil }
  return String(decoding: units[index..<wordEnd], as: UTF16.self)
}

func getBinders(_ variables: [String], _ sort: String = "Idv") -> String {
  variables.map { variable in "(\(variable) \(getVariableSort(variable) ?? sort))" }.joined(
    separator: " ")
}

func forall(
  _ variables: [String], _ body: String, _ patterns: [[String]] = [], _ sort: String = "Idv"
) -> String {
  if variables.isEmpty { return body }
  let inner: String
  if patterns.isEmpty {
    inner = body
  } else {
    let texts = patterns.map { pattern in ":pattern (\(pattern.joined(separator: " ")))" }.joined(
      separator: " ")
    inner = "(! \(body) \(texts))"
  }
  return "(forall (\(getBinders(variables, sort))) \(inner))"
}

func conjoin(_ items: [String]) -> String {
  if items.isEmpty { return "true" }
  if items.count == 1 { return items[0] }
  return "(and \(items.joined(separator: " ")))"
}

func disjoin(_ items: [String]) -> String {
  if items.isEmpty { return "false" }
  if items.count == 1 { return items[0] }
  return "(or \(items.joined(separator: " ")))"
}

func call(_ symbol: String, _ args: [String]) -> String {
  if args.isEmpty { return symbol }
  return "(\(symbol) \(args.joined(separator: " ")))"
}

func declare(_ symbol: String, _ arity: Int, _ sort: String = "Idv", _ argSort: String = "Idv")
  -> String
{
  let list = [String](repeating: argSort, count: arity).joined(separator: " ")
  return "(declare-fun \(symbol) (\(list)) \(sort))"
}

func getClosing(_ text: String, _ from: Int) -> Int {
  let units = Array(text.utf16)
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

private func findBytes(_ units: [UInt8], _ part: [UInt8], _ start: Int) -> Int {
  var index = start
  while index + part.count <= units.count {
    if units[index...].starts(with: part) { return index }
    index += 1
  }
  return -1
}

func replaceTokens(
  _ text: String, _ replacements: OrderedMap<String, String>, _ onlyPrefix: String? = nil
) -> String {
  let units = Array(text.utf8)
  let len = units.count
  if let prefix = onlyPrefix {
    let prefixUnits = Array(prefix.utf8)
    let prefixLen = prefixUnits.count
    var pos = findBytes(units, prefixUnits, 0)
    if pos == -1 { return text }
    var out = ""
    var lastEnd = 0
    while pos != -1 {
      if pos == 0 || units[pos - 1] <= 32 || units[pos - 1] == 40 || units[pos - 1] == 41 {
        var end = pos + prefixLen
        while end < len {
          let ch = units[end]
          if ch <= 32 || ch == 40 || ch == 41 { break }
          end += 1
        }
        let tok = String(decoding: units[pos..<end], as: UTF8.self)
        let rep = replacements.get(tok)
        if let rep = rep, rep != tok {
          out += String(decoding: units[lastEnd..<pos], as: UTF8.self) + rep
          lastEnd = end
        }
        pos = findBytes(units, prefixUnits, end)
      } else {
        pos = findBytes(units, prefixUnits, pos + prefixLen)
      }
    }
    return lastEnd == 0 ? text : out + String(decoding: units[lastEnd..<len], as: UTF8.self)
  }
  var out = ""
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
    let tok = String(decoding: units[start..<i], as: UTF8.self)
    let rep = replacements.get(tok)
    if let rep = rep, rep != tok {
      out += String(decoding: units[lastEnd..<start], as: UTF8.self) + rep
      lastEnd = i
    }
  }
  return lastEnd == 0 ? text : out + String(decoding: units[lastEnd..<len], as: UTF8.self)
}

func replaceToken(_ text: String, _ token: String, _ replacement: String) -> String {
  let replacements = OrderedMap<String, String>()
  replacements.set(token, replacement)
  return replaceTokens(text, replacements)
}
