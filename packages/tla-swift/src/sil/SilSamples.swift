/// The values to try for a type, as TLA+ sets.
struct SilDomain {
  private(set) var all: String
  /// A few values that differ as much as possible. Integers keep 0, because many bugs need it.
  private(set) var few: String
  /// Roughly how many values `all` and `few` have.
  private(set) var size: Int
  private(set) var fewSize: Int
  /// What `few` holds, in words.
  let fewText: String
  /// Collections of any one element, but of more elements only from a few.
  var some: (set: String, size: Int, limit: String)?
  /// What `all` leaves out of the values that the docs promise for the type.
  var limits: [String] = []
  /// The sets are empty until earlier calls have returned a value of each of these types.
  var needs: Set<String> = []
  /// Whether `all` has every value that a call can pass, or every value that a tag allows.
  var isComplete = false
  /// Whether a tag chose the values, so that none may be left out.
  var isPinned = false
  /// The operator that makes the value that each member stands for, when that needs memory.
  var maker: String?
  /// The earlier arguments whose object this argument can be too.
  private(set) var repeats: [Int] = []
  /// Limits that also hold for `few`.
  var keptLimits: [String] = []

  /// Also takes these values, whatever else is left out.
  mutating func include(_ values: [String]) {
    let set = "{\(values.joined(separator: ", "))}"
    (all, few) = ("(\(all) \\cup \(set))", "(\(few) \\cup \(set))")
    if let some { self.some = ("(\(some.set) \\cup \(set))", some.size, some.limit) }
    size += values.count
    fewSize += values.count
  }

  /// Also takes what an earlier argument is, so that two arguments can be one object.
  mutating func repeatArguments(_ places: [Int]) {
    guard !places.isEmpty else { return }
    let set = "{\(places.map { "[argument |-> \($0 + 1)]" }.joined(separator: ", "))}"
    (all, few) = ("(\(all) \\cup \(set))", "(\(few) \\cup \(set))")
    size += places.count
    fewSize += places.count
    repeats = places
  }
}

