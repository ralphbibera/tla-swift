import Foundation

/// The rule that `@linearizable` checks, named as in tla-ts.
let silOrderRule = "Linearizable"

/// Compares the calls that overlap with every order that runs them one at a time.
struct SilOrder {
  let module: SilModule
  /// What later calls can reach objects through, as a type and a TLA+ value over `silG`.
  let roots: [(type: String, value: String)]
  /// The variables that `silG` has besides the roots.
  let hasGlobals: Bool
  let hasHeap: Bool

  /// The sequence of the objects that a value refers to, or nil when it can't hold any.
  private func references(_ type: String, _ value: String, _ depth: Int = 0) throws -> String? {
    try walk(type, value, depth) {
      "<<\($0)>>"
    } combine: { parts in
      parts.map(\.text).joined(separator: " \\o ")
    } one: { inner, _ in
      inner
    } each: { inner, name, value in
      "SilConcat([\(name) \\in DOMAIN \(value) |-> \(inner)])"
    } none: {
      "<<>>"
    }
  }

  /// The value with `silAt` of each object that it refers to in place of the object.
  private func renamed(_ type: String, _ value: String, _ depth: Int = 0) throws -> String? {
    try walk(type, value, depth) {
      "silAt(\($0))"
    } combine: { parts in
      "[\(value) EXCEPT " + parts.map { "!\($0.path) = \($0.text)" }.joined(separator: ", ") + "]"
    } one: { inner, value in
      "[\(value) EXCEPT !.v = \(inner)]"
    } each: { inner, name, value in
      "[\(name) \\in DOMAIN \(value) |-> \(inner)]"
    } none: {
      value
    }
  }

  private func walk(
    _ type: String, _ value: String, _ depth: Int, object: (String) -> String,
    combine: ([(path: String, text: String)]) -> String, one: (String, String) -> String,
    each: (String, String, String) -> String, none: () -> String
  ) throws -> String? {
    guard module.nominals.canHoldObjects(type) else { return nil }
    let name = canonicalType(type)
    func visit(_ type: String, _ value: String) throws -> String? {
      try walk(
        type, value, depth + 1, object: object, combine: combine, one: one, each: each, none: none)
    }
    func refuse() -> SilError {
      SilError(description: "@linearizable can't compare a \(name) after two orders of the calls")
    }
    guard depth < 8 else { throw refuse() }
    if let nominal = module.nominals[name], nominal.kind == .object { return object(value) }
    if name == "NSLock" { return object(value) }
    if name.hasPrefix("Optional<"), let item = silArguments(name).first {
      return try visit(item, "\(value).v").map {
        "(IF \(value).t = \"some\" THEN \(one($0, value)) ELSE \(none()))"
      }
    }
    if name.hasPrefix("Array<"), let item = silArguments(name).first {
      let index = "silI\(depth)"
      return try visit(item, "\(value)[\(index)]").map { each($0, index, value) }
    }
    if name.hasPrefix("any ") {
      let conforming = Set(
        module.dispatch.methods.filter { $0.key.hasPrefix(name.dropFirst(4) + ".") }
          .flatMap { $0.value.map(\.tag) })
      guard !conforming.isEmpty, !conforming.contains(where: { module.nominals.canHoldObjects($0) })
      else { throw refuse() }
      return nil
    }
    guard let nominal = module.nominals[name], nominal.kind == .structure else { throw refuse() }
    let parts = try nominal.fields.compactMap { field in
      try visit(field.type, "\(value).\(field.name)").map { (path: ".\(field.name)", text: $0) }
    }
    return parts.isEmpty ? nil : combine(parts)
  }

