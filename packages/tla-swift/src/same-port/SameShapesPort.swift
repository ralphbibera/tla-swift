/// tla-ts src/typescript/same/shapes.ts
import Foundation

// Minimal placeholders for typescript/same/values.ts and typescript/same/machine.ts
enum SamePortPrimitiveKind: String {
  case boolean
  case number
  case string
}

final class SamePortScope {}

enum SamePortItem {
  case undefined
  case null
  case uninitialized
  case primitive(SamePortPrimitiveKind, SamePortTerm)
  case reference(Int)
  case function(AnyObject, SamePortScope)
  case builtin(String)

  var kindName: String {
    switch self {
    case .undefined: return "undefined"
    case .null: return "null"
    case .uninitialized: return "uninitialized"
    case .primitive(let kind, _): return kind.rawValue
    case .reference: return "reference"
    case .function: return "function"
    case .builtin: return "builtin"
    }
  }
}

struct SamePortCase {
  let guardTerm: SamePortTerm
  let item: SamePortItem
}

typealias SamePortValue = [SamePortCase]

struct SamePortProperty {
  let key: String
  let present: SamePortTerm
  let value: SamePortValue
}

struct SamePortGuardedValue {
  let guardTerm: SamePortTerm
  let value: SamePortValue
}

enum SamePortPart {
  case element(guardTerm: SamePortTerm, value: SamePortValue)
  case stream(path: String, elements: [SamePortGuardedValue])
  case hidden(reason: String)
}

struct SamePortOrigin {
  let path: String
  let source: Int
  let index: SamePortTerm?
}

enum SamePortContent {
  case record([SamePortProperty])
  case array([SamePortPart])
  case error(name: String, message: SamePortValue)
}

final class SamePortHeapObject: Hashable {
  let origin: SamePortOrigin?
  let loopPath: String?
  let standsFor: Int?
  let content: SamePortContent

  init(
    origin: SamePortOrigin?,
    loopPath: String?,
    standsFor: Int?,
    content: SamePortContent
  ) {
    self.origin = origin
    self.loopPath = loopPath
    self.standsFor = standsFor
    self.content = content
  }

  static func == (left: SamePortHeapObject, right: SamePortHeapObject) -> Bool {
    left === right
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(ObjectIdentifier(self))
  }
}

typealias SamePortHeap = OrderedMap<Int, SamePortHeapObject>

func samePortGetSource(_ id: Int, _ object: SamePortHeapObject) -> Int {
  object.standsFor ?? id
}

private func isSameItem(_ left: SamePortItem, _ right: SamePortItem) -> Bool {
  switch (left, right) {
  case (.reference(let a), .reference(let b)):
    return a == b
  case (.function(let nodeA, let scopeA), .function(let nodeB, let scopeB)):
    return nodeA === nodeB && scopeA === scopeB
  case (.builtin(let a), .builtin(let b)):
    return a == b
  default:
    return left.kindName == right.kindName
  }
}

private func chooseItem(
  _ terms: SamePortTerms,
  _ test: SamePortTerm,
  _ left: SamePortItem,
  _ right: SamePortItem
) -> SamePortItem {
  if case .primitive(let kind, let leftTerm) = left,
    case .primitive(_, let rightTerm) = right
  {
    return .primitive(kind, terms.choose(test, leftTerm, rightTerm))
  }
  return left
}

func samePortChooseValue(
  _ terms: SamePortTerms,
  _ test: SamePortTerm,
  _ whenTrue: SamePortValue,
  _ whenFalse: SamePortValue
) -> SamePortValue {
  if test === terms.trueTerm { return whenTrue }
  if test === terms.falseTerm { return whenFalse }
  var result: SamePortValue = []
  for left in whenTrue {
    if let right = whenFalse.first(where: { isSameItem($0.item, left.item) }) {
      let guardTerm = terms.choose(test, left.guardTerm, right.guardTerm)
      if guardTerm !== terms.falseTerm {
        result.append(
          SamePortCase(guardTerm: guardTerm, item: chooseItem(terms, test, left.item, right.item)))
      }
    } else {
      let guardTerm = terms.and(test, left.guardTerm)
      if guardTerm !== terms.falseTerm {
        result.append(SamePortCase(guardTerm: guardTerm, item: left.item))
      }
    }
  }
  for other in whenFalse {
    if whenTrue.contains(where: { isSameItem($0.item, other.item) }) { continue }
    let guardTerm = terms.and(terms.not(test), other.guardTerm)
    if guardTerm !== terms.falseTerm {
      result.append(SamePortCase(guardTerm: guardTerm, item: other.item))
    }
  }
  return result
}

struct SamePortState {
  let live: SamePortTerm
  let cells: OrderedMap<Int, SamePortValue>
  let heap: SamePortHeap
}

