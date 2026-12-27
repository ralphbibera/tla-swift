import Foundation

final class TypedAtoms {
  private var collectedStrings: Set<String> = []
  private var collectedModels: Set<String> = []
  private(set) var strings: [String] = []
  private(set) var stringUnits: [[UInt8]] = []
  private(set) var stringIndex: [String: Int] = [:]
  private(set) var models: [String] = []
  private(set) var modelIndex: [String: Int] = [:]
  private(set) var modelTokens: [Int] = []

  func addString(_ text: String) {
    if collectedStrings.insert(text).inserted {
      _ = InternedString.get(text)
    }
  }

  func addModel(_ name: String) {
    if collectedModels.insert(name).inserted {
      _ = InternedString.get(name)
    }
  }

  func collect(_ value: Value, limit: Int = 256) {
    var remaining = limit
    func visit(_ value: Value) {
      guard remaining > 0 else { return }
      remaining -= 1
      switch value {
      case .string(let string): addString(string.text)
      case .model(let model): addModel(model.name.text)
      case .tuple(let tuple):
        for element in tuple.elements { visit(element) }
      case .record(let record):
        record.normalize()
        for item in record.values { visit(item) }
      case .function(let function):
        (try? function.normalize())
        for key in function.domainElements { visit(key) }
        for item in function.values { visit(item) }
      case .interval(let interval):
        if let size = try? interval.size(), size <= limit {
          for number in interval.low...max(interval.low, interval.high) {
            visit(.integer(number))
          }
        }
      case .set(let set):
        try? set.normalize()
        if set.elements.count <= limit {
          for element in set.elements { visit(element) }
        }
      case .union(let pair):
        visit(pair.left)
        visit(pair.right)
      case .intersection(let pair):
        visit(pair.left)
        visit(pair.right)
      case .difference(let pair):
        visit(pair.left)
        visit(pair.right)
      case .functionSet(let set):
        visit(set.domain)
        visit(set.range)
      case .recordSet(let set):
        for item in set.values { visit(item) }
      case .tupleSet(let set):
        for item in set.sets { visit(item) }
      case .powerset(let set):
        visit(set.base)
      case .filtered(let set):
        visit(set.base)
      case .bigUnion(let set):
        visit(set.base)
      default:
        break
      }
    }
    visit(value)
  }

  func finalize() throws {
    strings = collectedStrings.sorted {
      InternedString.get($0).token < InternedString.get($1).token
    }
    stringIndex = [:]
    stringUnits = strings.map { text in
      text.utf16.map { UInt8(truncatingIfNeeded: $0) }
    }
    for (index, text) in strings.enumerated() { stringIndex[text] = index }
    modelTokens = []
    let orderedModels = collectedModels.sorted {
      InternedString.get($0).token < InternedString.get($1).token
    }
    models = orderedModels
    modelIndex = [:]
    for (index, name) in models.enumerated() {
      modelIndex[name] = index
      modelTokens.append(InternedString.get(name).token)
    }
  }
}
