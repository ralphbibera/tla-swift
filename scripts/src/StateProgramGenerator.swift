private typealias ProgramBuilder = @Sendable (inout GeneratedProgram) -> Void

/// A Swift program made from `seed` alone, so every run tests the same programs.
func makeStateProgram(id: Int, seed: Int) -> GeneratedProgram {
  var random = SeededRandom(seed: seed)
  let family = random.choice(families)
  var program = GeneratedProgram(id: id)
  program.family = family
  switch family {
  case "frontier":
    let frontier = random.choice(frontiers.map(\.name), weights: frontiers.map(\.weight))
    addFrontier(frontier, to: &program)
  case "traps":
    let trap = random.choice(traps)
    addTraps(&program, trap.name, trap.statement)
  default:
    familyBuilders[family]?(&program)
  }
  while program.sourceLines.count < 20 {
    program.header.insert("// generated \(family) program \(id)", at: 0)
  }
  return program
}

private let families = [
  "enum_associated", "generic_box", "protocol_any", "extension_computed", "loops_control",
  "set_dict_iter", "nested_struct", "closure_defer", "frontier", "traps",
]

private let familyBuilders: [String: ProgramBuilder] = [
  "enum_associated": addEnumAssociated,
  "generic_box": addGenericBox,
  "protocol_any": addProtocolAny,
  "extension_computed": addExtensionComputed,
  "loops_control": addLoopsControl,
  "set_dict_iter": addSetDictIter,
  "nested_struct": addNestedStruct,
  "closure_defer": addClosureDefer,
]

