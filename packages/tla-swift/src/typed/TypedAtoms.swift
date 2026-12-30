import Foundation

final class TypedAtoms {
  private(set) var strings: [TlaString] = []
  private(set) var stringUnits: [[UInt8]] = []
  private var stringIDs: [String: Int32] = [:]
  private(set) var models: [ModelValue] = []
  private(set) var modelRanks: [Int32] = []
  private var modelIDs: [String: Int32] = [:]

  @discardableResult
  func internString(_ value: TlaString) -> Int32 {
    if let existing = stringIDs[value.text] { return existing }
    let id = Int32(strings.count)
    strings.append(value)
    stringUnits.append(value.units.map { UInt8(truncatingIfNeeded: $0) })
    stringIDs[value.text] = id
    return id
  }

  @discardableResult
  func internString(_ text: String) -> Int32 {
    internString(TlaString.get(text))
  }

  @discardableResult
  func internModel(_ value: ModelValue) -> Int32 {
    if let existing = modelIDs[value.name.text] { return existing }
    let id = Int32(models.count)
    models.append(value)
    modelRanks.append(Int32(getStringRank(value.name) + 1))
    modelIDs[value.name.text] = id
    return id
  }

  func lookupStringID(_ text: String) -> Int32? {
    stringIDs[text]
  }

  func lookupModelID(_ name: String) -> Int32? {
    modelIDs[name]
  }

  func finalize() {
    for index in models.indices {
      modelRanks[index] = Int32(getStringRank(models[index].name) + 1)
    }
  }
}