enum SamePortExitKind {
  case returnExit
  case throwExit
  case breakExit
  case continueExit
}

struct SamePortExit {
  let kind: SamePortExitKind
  let target: AnyObject?
  let value: SamePortValue
  let state: SamePortState
}

struct SamePortGap {
  let guardTerm: SamePortTerm
  let reason: String
  let node: AnyObject?
  let loopPath: String?
}

struct SamePortMachine {
  let terms: SamePortTerms
  let undefinedValue: SamePortValue
  let getLoopPath: () -> String?
  let addObject: (SamePortHeapObject) -> SamePortValue
  let getObject: (Int) throws -> SamePortHeapObject
  let canBeOne: (Int, Int) throws -> Bool
}

private let primitiveSorts: [SamePortPrimitiveKind: SamePortSort] = [
  .boolean: .bool,
  .number: .num,
  .string: .string,
]

struct SamePortShape {
  let keys: [String]
  let sorts: [SamePortSort]
  let read: (SamePortValue, SamePortHeap, [SamePortTerm]) throws -> [SamePortTerm]
  let build: (SamePortMachine, [SamePortTerm]) -> SamePortValue
}

private struct SamePortItemShape {
  let key: String
  let sorts: [SamePortSort]
  let read: (SamePortItem, SamePortHeap, [SamePortTerm]) throws -> [SamePortTerm]
  let build: (SamePortMachine, [SamePortTerm]) -> SamePortItem
}

private func isMadeInLoop(_ object: SamePortHeapObject) -> Bool {
  if let origin = object.origin { return origin.index != nil }
  return object.loopPath != nil
}

private func getShapeKey(_ item: SamePortItem, _ heap: SamePortHeap) throws -> String {
  guard case .reference(let id) = item else { return item.kindName }
  guard let object = heap.get(id) else {
    throw TlaInvariantError("Missing heap object \(id)")
  }
  if let origin = object.origin, origin.index != nil {
    return "argument \(origin.source)"
  }
  return "object \(id)"
}

func samePortGetEmptyTerms(_ terms: SamePortTerms, _ sorts: [SamePortSort]) -> [SamePortTerm] {
  sorts.map { terms.literal($0, samePortEmptyConstants[$0] ?? .bool(false)) }
}

