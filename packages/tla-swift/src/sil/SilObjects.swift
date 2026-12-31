/// How many objects of a class code outside makes in one search.
let silObjectLimit = 3

let silObjectModule = #"""
  SilNotReady == [k |-> "skip", r |-> 0, g |-> 0, h |-> 0, new |-> {}]
  SilKnown(place, known, g, h) ==
    IF place > Cardinality(known) THEN SilNotReady
    ELSE LET object == CHOOSE silOne \in known : Cardinality({silOther \in known : silOther <= silOne}) = place
         IN [k |-> "ret", r |-> object, g |-> g, h |-> h, new |-> {}]
  SilRepeated(made, last) == [last EXCEPT !.r = made.r, !.new = {}]
  """#

/// Objects that code outside can read from the state, as sets of their numbers in the heap.
struct SilReadableObjects {
  /// For each class, the places that can hold its objects.
  private(set) var places: [String: [(path: String, set: String, object: String?)]] = [:]
  private let nominals: SilNominals
  private let readable: Set<String>
  private var seen: Set<String> = []

  init(_ module: SilModule, isOffered: (SilFunction) -> Bool) {
    nominals = module.nominals
    readable = Set(
      module.order.compactMap { module.functions[$0] }.filter {
        !$0.isPrivate && $0.name.hasSuffix(".getter") && isOffered($0)
      }.map(\.name))
  }

  /// Adds what a value of `type` leads to. `within` makes a set for each object from one for this
  /// value, such as the union over the elements of an array.
  mutating func add(
    _ type: String, _ value: String, path: String, within: (String) -> String = { $0 },
    isAlways: Bool = true
  ) {
    let type = canonicalType(type)
    if type.hasPrefix("Optional<") {
      add(
        silArguments(type)[0], "\(value).v", path: path,
        within: { within("(IF \(value).t = \"some\" THEN \($0) ELSE {})") }, isAlways: false)
      return
    }
    if type.hasPrefix("Array<") {
      let place = "silAt\(path.filter { $0.isLetter || $0.isNumber })"
      add(
        silArguments(type)[0], "\(value)[\(place)]", path: path,
        within: { within("(UNION {\($0) : \(place) \\in 1..Len(\(value))})") }, isAlways: false)
      return
    }
    guard let nominal = nominals[type], !nominal.isForeign else { return }
    var inside = value
    if nominal.kind == .object {
      places[type, default: []].append((path, within("{\(value)}"), isAlways ? value : nil))
      inside = "H[\(value)]"
    }
    guard seen.insert(type).inserted else { return }
    for field in nominal.fields
    where readable.contains("\(nominal.fieldOwners[field.name] ?? type).\(field.name).getter") {
      let name = path.isEmpty ? field.name : "\(path).\(field.name)"
      add(field.type, "\(inside).\(field.name)", path: name, within: within, isAlways: isAlways)
    }
  }
}

extension SilReadableObjects {
  struct Place {
    let path: String
    let object: String?
    /// The classes that an object there can have, and those that run the method.
    let classes: (running: [String], all: [String])
  }

  /// Where code outside can find an object to call a method on.
  func places(for method: SilFunction, in module: SilModule) -> [Place] {
    places.sorted { $0.key < $1.key }.flatMap { type, found -> [Place] in
      let running = module.receivers(of: method, under: type)
      if running.isEmpty { return [] }
      return found.map {
        Place(path: $0.path, object: $0.object, classes: (running, module.subclasses(type)))
      }
    }
  }
}

/// An init that makes a value for a call.
struct SilRecipe {
  let name: String
  /// The operator that carries out the recipe of each argument, if it needs one.
  let makers: [String?]
  /// The call of the init with these arguments, global variables and heap.
  let call: ([String], String, String) throws -> SilMade

  struct SilMade {
    let text: String
    let value: String
    let isOptional: Bool
    let usesGlobals: Bool
    let usesHeap: Bool
  }
}

/// The operator that carries out recipes for a type and returns the value with the memory after it.
func silRecipeOperator(
  _ name: String, _ recipes: [SilRecipe], isObject: Bool, known: String?, isFull: String?
) throws -> String {
  var text = "\(name)(recipe, g, h) ==\n  "
  if let known {
    text +=
      "IF \"known\" \\in DOMAIN recipe THEN SilKnown(recipe.known, \(known), g, h) ELSE\n  "
  }
  if let isFull { text += "IF \(isFull) THEN SilNotReady ELSE\n  " }
  for recipe in recipes {
    var (globals, heap, new) = ("g", "h", "{}")
    var arguments: [String] = []
    var body = ""
    for (index, maker) in recipe.makers.enumerated() {
      let given = "recipe.of[\(index + 1)]"
      guard let maker else {
        arguments.append(given)
        continue
      }
      let part = "part\(index + 1)"
      body += "LET \(part) == \(maker)(\(given), \(globals), \(heap)) IN\n  "
      body += "IF \(part).k # \"ret\" THEN \(part) ELSE\n  "
      arguments.append("\(part).r")
      (globals, heap) = ("\(part).g", "\(part).h")
      new = new == "{}" ? "\(part).new" : "\(new) \\cup \(part).new"
    }
    let made = try recipe.call(arguments, globals, heap)
    let isMade = "call.k = \"ret\"" + (made.isOptional ? " /\\ \(made.value).t = \"some\"" : "")
    body += "LET call == \(made.text) IN\n  "
    if made.usesGlobals { globals = "call.g" }
    if made.usesHeap { heap = "call.h" }
    let value = made.value + (made.isOptional ? ".v" : "")
    body += "IF ~(\(isMade)) THEN SilNotReady ELSE\n  "
    if isObject { new = "\(new) \\cup {\(value)}" }
    body += "[k |-> \"ret\", r |-> \(value), g |-> \(globals), h |-> \(heap), new |-> \(new)]"
    text += "IF recipe.made = \"\(recipe.name)\" THEN\n  \(body)\n  ELSE "
  }
  return text + "Assert(FALSE, \"tla-swift can't make this value\")"
}

func silOptionalRecipeOperator(_ maker: String) -> (String) -> String {
  { name in
    """
    \(name)(recipe, g, h) ==
      IF recipe.t = "none" THEN [k |-> "ret", r |-> SilNone, g |-> g, h |-> h, new |-> {}] ELSE
      LET part == \(maker)(recipe.v, g, h) IN [part EXCEPT !.r = [t |-> "some", v |-> part.r]]
    """
  }
}

func silExistentialRecipeOperator(
  _ makers: [(tag: String, maker: String)]
) -> (String) -> String {
  { name in
    var text = "\(name)(recipe, g, h) ==\n  "
    for (tag, maker) in makers {
      text +=
        "IF recipe.t = \"\(tag)\" THEN LET part == \(maker)(recipe.v, g, h) IN [part EXCEPT !.r = [t |-> \"\(tag)\", v |-> part.r]] ELSE\n  "
    }
    return text + "[k |-> \"ret\", r |-> recipe, g |-> g, h |-> h, new |-> {}]"
  }
}

/// Carries out the recipes among the arguments of a call, one after the other.
struct SilPreparedCall {
  private(set) var text = ""
  private(set) var arguments: [String]
  private(set) var globals: String
  private(set) var heap: String
  /// The objects that code outside made for this call.
  private(set) var new: [String] = []

  init(_ names: [String], _ sets: [SilDomain], globals: String, heap: String, indent: String) {
    arguments = names
    (self.globals, self.heap) = (globals, heap)
    var last: String?
    for (index, set) in sets.enumerated() {
      guard let maker = set.maker else { continue }
      let (given, made) = (names[index], "new\(index + 1)")
      var call = "\(maker)(\(given), \(self.globals), \(self.heap))"
      if let last, !set.repeats.isEmpty {
        let first = set.repeats.reversed().reduce("") { rest, place in
          rest.isEmpty
            ? "new\(place + 1)"
            : "IF \(given).argument = \(place + 1) THEN new\(place + 1) ELSE \(rest)"
        }
        call =
          "IF \"argument\" \\in DOMAIN \(given) THEN SilRepeated(\(first), \(last)) ELSE \(call)"
      }
      text += "LET \(made) == \(call) IN\(indent)\(made).k = \"ret\" /\\\(indent)"
      arguments[index] = "\(made).r"
      (self.globals, self.heap) = ("\(made).g", "\(made).h")
      new.append("\(made).new")
      last = made
    }
  }

  /// The objects of a class that code outside holds after the call, besides `known`.
  func pool(_ known: String, _ type: String) -> String {
    guard !new.isEmpty else { return known }
    let all = new.count == 1 ? new[0] : "(\(new.joined(separator: " \\cup ")))"
    return "(\(known) \\cup {silNew \\in \(all) : \(heap)[silNew].cls = \"\(type)\"})"
  }
}