private let traps = [
  (name: "index", statement: "let v = xs[5]; count = v"),
  (name: "force", statement: "let v = emptyValue!; count = v"),
  (name: "removeFirst", statement: "emptyList.removeFirst(); count = 1"),
  (
    name: "int8",
    statement: "var small: Int8 = 120; small += Int8(n + 20); count = Int(small)"
  ),
  (name: "divide", statement: "let q = 10 / (n - n); count = q"),
  (name: "dictforce", statement: #"let v = table["missing"]!; count = v"#),
  (name: "precondition", statement: "precondition(n > 10); count += 1"),
]

private let frontiers: [(name: String, weight: Double, add: ProgramBuilder)] = [
  ("dict_default", 1, addDictDefault),
  ("break_loop", 1, addBreakLoop),
  ("continue_loop", 1, addContinueLoop),
  ("while_loop", 1, addWhileLoop),
  ("repeat_while", 1, addRepeatWhile),
  ("labeled_loop", 1, addLabeledLoop),
  ("long_while", 1, addLongWhile),
  ("long_while_step", 1, addLongWhileStep),
  ("nested_while", 1, addNestedWhile),
  ("never_ending_while", 0.15, addNeverEndingWhile),
  ("defer_stmt", 1, addDeferStmt),
  ("extension_computed", 8, addFrontierExtension),
  ("enumerated_loop", 1, addEnumeratedLoop),
  ("optional_chaining", 1, addOptionalChaining),
  ("set_iteration", 1, addSetIteration),
  ("dict_iteration", 1, addDictIteration),
  ("array_insert", 1, addArrayInsert),
  ("first_index", 1, addFirstIndex),
  ("struct_methods", 8, addStructMethods),
  ("extension_computed", 1, addFrontierExtension),
  ("generic_inferred", 8, addGenericInferred),
  ("nested_optional_chain", 8, addNestedOptionalChain),
  ("optional_if_var", 8, addOptionalIfVar),
  ("force_unwrap_field", 8, addForceUnwrapField),
  ("field_subscript_assign", 8, addFieldSubscriptAssign),
  ("nested_type_qualify", 8, addNestedTypeQualify),
]

private func addFrontier(_ name: String, to program: inout GeneratedProgram) {
  program.variables = [
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
    GeneratedVariable(name: "xs", type: "[Int]", initial: "[1, 2]"),
    GeneratedVariable(name: "buckets", type: "[String: Int]", initial: #"["": 0, "a": 0, "b": 0]"#),
    GeneratedVariable(name: "maybe", type: "Int?", initial: "nil"),
  ]
  program.features = ["loops", "optional if let", "guard", name]
  frontiers.first { $0.name == name }?.add(&program)
  let bound = ["long_while", "long_while_step", "nested_while"].contains(name) ? 200 : 10
  program.invariants = [
    GeneratedInvariant(name: "countBounded", expression: "count >= 0 && count <= \(bound)")
  ]
}

private func addTraps(_ program: inout GeneratedProgram, _ trapKind: String, _ statement: String) {
  let id = program.id
  let cell = "Cell\(id)"
  program.features = ["loops", "optional if let", "dictionary access", trapKind]
  program.header = ["struct \(cell) {", "  var value: Int", "  var note: String", "}"]
  program.variables = [
    GeneratedVariable(name: "xs", type: "[Int]", initial: "[1, 2]"),
    GeneratedVariable(name: "maybe", type: "Int?", initial: "nil"),
    GeneratedVariable(name: "table", type: "[String: Int]", initial: #"["": 0, "a": 1, "b": 0]"#),
    GeneratedVariable(name: "cell", type: cell, initial: #"\#(cell)(value: 0, note: "x")"#),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
    GeneratedVariable(name: "emptyList", type: "[Int]", initial: "[]"),
    GeneratedVariable(name: "emptyValue", type: "Int?", initial: "nil"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "prepare", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 || count >= 2 { return }", "for i in 0..<2 {", "  if i != n { count += i }", "}",
        "if let v = maybe { count = v } else { maybe = n }", #"count += table["a"]!"#,
        "cell.value = count",
      ]),
    GeneratedFunction(
      name: "trap", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: ["if n < 0 { return }", statement]),
  ]
  program.invariants = [
    GeneratedInvariant(name: "countBounded", expression: "count >= 0 && count <= 4"),
    GeneratedInvariant(name: "xsBounded", expression: "xs.count <= 2"),
  ]
}

private func addEnumAssociated(_ program: inout GeneratedProgram) {
  let id = program.id
  let phase = "Phase\(id)"
  let job = "Job\(id)"
  program.features = [
    "enum associated values", "if case let", "switch", "for loop", "optional if let", "arrays",
  ]
  program.header = [
    "enum \(phase) {", "  case idle", "  case retrying(attempts: Int)", "  case done(String)", "}",
    "struct \(job) {", "  var name: String", "  var attempts: Int", "}",
  ]
  program.variables = [
    GeneratedVariable(name: "phase", type: phase, initial: ".idle"),
    GeneratedVariable(name: "attempts", type: "Int", initial: "0"),
    GeneratedVariable(name: "label", type: "String", initial: #""none""#),
    GeneratedVariable(name: "jobs", type: "[\(job)]", initial: "[]"),
    GeneratedVariable(name: "maybe", type: "Int?", initial: "nil"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "start",
      body: [
        "if case .idle = phase { phase = .retrying(attempts: 0); attempts = 0 }",
        "if case let .retrying(n) = phase { attempts = n }",
        "maybe = attempts > 0 ? attempts : nil",
      ]),
    GeneratedFunction(
      name: "retry", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 { return }", "switch phase {", "case .idle:",
        "  phase = .retrying(attempts: 1); attempts = 1", "case .retrying(let current):",
        #"  if current < 2 { phase = .retrying(attempts: current + 1); attempts += 1 } else { phase = .done("ok") }"#,
        "case .done(let s):", "  label = s", "}", "if let v = maybe { if v > 2 { maybe = nil } }",
      ]),
    GeneratedFunction(
      name: "finish", parameters: [GeneratedParameter(name: "s", type: "String")],
      body: ["phase = .done(s)", "label = s", #"if label != "ok" { label = "ok" }"#]),
    GeneratedFunction(
      name: "scan", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 || jobs.count >= 2 { return }", "for i in 0..<2 {",
        "  if attempts < 3 { jobs.append(\(job)(name: label, attempts: i)) }", "}",
      ]),
  ]
  program.invariants = [
    GeneratedInvariant(name: "attemptsBounded", expression: "attempts >= 0 && attempts <= 3"),
    GeneratedInvariant(name: "labelKnown", expression: #"label == "none" || label == "ok""#),
    GeneratedInvariant(name: "jobsBounded", expression: "jobs.count <= 2"),
  ]
}

private func addGenericBox(_ program: inout GeneratedProgram) {
  let id = program.id
  let box = "Box\(id)"
  let pair = "Pair\(id)"
  program.features = [
    "generic structs", "two concrete generic types", "default arguments", "guard", "arrays",
  ]
  program.header = [
    "struct \(box)<T> {", "  var value: T", "}", "struct \(pair)<A, B> {", "  var first: A",
    "  var second: B", "}",
  ]
  program.variables = [
    GeneratedVariable(name: "box", type: "\(box)<Int>", initial: "\(box)<Int>(value: 0)"),
    GeneratedVariable(
      name: "text", type: "\(box)<String>", initial: #"\#(box)<String>(value: "a")"#),
    GeneratedVariable(
      name: "pair", type: "\(pair)<Int, String>",
      initial: #"\#(pair)<Int, String>(first: 0, second: "a")"#),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "addScore", parameters: [GeneratedParameter(name: "value", type: "Int", initial: "1")],
      result: "Int", isPrivate: true, body: ["return value + 1"]),
    GeneratedFunction(
      name: "bump", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if box.value >= 2 || n <= 0 { return }", "box.value += addScore()", "count = box.value",
      ]),
    GeneratedFunction(
      name: "rename", parameters: [GeneratedParameter(name: "s", type: "String")],
      body: ["text.value = s", "pair.second = s", "if pair.first < 2 { pair.first += 1 }"]),
    GeneratedFunction(
      name: "advance",
      body: [
        "guard count < 3 else { return }", "let a: \(box)<Int> = box",
        "let b: \(box)<Int> = \(box)<Int>(value: a.value)", "box = \(box)<Int>(value: b.value + 1)",
        "count += 1",
      ]),
  ]
  program.invariants = [
    GeneratedInvariant(name: "boxBounded", expression: "box.value >= 0 && box.value <= 4"),
    GeneratedInvariant(name: "countBounded", expression: "count >= 0 && count <= 3"),
    GeneratedInvariant(
      name: "textKnown",
      expression: #"pair.second == "" || pair.second == "a" || pair.second == "b""#),
  ]
}

private func addProtocolAny(_ program: inout GeneratedProgram) {
  let id = program.id
  let proto = "Counted\(id)"
  let counter = "Counter\(id)"
  let beta = "Beta\(id)"
  program.features = [
    "protocols", "any Protocol", "class conformance", "helper with existential", "if let", "guard",
  ]
  program.header = [
    "protocol \(proto) {", "  var score: Int { get }", "  func bump()", "  func label() -> String",
    "}", "final class \(counter): \(proto) {", "  var score: Int = 0",
    "  func bump() { if self.score < 2 { self.score += 1 } }",
    #"  func label() -> String { return "counter" }"#, "}", "final class \(beta): \(proto) {",
    "  var score: Int = 0", "  func bump() { if self.score < 1 { self.score += 1 } }",
    #"  func label() -> String { return "beta" }"#, "}",
  ]
  program.variables = [
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
    GeneratedVariable(name: "flag", type: "Bool", initial: "false"),
    GeneratedVariable(name: "maybe", type: "Int?", initial: "nil"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "describe", parameters: [GeneratedParameter(name: "item", type: "any \(proto)")],
      result: "String", isPrivate: true, body: ["return item.label()"]),
    GeneratedFunction(
      name: "promote", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if count >= 2 || n < 0 { return }", "let c = \(counter)()", "c.bump()", "count = c.score",
        "let s = describe(\(beta)())", #"if s == "beta" { flag = true } else { flag = false }"#,
        "maybe = n > 0 ? n : nil",
      ]),
    GeneratedFunction(
      name: "inspect",
      body: [
        "if count > 0 { count -= 1 }", "if let v = maybe { if v < count { count = v } }",
        "let c = \(counter)()", "if c.score < 2 { c.bump() }",
        #"if c.label() == "counter" { flag = !flag }"#,
      ]),
  ]
  program.invariants = [
    GeneratedInvariant(name: "countBounded", expression: "count >= 0 && count <= 2"),
    GeneratedInvariant(name: "flagBounded", expression: "flag || !flag"),
  ]
}

private func addExtensionComputed(_ program: inout GeneratedProgram) {
  let id = program.id
  let wallet = "Wallet\(id)"
  program.features = [
    "structs", "computed properties", "mutating method", "inout", "default arguments",
    "closures to helpers", "optional if let",
  ]
  program.header = [
    "struct \(wallet) {", "  var coins: Int", "  var history: [Int]",
    "  var doubled: Int { return self.coins * 2 }", "}",
  ]
  program.variables = [
    GeneratedVariable(name: "wallet", type: wallet, initial: "\(wallet)(coins: 0, history: [])"),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
    GeneratedVariable(name: "maybe", type: "Int?", initial: "nil"),
    GeneratedVariable(name: "flag", type: "Bool", initial: "false"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "credit",
      parameters: [
        GeneratedParameter(name: "value", type: "inout Int"),
        GeneratedParameter(name: "delta", type: "Int", initial: "1"),
      ], isPrivate: true, body: ["value += delta"]),
    GeneratedFunction(
      name: "twice",
      parameters: [
        GeneratedParameter(name: "transform", type: "(Int) -> Int"),
        GeneratedParameter(name: "value", type: "Int"),
      ], result: "Int", isPrivate: true,
      body: ["let first: Int = transform(value)", "return transform(first)"]),
    GeneratedFunction(
      name: "earn", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if wallet.coins >= 2 || n <= 0 { return }", "wallet.coins += n",
        "wallet.history.append(n)", "count = wallet.doubled", "if count > 6 { count = 6 }",
      ]),
    GeneratedFunction(
      name: "score", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "guard count < 4 else { return }", "var coins = wallet.coins", "credit(&coins)",
        "wallet.coins = coins", "count = twice({ $0 + n }, coins)", "if count > 6 { count = 6 }",
      ]),
    GeneratedFunction(
      name: "optionalStep",
      body: [
        "if let v = maybe { if v > 0 { wallet.coins = v } } else { maybe = 1 }",
        "count = wallet.doubled", "flag = count > 2",
      ]),
  ]
  program.invariants = [
    GeneratedInvariant(name: "coinsBounded", expression: "wallet.coins >= 0 && wallet.coins <= 4"),
    GeneratedInvariant(name: "countBounded", expression: "count >= 0 && count <= 6"),
  ]
}

private func addLoopsControl(_ program: inout GeneratedProgram) {
  program.features = [
    "array iteration", "runtime range", "stride", "enumerated", "closures", "guard", "optionals",
  ]
  program.variables = [
    GeneratedVariable(name: "xs", type: "[Int]", initial: "[1, 0]"),
    GeneratedVariable(name: "total", type: "Int", initial: "0"),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
    GeneratedVariable(name: "flag", type: "Bool", initial: "false"),
    GeneratedVariable(name: "maybe", type: "Int?", initial: "nil"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "run", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 || total >= 4 { return }", "for value in xs {",
        "  if value >= 0 { total += value }", "  if total > 5 { total = 5 }", "}",
        "for i in 0..<n {", "  if i <= 2 { count += i }", "}", "for i in xs.indices {",
        "  if i <= 1 { count += xs[i] }", "}",
        "for i in stride(from: 0, to: 4, by: 2) { count += i }", "flag = total >= 2",
        "maybe = flag ? total : nil",
      ]),
    GeneratedFunction(
      name: "add", parameters: [GeneratedParameter(name: "v", type: "Int")],
      body: [
        "if xs.count >= 3 || v < 0 { return }", "xs.append(v)", "total = xs.reduce(0) { $0 + $1 }",
        "if total > 5 { total = 5 }",
      ]),
    GeneratedFunction(
      name: "reset",
      body: [
        "guard let v = maybe else { return }",
        "if total >= 4 || v < 0 { xs = [0]; total = 0; count = 0; flag = false; maybe = nil }",
      ]),
  ]
  program.invariants = [
    GeneratedInvariant(name: "totalBounded", expression: "total >= 0 && total <= 5"),
    GeneratedInvariant(name: "countBounded", expression: "count >= 0 && count <= 12"),
    GeneratedInvariant(name: "xsBounded", expression: "xs.count <= 3"),
  ]
}

private func addSetDictIter(_ program: inout GeneratedProgram) {
  program.features = [
    "Set insert", "Dictionary subscripting", "dictionary count", "removeFirst", "insert",
    "firstIndex", "if let", "arrays",
  ]
  program.variables = [
    GeneratedVariable(name: "flags", type: "Set<Int>", initial: "[0]"),
    GeneratedVariable(name: "buckets", type: "[String: Int]", initial: #"["": 0, "a": 0, "b": 0]"#),
    GeneratedVariable(name: "xs", type: "[Int]", initial: "[0]"),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "put",
      parameters: [
        GeneratedParameter(name: "key", type: "String"),
        GeneratedParameter(name: "value", type: "Int"),
      ],
      body: [
        "if count > 6 { return }", "buckets[key] = buckets[key]! + 1",
        "if value > 0 { buckets[key] = value }", "flags.insert(value)",
        "count = buckets.count + flags.count",
      ]),
    GeneratedFunction(
      name: "sweep",
      body: [
        "if count > 6 { return }", "if flags.contains(0) { count = flags.count }",
        #"if buckets["a"]! > 2 { count = buckets.count }"#,
      ]),
    GeneratedFunction(
      name: "mutate", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if xs.isEmpty || count > 6 { return }", "xs.removeFirst()", "if n >= 0 { xs.append(n) }",
        "if xs.count > 0 { if xs[0] == n { count = 0 } else { count = -1 } }",
      ]),
  ]
  program.invariants = [
    GeneratedInvariant(name: "flagsBounded", expression: "flags.count <= 4"),
    GeneratedInvariant(name: "bucketsBounded", expression: "buckets.count <= 4"),
    GeneratedInvariant(name: "countBounded", expression: "count >= -1 && count <= 6"),
  ]
}

private func addNestedStruct(_ program: inout GeneratedProgram) {
  let id = program.id
  let book = "Book\(id)"
  program.features = [
    "nested struct arrays in dictionaries", "dictionary subscripting", "if let", "guard let",
    "optional chaining", "nil coalescing", "optionals",
  ]
  program.header = ["struct \(book) {", "  var title: String", "  var pages: Int", "}"]
  program.variables = [
    GeneratedVariable(
      name: "libraries", type: "[String: [\(book)]]",
      initial: #"["": [], "a": [\#(book)(title: "a", pages: 1)], "b": []]"#),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
    GeneratedVariable(name: "target", type: "String", initial: #""a""#),
    GeneratedVariable(name: "maybe", type: "\(book)?", initial: #"\#(book)(title: "x", pages: 0)"#),
  ]
  program.functions = [
    GeneratedFunction(
      name: "add",
      parameters: [
        GeneratedParameter(name: "key", type: "String"),
        GeneratedParameter(name: "pages", type: "Int"),
      ],
      body: [
        #"if count >= 3 || key != "a" { return }"#, "let fresh = \(book)(title: key, pages: pages)",
        "libraries[key] = [fresh]", "count += 1",
      ]),
    GeneratedFunction(
      name: "read", parameters: [GeneratedParameter(name: "key", type: "String")],
      body: [
        #"if key != "a" { return }"#, "var books: [\(book)] = libraries[key]!",
        "if books.count > 0 {", "  let first = books[0]", "  maybe = first",
        "  if first.pages < 0 { count = 0 } else { count = first.pages }", "} else {",
        "  maybe = nil", "}",
      ]),
    GeneratedFunction(
      name: "paginate",
      body: [
        "guard let book = maybe else { return }",
        "if book.pages < 2 { maybe = \(book)(title: book.title, pages: book.pages + 1); count += 1 }",
        "if count > 3 { count = 3 }",
      ]),
    GeneratedFunction(
      name: "chain", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "var p = 0", "if let book = maybe { p = book.pages }", "if p > 2 || n < 0 { maybe = nil }",
        #"if n > 0 { target = "b" } else { target = "a" }"#,
      ]),
  ]
  program.invariants = [
    GeneratedInvariant(name: "countBounded", expression: "count >= 0 && count <= 3"),
    GeneratedInvariant(name: "targetKnown", expression: #"target == "a" || target == "b""#),
  ]
}

private func addClosureDefer(_ program: inout GeneratedProgram) {
  let id = program.id
  let marker = "Marker\(id)"
  program.features = [
    "closures to own helpers", "inout", "default arguments", "computed property", "optional if let",
    "guard",
  ]
  program.header = [
    "struct \(marker) {", "  var value: Int", "  var doubled: Int { return self.value * 2 }", "}",
  ]
  program.variables = [
    GeneratedVariable(name: "marker", type: marker, initial: "\(marker)(value: 0)"),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
    GeneratedVariable(name: "flag", type: "Bool", initial: "false"),
    GeneratedVariable(name: "maybe", type: "Int?", initial: "nil"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "applyTwice",
      parameters: [
        GeneratedParameter(name: "transform", type: "(Int) -> Int"),
        GeneratedParameter(name: "value", type: "Int"),
      ], result: "Int", isPrivate: true,
      body: ["let first: Int = transform(value)", "return transform(first)"]),
    GeneratedFunction(
      name: "increment",
      parameters: [
        GeneratedParameter(name: "value", type: "inout Int"),
        GeneratedParameter(name: "by", type: "Int", initial: "1"),
      ], isPrivate: true, body: ["value += by"]),
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 || count >= 4 { return }", "var local = count", "increment(&local)",
        "count = applyTwice({ $0 + n }, local)", "if count > 4 { count = 4 }",
        "maybe = count > 0 ? count : nil",
      ]),
    GeneratedFunction(
      name: "mark",
      body: [
        "guard let v = maybe else { return }", "marker.value = v > 2 ? 2 : v",
        "flag = marker.doubled > 2",
      ]),
  ]
  program.invariants = [
    GeneratedInvariant(name: "countBounded", expression: "count >= 0 && count <= 4"),
    GeneratedInvariant(name: "markerBounded", expression: "marker.value >= 0 && marker.value <= 2"),
  ]
}

private func addDictDefault(_ program: inout GeneratedProgram) {
  let body = [
    "if count > 4 { return }", #"buckets["a", default: 0] += n"#,
    "if let v = maybe { count = v } else { maybe = n }", "count = buckets.count + count",
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addBreakLoop(_ program: inout GeneratedProgram) {
  let body = [
    "if n <= 0 || count > 4 { return }", "for value in xs {", "  if value > n { break }",
    "  count += value", "}", "if let v = maybe { count += v } else { maybe = n }",
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addContinueLoop(_ program: inout GeneratedProgram) {
  let body = [
    "if n <= 0 || count > 4 { return }", "for value in xs {", "  if value < n { continue }",
    "  count += value", "}", "if let v = maybe { count += v } else { maybe = n }",
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addEnumeratedLoop(_ program: inout GeneratedProgram) {
  let body = [
    "if n <= 0 || count > 4 { return }", "for (idx, value) in xs.enumerated() {",
    "  if idx <= 1 { count += value + n }", "}",
    "if let v = maybe { count += v } else { maybe = n }",
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addFirstIndex(_ program: inout GeneratedProgram) {
  let body = [
    "if n <= 0 || count > 4 { return }",
    "if let idx = xs.firstIndex(of: n) { count = idx } else { count = 0 }",
    "if let v = maybe { count += v } else { maybe = n }",
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addArrayInsert(_ program: inout GeneratedProgram) {
  let body = [
    "if n <= 0 || count > 4 { return }", "if xs.count >= 3 { return }", "xs.insert(n, at: 0)",
    "if let v = maybe { count += v } else { maybe = n }", "count += xs.count",
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addSetIteration(_ program: inout GeneratedProgram) {
  let body = [
    "if n <= 0 || count > 4 { return }", "var sum = 0", "for f in flags { if f > 0 { sum += f } }",
    "count = sum > 6 ? 6 : sum", "if let v = maybe { count += v } else { maybe = n }",
  ]
  program.variables = [
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
    GeneratedVariable(name: "flags", type: "Set<Int>", initial: "[0]"),
    GeneratedVariable(name: "maybe", type: "Int?", initial: "nil"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addDictIteration(_ program: inout GeneratedProgram) {
  let body = [
    "if n <= 0 || count > 4 { return }", "var sum = 0",
    #"for (k, v) in buckets { if k != "" { sum += v } }"#, "count = sum > 6 ? 6 : sum",
    "if let v = maybe { count += v } else { maybe = n }",
  ]
  program.variables = [
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
    GeneratedVariable(name: "buckets", type: "[String: Int]", initial: #"["a": 1, "b": 2]"#),
    GeneratedVariable(name: "maybe", type: "Int?", initial: "nil"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addOptionalChaining(_ program: inout GeneratedProgram) {
  let id = program.id
  let book = "Book\(id)"
  program.header = ["struct \(book) {", "  var pages: Int", "}"]
  program.variables = [
    GeneratedVariable(name: "book", type: "\(book)?", initial: "\(book)(pages: 1)"),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
    GeneratedVariable(name: "maybe", type: "Int?", initial: "nil"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "guard n > 0 else { return }", "let p = book?.pages ?? 0",
        "if let v = maybe { count = v + p } else { maybe = n; count = p }",
      ])
  ]
}

private func addWhileLoop(_ program: inout GeneratedProgram) {
  let body = [
    "if n <= 0 || count > 4 { return }", "var i = 0", "while i < n {", "  i += 1", "  count += i",
    "}", "if let v = maybe { count += v } else { maybe = n }",
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addRepeatWhile(_ program: inout GeneratedProgram) {
  let body = [
    "if n <= 0 || count > 4 { return }", "var i = 0", "repeat {", "  i += 1", "  count += i",
    "} while i < n", "if let v = maybe { count += v } else { maybe = n }",
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addLabeledLoop(_ program: inout GeneratedProgram) {
  let body = [
    "if n <= 0 || count > 4 { return }", "outer: for a in 1...2 {", "  for b in 1...2 {",
    "    if a + b > n { break outer }", "    count += a", "  }", "}",
    "if let v = maybe { count += v } else { maybe = n }",
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addLongWhile(_ program: inout GeneratedProgram) {
  let body = ["if count != 0 { return }", "var i = 0", "while i < 150 { i += 1 }", "count = i"]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addLongWhileStep(_ program: inout GeneratedProgram) {
  let body = ["if count != 0 { return }", "var i = 0", "while i < 90 { i += 3 }", "count = i"]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addNestedWhile(_ program: inout GeneratedProgram) {
  let body = [
    "if count != 0 { return }", "var i = 0", "var total = 0", "while i < 90 {", "  var j = 0",
    "  while j < 2 {", "    j += 1", "    total += 1", "  }", "  i += 1", "}", "count = total",
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addStructMethods(_ program: inout GeneratedProgram) {
  let id = program.id
  let meter = "Meter\(id)"
  program.header = [
    "struct \(meter) {", "  var value: Int", "  var doubled: Int { return value * 2 }",
    "  mutating func bump() { if value < 2 { value += 1 } }",
    "  func score() -> Int { return value + 1 }", "}",
  ]
  program.variables = [
    GeneratedVariable(name: "meter", type: meter, initial: "\(meter)(value: 0)"),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 || count > 8 { return }", "meter.bump()",
        "count = meter.score() + meter.doubled",
      ])
  ]
}

private func addFrontierExtension(_ program: inout GeneratedProgram) {
  let id = program.id
  let meter = "Meter\(id)"
  program.header = [
    "struct \(meter) {", "  var value: Int", "}", "extension \(meter) {",
    "  var doubled: Int { return value * 2 }",
    "  mutating func bump() { if value < 2 { value += 1 } }", "}",
  ]
  program.variables = [
    GeneratedVariable(name: "meter", type: meter, initial: "\(meter)(value: 0)"),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: ["if n <= 0 || count > 8 { return }", "meter.bump()", "count = meter.doubled"])
  ]
}

private func addGenericInferred(_ program: inout GeneratedProgram) {
  let id = program.id
  let box = "Box\(id)"
  program.header = ["struct \(box)<T> {", "  var value: T", "}"]
  program.variables = [
    GeneratedVariable(name: "box", type: "\(box)<Int>", initial: "\(box)(value: 0)"),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 || count > 4 { return }", "if box.value < 2 { box.value += 1 }",
        "count = box.value",
      ])
  ]
}

private func addNestedOptionalChain(_ program: inout GeneratedProgram) {
  let id = program.id
  let city = "City\(id)"
  let address = "Address\(id)"
  let user = "User\(id)"
  program.header = [
    "struct \(city) {", "  var zip: Int?", "}", "struct \(address) {", "  var city: \(city)?", "}",
    "struct \(user) {", "  var address: \(address)?", "}",
  ]
  program.variables = [
    GeneratedVariable(name: "user", type: user, initial: "\(user)(address: nil)"),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "save", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 || count > 4 { return }", "user.address = \(address)(city: \(city)(zip: n))",
      ]),
    GeneratedFunction(
      name: "read", body: ["if let z = user.address?.city?.zip { count = z } else { count = 0 }"]),
  ]
}

private func addOptionalIfVar(_ program: inout GeneratedProgram) {
  let id = program.id
  let bucket = "Bucket\(id)"
  program.header = ["struct \(bucket) {", "  var values: [Int]", "}"]
  program.variables = [
    GeneratedVariable(
      name: "buckets", type: "[String: \(bucket)]", initial: #"["x": \#(bucket)(values: [])]"#),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 || count > 4 { return }", #"if var b = buckets["x"] {"#,
        "  if b.values.count < 2 {", "    b.values.append(n)", #"    buckets["x"] = b"#,
        "    count = b.values.count", "  }", "}",
      ])
  ]
}

private func addForceUnwrapField(_ program: inout GeneratedProgram) {
  let id = program.id
  let item = "Item\(id)"
  let cart = "Cart\(id)"
  program.header = [
    "struct \(item) {", "  var count: Int", "}", "struct \(cart) {", "  var item: \(item)?", "}",
  ]
  program.variables = [
    GeneratedVariable(name: "cart", type: cart, initial: "\(cart)(item: \(item)(count: 0))"),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 || count > 4 { return }", "if cart.item!.count < 2 { cart.item!.count += 1 }",
        "count = cart.item!.count",
      ])
  ]
}

private func addFieldSubscriptAssign(_ program: inout GeneratedProgram) {
  let id = program.id
  let record = "Record\(id)"
  let registry = "Registry\(id)"
  program.header = [
    "struct \(record) {", "  var value: Int", "}", "struct \(registry) {",
    "  var records: [String: \(record)]", "}",
  ]
  program.variables = [
    GeneratedVariable(
      name: "registry", type: registry,
      initial: #"\#(registry)(records: ["a": \#(record)(value: 0)])"#),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 || count > 4 { return }", #"if var r = registry.records["a"] {"#,
        "  if r.value < 2 {", "    r.value += 1", #"    registry.records["a"] = r"#,
        "    count = r.value", "  }", "}",
      ])
  ]
}

private func addNestedTypeQualify(_ program: inout GeneratedProgram) {
  let id = program.id
  let outer = "Outer\(id)"
  program.header = [
    "struct \(outer) {", "  struct Inner { var x: Int }", "  var stats: Inner", "}",
  ]
  program.variables = [
    GeneratedVariable(name: "outer", type: outer, initial: "\(outer)(stats: \(outer).Inner(x: 0))"),
    GeneratedVariable(name: "count", type: "Int", initial: "0"),
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")],
      body: [
        "if n <= 0 || count > 4 { return }", "if outer.stats.x < 2 { outer.stats.x += 1 }",
        "count = outer.stats.x",
      ])
  ]
}

private func addNeverEndingWhile(_ program: inout GeneratedProgram) {
  program.variables = [GeneratedVariable(name: "count", type: "Int", initial: "0")]
  let body = ["while count >= 0 { count = 0 }"]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}

private func addDeferStmt(_ program: inout GeneratedProgram) {
  let body = [
    "guard n > 0 else { return }", "if n > 2 { return }", "defer { count += 1 }",
    "if let v = maybe { count += v } else { maybe = n }",
  ]
  program.functions = [
    GeneratedFunction(
      name: "step", parameters: [GeneratedParameter(name: "n", type: "Int")], body: body)
  ]
}