func samePortCreateShape(
  _ terms: SamePortTerms,
  _ values: [SamePortValue],
  _ heap: SamePortHeap,
  _ seen: OrderedSet<SamePortHeapObject> = OrderedSet<SamePortHeapObject>()
) throws -> SamePortShape? {
  func getHeld(_ object: SamePortHeapObject) -> [SamePortProperty]? {
    switch object.content {
    case .array:
      return object.origin == nil ? nil : []
    case .error(_, let message):
      return [SamePortProperty(key: "", present: terms.trueTerm, value: message)]
    case .record(let properties):
      return properties
    }
  }

  func createObjectShape(_ id: Int) throws -> SamePortItemShape? {
    guard let object = heap.get(id) else {
      throw TlaInvariantError("Missing heap object \(id)")
    }
    let key = try getShapeKey(.reference(id), heap)
    if !isMadeInLoop(object) {
      return SamePortItemShape(
        key: key,
        sorts: [],
        read: { _, _, _ in [] },
        build: { _, _ in .reference(id) })
    }
    if seen.has(object) { return nil }
    seen.add(object)
    guard let held = getHeld(object) else { return nil }
    var shapes: [SamePortShape] = []
    shapes.reserveCapacity(held.count)
    for property in held {
      guard let shape = try samePortCreateShape(terms, [property.value], heap, seen) else {
        return nil
      }
      shapes.append(shape)
    }
    let origin = object.origin
    var sorts: [SamePortSort] = origin == nil ? [] : [.num]
    for shape in shapes {
      sorts.append(.bool)
      sorts.append(contentsOf: shape.sorts)
    }
    return SamePortItemShape(
      key: key,
      sorts: sorts,
      read: { item, itemHeap, fallback in
        guard case .reference(let itemId) = item else { return fallback }
        guard let readObject = itemHeap.get(itemId),
          let readHeld = getHeld(readObject)
        else {
          throw TlaInvariantError("Missing heap object \(itemId)")
        }
        var found: [SamePortTerm] = []
        if let readOrigin = readObject.origin, let index = readOrigin.index {
          found.append(index)
        }
        for (index, property) in readHeld.enumerated() {
          let start = found.count + 1
          let tail = start <= fallback.count ? Array(fallback[start...]) : []
          found.append(property.present)
          found.append(contentsOf: try shapes[index].read(property.value, itemHeap, tail))
        }
        return found
      },
      build: { machine, given in
        var position = 0
        func take(_ count: Int) -> [SamePortTerm] {
          let end = min(given.count, position + count)
          let slice = Array(given[position..<end])
          position = end
          return slice
        }
        let builtOrigin: SamePortOrigin? = origin.map {
          let indexTerms = take(1)
          return SamePortOrigin(path: $0.path, source: $0.source, index: indexTerms.first)
        }
        let builtLoopPath = machine.getLoopPath()
        let builtStandsFor = origin == nil ? samePortGetSource(id, object) : nil
        var built: [(present: SamePortTerm, value: SamePortValue)] = []
        built.reserveCapacity(shapes.count)
        for shape in shapes {
          let present = take(1).first ?? terms.falseTerm
          let value = shape.build(machine, take(shape.sorts.count))
          built.append((present, value))
        }
        let content: SamePortContent
        switch object.content {
        case .record(let properties):
          content = .record(
            properties.enumerated().map { index, property in
              SamePortProperty(
                key: property.key, present: built[index].present, value: built[index].value)
            })
        case .error(let name, _):
          content = .error(name: name, message: built[0].value)
        case .array:
          content = .array([
            .hidden(reason: "it doesn't model an array inside an array's element")
          ])
        }
        let heapObject = SamePortHeapObject(
          origin: builtOrigin,
          loopPath: builtLoopPath,
          standsFor: builtStandsFor,
          content: content)
        let builtValue = machine.addObject(heapObject)
        return builtValue.first?.item ?? .undefined
      })
  }

  func createItemShape(_ item: SamePortItem) throws -> SamePortItemShape? {
    switch item {
    case .reference(let id):
      return try createObjectShape(id)
    case .primitive(let kind, _):
      let sort = primitiveSorts[kind] ?? .num
      return SamePortItemShape(
        key: item.kindName,
        sorts: [sort],
        read: { readItem, _, _ in
          if case .primitive(_, let term) = readItem { return [term] }
          return []
        },
        build: { _, given in .primitive(kind, given[0]) })
    case .undefined, .null:
      return SamePortItemShape(
        key: item.kindName,
        sorts: [],
        read: { _, _, _ in [] },
        build: { _, _ in item })
    case .uninitialized, .function, .builtin:
      return nil
    }
  }

  let kinds = OrderedMap<String, SamePortItemShape>()
  for value in values {
    for entry in value {
      let key = try getShapeKey(entry.item, heap)
      if kinds.has(key) { continue }
      guard let shape = try createItemShape(entry.item) else { return nil }
      kinds.set(key, shape)
    }
  }
  let shapes = kinds.entries.map(\.value)
  let tagged = shapes.count > 1 ? Array(shapes[..<(shapes.count - 1)]) : []
  var sorts = Array(repeating: SamePortSort.bool, count: tagged.count)
  for shape in shapes { sorts.append(contentsOf: shape.sorts) }
  return SamePortShape(
    keys: kinds.entries.map(\.key),
    sorts: sorts,
    read: { value, valueHeap, fallback in
      func getCases(_ key: String) throws -> [SamePortCase] {
        var cases: [SamePortCase] = []
        for entry in value where try getShapeKey(entry.item, valueHeap) == key {
          cases.append(entry)
        }
        return cases
      }
      var found: [SamePortTerm] = []
      for shape in tagged {
        let guards = try getCases(shape.key).map(\.guardTerm)
        found.append(terms.or(guards))
      }
      for shape in shapes {
        let start = found.count
        let end = min(fallback.count, start + shape.sorts.count)
        let inner = start < end ? Array(fallback[start..<end]) : []
        var cases: [(guardTerm: SamePortTerm, given: [SamePortTerm])] = []
        for entry in try getCases(shape.key) {
          cases.append((entry.guardTerm, try shape.read(entry.item, valueHeap, inner)))
        }
        let last = cases.last?.given ?? inner
        let prefix = cases.count > 1 ? Array(cases[..<(cases.count - 1)]) : []
        for (index, term) in last.enumerated() {
          var combined = term
          for entry in prefix.reversed() {
            combined = terms.choose(entry.guardTerm, entry.given[index], combined)
          }
          found.append(combined)
        }
      }
      return found
    },
    build: { machine, given in
      var position = tagged.count
      var rest = terms.trueTerm
      var built: SamePortValue = []
      for (index, shape) in shapes.enumerated() {
        let end = min(given.count, position + shape.sorts.count)
        let slice = position < end ? Array(given[position..<end]) : []
        let item = shape.build(machine, slice)
        position = end
        let guardTerm = index < tagged.count ? terms.and(rest, given[index]) : rest
        if index < tagged.count { rest = terms.and(rest, terms.not(given[index])) }
        built.append(SamePortCase(guardTerm: guardTerm, item: item))
      }
      return built
    })
}