  /// `SilMemory(silG, silH)`: what later calls can see, with objects numbered as they are found.
  func definitions() throws -> String {
    let globals = hasGlobals ? "silG" : "0"
    guard hasHeap else { return "SilMemory(silG, silH) == \(globals)" }
    var reached: [String] = []
    var pending = roots.map(\.type)
    var references: [String] = []
    var renamed: [String] = []
    while let type = pending.popLast() {
      for name in try classes(in: type) where !reached.contains(name) {
        reached.append(name)
        guard let nominal = module.nominals[name] else { continue }
        if nominal.superclass.flatMap({ module.nominals[$0] })?.kind == .object
          || module.nominals.declared.contains(where: { $0.value.superclass == name })
        {
          throw SilError(description: "@linearizable can't compare \(name), which has a subclass")
        }
        pending += nominal.fields.map(\.type)
        let fields = nominal.fields.map { ($0.type, "silObject.\($0.name)", ".\($0.name)") }
        let found = try fields.compactMap { try self.references($0.0, $0.1) }
        let changes = try fields.compactMap { field in
          try self.renamed(field.0, field.1).map { "!\(field.2) = \($0)" }
        }
        if !found.isEmpty {
          references.append("silObject.cls = \"\(name)\" THEN \(found.joined(separator: " \\o "))")
          renamed.append(
            "silObject.cls = \"\(name)\" THEN [silObject EXCEPT \(changes.joined(separator: ", "))]"
          )
        }
      }
    }
    func choose(_ cases: [String], _ other: String) -> String {
      cases.map { "IF \($0) ELSE " }.joined() + other
    }
    let first = try roots.compactMap { try self.references($0.type, $0.value) }
    let values = try roots.map { try self.renamed($0.type, $0.value) ?? $0.value }
    return """
      SilReferences(silObject) == \(choose(references, "<<>>"))
      SilRenamed(silObject, silAt(_)) == \(choose(renamed, "silObject"))
      RECURSIVE SilReach(_, _, _)
      SilReach(silFound, silNext, silH) ==
        IF silNext > Len(silFound) THEN silFound
        ELSE SilReach(SilUnseen(silFound, SilReferences(silH[silFound[silNext]])), silNext + 1, silH)
      SilMemory(silG, silH) ==
        LET found == SilReach(SilUnseen(<<>>, \(first.isEmpty ? "<<>>" : first.joined(separator: " \\o "))), 1, silH)
            silAt(silObject) == CHOOSE silI \\in 1..Len(found) : found[silI] = silObject
        IN <<<<\(values.joined(separator: ", "))>>, TLCEval([silI \\in 1..Len(found) |-> SilRenamed(silH[found[silI]], silAt)])>>
      """
  }

  private func classes(in type: String) throws -> [String] {
    guard module.nominals.canHoldObjects(type) else { return [] }
    let name = canonicalType(type)
    guard let nominal = module.nominals[name] else {
      return try silArguments(name).flatMap(classes)
    }
    return nominal.kind == .object
      ? [name] : try nominal.fields.flatMap { try classes(in: $0.type) }
  }
}

