/// The structs, enums and classes of a program. A generic one is looked up with its arguments, such
/// as `Queue<Int>.Item`, and then its fields have them too.
struct SilNominals {
  private final class Cache {
    var made: [String: SilNominal] = [:]
  }

  private var known: [String: SilNominal] = [:]
  private var cache = Cache()

  var declared: [(key: String, value: SilNominal)] { known.sorted { $0.key < $1.key } }

  subscript(type: String) -> SilNominal? {
    get {
      if let nominal = known[type] ?? cache.made[type] { return nominal }
      guard let made = bind(type) else { return nil }
      cache.made[type] = made
      return made
    }
    set {
      known[type] = newValue
      cache = Cache()
    }
  }

  private func bind(_ type: String) -> SilNominal? {
    guard type.contains("<") else { return nil }
    var base = ""
    var arguments: [String] = []
    var rest = type[...]
    while !rest.isEmpty {
      base += rest.prefix { $0 != "<" }
      rest = rest.drop { $0 != "<" }
      guard !rest.isEmpty else { break }
      var depth = 0
      var end = rest.startIndex
      for index in rest.indices {
        if rest[index] == "<" { depth += 1 }
        if rest[index] == ">", rest[rest.index(before: index)] != "-" { depth -= 1 }
        end = index
        if depth == 0 { break }
      }
      arguments += silSplit(String(rest[rest.index(after: rest.startIndex)..<end]))
      rest = rest[rest.index(after: end)...]
    }
    // The parameters of the type and of those around it.
    let parts = base.split(separator: ".")
    let generics = parts.indices.flatMap { index in
      known[parts[...index].joined(separator: ".")]?.generics ?? []
    }
    guard let generic = known[base], generics.count == arguments.count else { return nil }
    let names = Dictionary(zip(generics, arguments)) { first, _ in first }
    var made = SilNominal(
      kind: generic.kind, name: type,
      fields: generic.fields.map { ($0.name, silReplaceNames($0.type, names)) },
      cases: generic.cases.map { ($0.name, $0.payload.map { silReplaceNames($0, names) }) })
    made.protectedFields = generic.protectedFields
    made.isForeign = generic.isForeign
    made.layoutRefusal = generic.layoutRefusal
    return made
  }
}

/// Structs of the library whose layout can't change, because programs are compiled against it.
let silLibraryStructs:
  [(name: String, generics: [String], fields: [(name: String, type: String)])] =
    [
      ("Range", ["Bound"], [("lowerBound", "Bound"), ("upperBound", "Bound")]),
      ("ClosedRange", ["Bound"], [("lowerBound", "Bound"), ("upperBound", "Bound")]),
      (
        "IndexingIterator", ["Elements"],
        [("_elements", "Elements"), ("_position", "Elements.Index")]
      ),
      (
        "DefaultIndices", ["Elements"],
        [
          ("_elements", "Elements"), ("_startIndex", "Elements.Index"),
          ("_endIndex", "Elements.Index"),
        ]
      ),
      (
        "Slice", ["Base"],
        [("_startIndex", "Base.Index"), ("_endIndex", "Base.Index"), ("_base", "Base")]
      ),
      (
        "Zip2Sequence", ["Sequence1", "Sequence2"],
        [("_sequence1", "Sequence1"), ("_sequence2", "Sequence2")]
      ),
      (
        "Zip2Sequence.Iterator", [],
        [
          ("_baseStream1", "Sequence1.Iterator"), ("_baseStream2", "Sequence2.Iterator"),
          ("_reachedEnd", "Bool"),
        ]
      ),
      (
        "UnsafeMutableBufferPointer", ["Element"],
        [("_position", "Optional<UnsafeMutablePointer<Element>>"), ("count", "Int")]
      ),
      (
        "UnsafeBufferPointer", ["Element"],
        [("_position", "Optional<UnsafePointer<Element>>"), ("count", "Int")]
      ),
      (
        "UnsafeBufferPointer.Iterator", [],
        [
          ("_position", "Optional<UnsafePointer<Element>>"),
          ("_end", "Optional<UnsafePointer<Element>>"),
        ]
      ),
      (
        "UnsafeMutableRawBufferPointer", [],
        [
          ("_position", "Optional<UnsafeMutableRawPointer>"),
          ("_end", "Optional<UnsafeMutableRawPointer>"),
        ]
      ),
      ("PartialRangeFrom", ["Bound"], [("lowerBound", "Bound")]),
      ("PartialRangeUpTo", ["Bound"], [("upperBound", "Bound")]),
      ("PartialRangeThrough", ["Bound"], [("upperBound", "Bound")]),
      ("Repeated", ["Element"], [("count", "Int"), ("repeatedValue", "Element")]),
      ("EmptyCollection", ["Element"], []),
      ("EmptyCollection.Iterator", [], []),
      ("CollectionOfOne", ["Element"], [("_element", "Element")]),
      ("CollectionOfOne.Iterator", [], [("_elements", "Optional<Element>")]),
      ("LazySequence", ["Base"], [("_base", "Base")]),
      ("Unicode.Scalar", [], [("_value", "UInt32")]),
      ("SystemRandomNumberGenerator", [], []),
      ("EnumeratedSequence", ["Base"], [("_base", "Base")]),
      (
        "EnumeratedSequence.Iterator", [], [("_base", "Base.Iterator"), ("_count", "Int")]
      ),
      ("EnumeratedSequence.Index", [], [("base", "Base.Index"), ("_offset", "Int")]),
      ("ReversedCollection", ["Base"], [("_base", "Base")]),
      ("ReversedCollection.Index", [], [("base", "Base.Index")]),
      (
        "ReversedCollection.Iterator", [],
        [("_base", "Base"), ("_position", "Base.Index")]
      ),
    ]

/// The stored fields of library types that the model may leave out. The last ones are those of a set
/// or dictionary, and of the buffer of a slice.
let silLibraryFields = Set(
  silLibraryStructs.flatMap { $0.fields.map(\.name) }.filter { $0.hasPrefix("_") }
    + ["_variant", "startIndex", "endIndexAndFlags", "subscriptBaseAddress"])

extension SilNominals {
  /// Whether a value of the type can lead to an object. True when that isn't known.
  func canHoldObjects(_ type: String, within: Set<String> = []) -> Bool {
    let type = canonicalType(type)
    if SilTranslator.isScalar(type) || ["String", "Character", "()"].contains(type)
      || within.contains(type)
    {
      return false
    }
    func anyHolds(_ types: [String]) -> Bool {
      types.contains { canHoldObjects($0, within: within.union([type])) }
    }
    if type.hasPrefix("("), type.hasSuffix(")") {
      let parts = silSplit(String(type.dropFirst().dropLast()))
      return anyHolds(
        parts.map { part in
          part.range(of: ": ").map { String(part[$0.upperBound...]) } ?? part
        })
    }
    if ["Array<", "Set<", "Dictionary<", "Optional<", "ArraySlice<", "ContiguousArray<"].contains(
      where: type.hasPrefix), type.hasSuffix(">")
    {
      return anyHolds(silArguments(type))
    }
    guard let nominal = self[type], !nominal.isForeign, nominal.kind != .object else { return true }
    return anyHolds(nominal.fields.map(\.type) + nominal.cases.compactMap(\.payload))
  }
}