let silValueModule = #"""
  SilPick(set, n) == LET last == SilTake(set, n) \ SilTake(set, n - 1) IN IF last = {} THEN SilTake(set, 1) ELSE last
  SilOptionals(set) == {SilNone} \cup {[t |-> "some", v |-> silItem] : silItem \in set}
  SilArrays(set, n) == UNION {[1..silN -> set] : silN \in 0..n}
  SilFewArrays(few) == SilArrays(few, 1) \cup {<<silA, silB>> : silA \in SilPick(few, 1), silB \in SilPick(few, 2)}
  SilSmallSets(set) == {{}} \cup {{silItem} : silItem \in set}
  SilMade(set, isReady, type) == IF set = {} /\ isReady THEN Assert(FALSE, "tla-swift can't check this: no value it tries makes a " \o type) ELSE set
  SilFewMade(few, all) == IF few = {} THEN SilTake(all, 3) ELSE few
  SilDicts(keys, values) == UNION {[silKeys -> values] : silKeys \in SUBSET keys}
  SilSmallDicts(keys, values) == UNION {[silKeys -> values] : silKeys \in SilSmallSets(keys)}
  SilFewDicts(keys, values) == [{} -> {}] \cup [keys -> SilPick(values, 2)]
  """#

/// How many values one type, or one call, can have.
private let silTypeLimit = 500
private let silCallLimit = 2500
let silFairLimit = 100
/// How many values of its own type a tree has below it, and how many of them fill the next level.
let silNestedLevels = 3
let silNestedLimit = 20
/// As in tla-ts, a search that makes too many calls starts again on the next rung.
enum SilRung: Int {
  /// Every value that the docs list.
  case all
  /// Arrays of up to two elements, and few numbers inside other values.
  case short
  /// A few samples of each argument that is made of parts.
  case few
  /// Two integers, and fewer calls in all, when async calls overlap.
  case fewCalls

  var next: SilRung? { SilRung(rawValue: rawValue + 1) }
}

let silRungCallLimit = 10000
/// The calls to start in all on the last rung.
let silFewCalls = 4
let silSampleMessage = "the search needs too many calls with these values"
/// How many calls to make when only one argument at a time takes all its values.
private let silTurnLimit = 1000

private func multiply(_ sizes: [Int]) -> Int {
  sizes.reduce(1) { min($0 * $1, 1_000_000) }
}

/// How many collections of up to `length` elements there are.
private func countArrays(_ size: Int, _ length: Int) -> Int {
  (0...length).reduce(0) { $0 + multiply(Array(repeating: size, count: $1)) }
}

/// `length` is the longest array to try.
func silCollectionSamples(
  _ type: String, _ kind: String, _ parts: [SilDomain], length: Int
) -> SilDomain {
  let element = parts[0]
  let needs = parts.reduce(into: Set<String>()) { $0.formUnion($1.needs) }
  let limits = parts.flatMap(\.limits)
  let isComplete = parts.allSatisfy(\.isComplete)
  let texts = parts.map(\.fewText).filter { !$0.isEmpty }.joined(separator: " and ")
  let limit = "\(type) with more than one element only from \(texts)"
  func make(
    _ all: String, _ size: Int, some: String, _ someSize: Int, few: String, _ fewSize: Int,
    isComplete: Bool
  ) -> SilDomain {
    let isWhole = size <= silTypeLimit
    return SilDomain(
      all: isWhole ? all : some, few: few, size: isWhole ? size : someSize, fewSize: fewSize,
      fewText: "\(fewSize) samples of \(type)", some: (some, someSize, limit),
      limits: isWhole ? limits : limits + [limit], needs: needs,
      isComplete: isWhole && isComplete)
  }
  switch kind {
  case "Array":
    return make(
      "SilArrays(\(element.all), \(length))", countArrays(element.size, length),
      some: "(SilArrays(\(element.all), 1) \\cup SilArrays(\(element.few), \(length)))",
      element.size + countArrays(element.fewSize, length), few: "SilFewArrays(\(element.few))",
      element.fewSize + 2, isComplete: false)
  case "Set":
    return make(
      "(SUBSET \(element.all))", multiply(Array(repeating: 2, count: element.size)),
      some: "(SilSmallSets(\(element.all)) \\cup (SUBSET \(element.few)))",
      element.size + (1 << element.fewSize),
      few: "(SilSmallSets(\(element.few)) \\cup {\(element.few)})", element.fewSize + 2,
      isComplete: isComplete)
  default:
    let value = parts[1]
    return make(
      "SilDicts(\(element.all), \(value.all))",
      multiply(Array(repeating: value.size + 1, count: element.size)),
      some:
        "(SilSmallDicts(\(element.all), \(value.all)) \\cup SilDicts(\(element.few), \(value.few)))",
      1 + element.size * value.size
        + multiply(Array(repeating: value.fewSize + 1, count: element.fewSize)),
      few: "SilFewDicts(\(element.few), \(value.few))", 2, isComplete: isComplete)
  }
}

/// The sets that a value or a call takes its parts from.
struct SilSampleChoice {
  /// Variables that the sets use, such as `silAt \in 0..2`.
  var binder = ""
  let sets: [String]
  /// Every value that each part takes at some time.
  let taken: [String]
  let size: Int
  let limits: [String]

  /// `\E` or `\A` for the parts.
  func quantify(_ quantifier: String, _ names: [String]) -> String {
    guard !names.isEmpty else { return "" }
    let choices = zip(names, sets).map { "\($0) \\in \($1)" }.joined(separator: ", ")
    let outer = binder.isEmpty ? "" : "\(quantifier) \(binder) : "
    return "\(outer)\(quantifier) \(choices) : "
  }
}

/// Takes every combination when there are few enough. Otherwise each part in turn takes all its
/// values while the others take a few, so that a bug that one value causes is still found.
func chooseSamples(
  _ parts: [SilDomain], limit: Int = silCallLimit, id: String = "", noun: String = "argument"
) -> SilSampleChoice {
  let known = parts.flatMap(\.limits)
  let total = multiply(parts.map(\.size))
  if total <= limit || parts.allSatisfy(\.isPinned) {
    return SilSampleChoice(
      sets: parts.map(\.all), taken: parts.map(\.all), size: total, limits: known)
  }
  var sets = parts.map(\.all)
  var sizes = parts.map(\.size)
  var limits = known
  let fewSizes = parts.map { $0.isPinned ? $0.size : $0.fewSize }
  let turns = parts.indices.filter { !parts[$0].isPinned && sizes[$0] > fewSizes[$0] }
  let texts = turns.map { parts[$0].fewText }
  let fewText = texts.indices.filter { texts.firstIndex(of: texts[$0]) == $0 }.map { texts[$0] }
    .joined(separator: " and ")
  let at = "silAt\(id)"
  let other = "silOther\(id)"
  let turnLimit = min(limit, silTurnLimit)
  func list(_ make: (Int) -> String) -> [String] {
    parts.indices.map { index in
      if parts[index].isPinned { return parts[index].all }
      guard let turn = turns.firstIndex(of: index) else { return make(index) }
      return "(IF \(at) = \(turn + 1) THEN \(sets[index]) ELSE \(make(index)))"
    }
  }
  let fewTotal = multiply(fewSizes)
  while !turns.isEmpty {
    let pairs = turns.reduce(0) { sum, index in
      var each = fewSizes
      each[index] = sizes[index]
      return sum + multiply(each)
    }
    if pairs <= turnLimit {
      return SilSampleChoice(
        binder: "\(at) \\in 1..\(turns.count)", sets: list { parts[$0].few }, taken: sets,
        size: pairs,
        limits: limits + ["one \(noun) at a time outside \(fewText)"])
    }
    let single = turns.reduce(0) { $0 + sizes[$1] * 3 }
    if single <= turnLimit {
      let hasFew = fewTotal <= turnLimit
      let chosen = list { index in
        let few = parts[index].few
        let pick = "SilPick(\(few), \(other))"
        guard hasFew else { return pick }
        let once = index == turns[0] ? "(IF \(other) = 1 THEN \(few) ELSE {})" : few
        return "(IF \(at) = 0 THEN \(once) ELSE \(pick))"
      }
      return SilSampleChoice(
        binder: "\(at) \\in \(hasFew ? 0 : 1)..\(turns.count), \(other) \\in 1..3", sets: chosen,
        taken: sets, size: single + (hasFew ? fewTotal : 0),
        limits: limits + [
          "one \(noun) at a time outside \(fewText) while the others are 3 samples"
        ])
    }
    let shrinking = turns.filter { index in
      parts[index].some.map { $0.size < sizes[index] } == true
    }
    guard let index = shrinking.max(by: { sizes[$0] < sizes[$1] }), let some = parts[index].some
    else { break }
    (sets[index], sizes[index]) = (some.set, some.size)
    if !limits.contains(some.limit) { limits.append(some.limit) }
  }
  let few = parts.map { $0.isPinned ? $0.all : $0.few }
  if fewTotal <= limit {
    return SilSampleChoice(
      sets: few, taken: few, size: fewTotal,
      limits: known + ["only \(fewText)"])
  }
  return SilSampleChoice(
    binder: "\(other) \\in 1..3",
    sets: parts.map { $0.isPinned ? $0.all : "SilPick(\($0.few), \(other))" }, taken: few,
    size: 3,
    limits: known + ["only 3 combinations of its \(noun)s"])
}

/// The values of a type whose parts are chosen one by one.
func combineSamples(
  _ parts: [SilDomain], id: Int, noun: String, _ build: ([String]) throws -> String
) rethrows -> SilDomain {
  let names = parts.indices.map { "q\(id)_\($0 + 1)" }
  let value = try build(names)
  guard !parts.isEmpty else {
    return SilDomain(
      all: "{\(value)}", few: "{\(value)}", size: 1, fewSize: 1, fewText: "", isComplete: true)
  }
  func collect(_ sets: [String], _ binder: String) -> String {
    let choices = zip(names, sets).map { "\($0) \\in \($1)" }.joined(separator: ", ")
    let set = "{\(value) : \(choices)}"
    return binder.isEmpty ? set : "(UNION {\(set) : \(binder)})"
  }
  let choice = chooseSamples(parts, limit: silTypeLimit, id: "\(id)", noun: "part of \(noun)")
  let needs = parts.reduce(into: Set<String>()) { $0.formUnion($1.needs) }
  let isComplete = choice.limits.isEmpty && parts.allSatisfy(\.isComplete)
  // Values that differ in every part, so their number doesn't grow with the number of parts.
  let few =
    parts.count == 1
    ? collect([parts[0].few], "")
    : collect(parts.map { "SilPick(\($0.few), silAt\(id))" }, "silAt\(id) \\in 1..3")
  let fewSize = parts.count == 1 ? parts[0].fewSize : min(3, multiply(parts.map(\.fewSize)))
  return SilDomain(
    all: collect(choice.sets, choice.binder), few: few, size: choice.size, fewSize: fewSize,
    fewText: "\(fewSize) samples of \(noun)", limits: choice.limits, needs: needs,
    isComplete: isComplete)
}