/// The orders that are still possible while calls run. An order has the memory after the calls that
/// it ran, the calls that it didn't run, and the results of calls that haven't returned.
let silOrderModule = #"""
  RECURSIVE SilUnseen(_, _)
  SilUnseen(silFound, silMore) ==
    IF silMore = <<>> THEN silFound
    ELSE SilUnseen(
      IF \E silI \in 1..Len(silFound) : silFound[silI] = Head(silMore) THEN silFound ELSE Append(silFound, Head(silMore)),
      Tail(silMore))
  RECURSIVE SilConcat(_)
  SilConcat(silParts) == IF silParts = <<>> THEN <<>> ELSE Head(silParts) \o SilConcat(Tail(silParts))
  SilNoOrder(silG, silH) == [g |-> silG, h |-> silH, pending |-> {}, gave |-> {}]
  """#

/// The part of the check that runs calls of the program.
func silOrderSteps(starts: [String], tasks: [String], hasChildren: Bool) -> String {
  let isDone =
    hasChildren
    ? "(\\A silI \\in DOMAIN silKids.held : silKids.held[silI].stack = <<>>) /\\ DOMAIN silKids.loose = {}"
    : "TRUE"
  let idle = tasks.map {
    "(\\A silI \\in DOMAIN silTasks.\($0) : silTasks.\($0)[silI].stack = <<>>)"
  }
  let children =
    hasChildren
    ? """
       \\cup (UNION {UNION {SilEnds(LET next == SilRunHeld(silWay, silI, silRun.kids, silRun.g, silRun.h) IN [silRun EXCEPT !.kids = next.kids, !.g = next.g, !.h = next.h]) :
                silWay \\in SilWays(silRun.kids.held[silI].stack, silRun.kids.held[silI].cancel = "yes", silRun.kids.held[silI].avoid, silRun.kids)} :
                silI \\in {silI \\in DOMAIN silRun.kids.held : silRun.kids.held[silI].stack # <<>>}})
       \\cup (UNION {UNION {SilEnds(LET next == SilRunLoose(silWay, silTask, silRun.kids, silRun.g, silRun.h) IN [silRun EXCEPT !.kids = next.kids, !.g = next.g, !.h = next.h]) :
                silWay \\in SilWays(silTask[2], silTask[4], 0, silRun.kids)} : silTask \\in DOMAIN silRun.kids.loose})
       \\cup (UNION {SilEnds([silRun EXCEPT !.kids = SilArrive(@, silI)]) : silI \\in SilLate(silRun.kids)})
    """ : ""
  let run =
    hasChildren
    ? "UNION {SilEnds(SilGoOn(silWay, silRun.stack, silRun.reply, SilActive(silRun.kids, 0, FALSE, 0, 0), silRun.g, silRun.h)) : silWay \\in SilWays(silRun.stack, FALSE, 0, silRun.kids)}"
    : "SilEnds(SilRun(silRun.stack, silRun.reply, Head(silRun.stack).on, silRun.kids, silRun.g, silRun.h))"
  return """
    RECURSIVE SilEnds(_)
    SilAlone(silCall, silG, silH) ==
      \(starts.joined(separator: "\n  "))
      Assert(FALSE, "tla-swift can't run an unknown call alone")

    SilNothingRuns(silKids) == \(isDone)
    SilIsIdle(silTasks, silKids) == \((idle + ["SilNothingRuns(silKids)"]).joined(separator: " /\\ "))

    SilEnds(silRun) ==
      IF silRun.k = "skip" THEN {}
      ELSE IF silRun.stack = <<>> /\\ SilNothingRuns(silRun.kids) THEN {[gave |-> <<silRun.k, silRun.reply>>, g |-> silRun.g, h |-> silRun.h]}
      ELSE LET ends == (IF silRun.stack = <<>> THEN {} ELSE \(run))
              \(children)
      IN IF ends = {} THEN Assert(FALSE, "tla-swift can't compare a call with a run of it alone, because alone it never finishes") ELSE ends

    RECURSIVE SilOrdersWith(_, _, _)
    SilOrdersWith(silOrder, silCall, silGave) ==
      IF <<silCall, silGave>> \\in silOrder.gave THEN {[silOrder EXCEPT !.gave = @ \\ {<<silCall, silGave>>}]}
      ELSE IF silCall \\notin silOrder.pending THEN {}
      ELSE UNION {UNION {SilOrdersWith([g |-> silEnd.g, h |-> silEnd.h, pending |-> silOrder.pending \\ {silNext}, gave |-> silOrder.gave \\cup {<<silNext, silEnd.gave>>}], silCall, silGave) :
        silEnd \\in SilAlone(silNext, silOrder.g, silOrder.h)} : silNext \\in silOrder.pending}

    SilObserve(silStarted, silReturned, silTasks, silKids, silG, silH) ==
      LET opened == {[silOrder EXCEPT !.pending = @ \\cup silStarted] : silOrder \\in SilCalls.orders}
          gave == {silItem[1] : silItem \\in silReturned}
          kept == IF silReturned = {} THEN opened
                  ELSE LET one == CHOOSE silItem \\in silReturned : TRUE
                       IN UNION {SilOrdersWith(silOrder, one[1], one[2]) : silOrder \\in opened}
      IN [running |-> (SilCalls.running \\cup silStarted) \\ gave,
          returned |-> silReturned,
          orders |-> IF ~SilIsIdle(silTasks, silKids) THEN kept
                     ELSE IF \\E silOrder \\in kept : SilMemory(silOrder.g, silOrder.h) = SilMemory(silG, silH)
                     THEN {SilNoOrder(silG, silH)} ELSE {}]
    SilRunning(silName, silSlot) == CHOOSE silCall \\in SilCalls.running : silCall[1] = silName /\\ silCall[2] = silSlot
    SilResult(silCall, silRun) == IF silRun.stack = <<>> THEN {<<silCall, <<silRun.k, silRun.reply>>>>} ELSE {}
    """
}
