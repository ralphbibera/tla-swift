/// tla-ts src/transfer.ts
// CanonicalPage and CanonicalOut (JS.tla canonical logs) are omitted; their tag numbers remain reserved.

private let transferFalseTag: Int32 = 0
private let transferTrueTag: Int32 = 1
private let transferIntegerTag: Int32 = 2
private let transferStringTag: Int32 = 3
private let transferModelValueTag: Int32 = 4
private let transferSetTag: Int32 = 5
private let transferFunctionTag: Int32 = 6
private let transferIntervalFunctionTag: Int32 = 7
private let transferLazyFunctionTag: Int32 = 8
private let transferPageTag: Int32 = 9
private let transferReferenceTag: Int32 = 10
private let transferBaseTag: Int32 = 11
private let transferIntervalTag: Int32 = 12
private let transferUndefinedTag: Int32 = 13
private let transferListTag: Int32 = 14
private let transferCanonicalOutTag: Int32 = 15
private let transferTextUnitsTag: Int32 = 16
private let transferUnitsTupleTag: Int32 = 17
private let transferSharedRecordDefTag: Int32 = 18
private let transferSharedRecordRefTag: Int32 = 19

private let transferFunctionClasses: [FunctionClass?] = [nil, .tuple, .record]

private final class PendingTransferObject {}

struct EncodedStates {
  let words: [Int32]
  let strings: [String]
  let count: Int
}

struct Seeds {
  let objects: [AnyObject]
  let numbers: [ObjectIdentifier: Int]
}

final class ObjectBase {
  let seeds: Seeds
  var objects: [AnyObject]
  var numbers: [ObjectIdentifier: Int]

  init(
    seeds: Seeds = Seeds(objects: [], numbers: [:]),
    objects: [AnyObject] = [],
    numbers: [ObjectIdentifier: Int] = [:]
  ) {
    self.seeds = seeds
    self.objects = objects
    self.numbers = numbers
  }
}

final class StateEncoder {
  private var words: [Int32] = []
  private var count = 0
  private var strings: [String] = []
  private var stringIndexes: [String: Int] = [:]
  private var objects: [ObjectIdentifier: Int] = [:]
  private var objectList: [AnyObject] = []
  private var recordShapeIds: [Int: Int] = [:]
  private var recordDomainKeyIds: [String: Int] = [:]
  private var recordDomainEntries: [(shape: Int, key: String?)] = []
  private var base: ObjectBase?

  init() {
    words.reserveCapacity(1024)
  }

  private func pushWord(_ word: Int32) {
    words.append(word)
  }

  private func pushWord(_ word: Int) {
    words.append(Int32(truncatingIfNeeded: word))
  }

  private func pushString(_ value: String) {
    if let known = stringIndexes[value] {
      pushWord(known)
      return
    }
    let index = strings.count
    stringIndexes[value] = index
    pushWord(index)
    strings.append(value)
  }

  private func pushObject(_ object: AnyObject, _ write: () throws -> Bool) throws -> Bool {
    let identifier = ObjectIdentifier(object)
    if let based = base?.seeds.numbers[identifier] ?? base?.numbers[identifier] {
      pushWord(transferBaseTag)
      pushWord(based)
      return true
    }
    if let known = objects[identifier] {
      pushWord(transferReferenceTag)
      pushWord(known)
      return true
    }
    objects[identifier] = objects.count
    objectList.append(object)
    return try write()
  }

  private func pushHeader(_ flags: Int32, _ hash: Int32, _ fingerprint: Int32) {
    pushWord(flags)
    pushWord(hash)
    pushWord(fingerprint)
  }

  private func encodeValues(_ values: ValueArray) throws -> Bool {
    for index in 0..<values.length {
      if try !encodeValue(values[index]) { return false }
    }
    return true
  }

  private func encodeKeys(_ keys: ValueArray?) throws -> Bool {
    guard let keys else {
      pushWord(-1)
      return true
    }
    pushWord(keys.length)
    return try encodeValues(keys)
  }

  private func functionClassIndex(_ functionClass: FunctionClass?) -> Int32 {
    switch functionClass {
    case nil: return 0
    case .tuple: return 1
    case .record: return 2
    case .lambda: return 0
    }
  }

  private func makeDomainKey(_ domain: ValueArray) -> String? {
    let len = domain.length
    if len == 0 { return "" }
    if len == 1 {
      guard case .string(let first) = domain[0] else { return nil }
      return first.text
    }
    var parts: [String] = []
    parts.reserveCapacity(len)
    for index in 0..<len {
      guard case .string(let key) = domain[index] else { return nil }
      parts.append(key.text)
    }
    return parts.joined(separator: "\0")
  }

  private func encodeFunction(_ value: FunctionValue) throws -> Bool {
    let domain = value.domain
    let interval = getDomainInterval(domain)
    if let interval,
      interval.low == 1,
      value.functionClass == .tuple,
      value.writtenKeys == nil,
      (value.flags & valueScalarRange) != 0
    {
      let range = value.range
      let len = range.length
      if len > 0 && len <= 256 {
        var units: [UInt16] = []
        units.reserveCapacity(len)
        var isUnits = true
        for index in 0..<len {
          guard case .number(let item) = range[index], (item & 0xffff) == item else {
            isUnits = false
            break
          }
          units.append(UInt16(item))
        }
        if isUnits {
          pushWord(transferUnitsTupleTag)
          pushHeader(value.flags, value.hash, value.fingerprint)
          pushString(String(decoding: units, as: UTF16.self))
          return true
        }
      }
    }
    if interval == nil && value.functionClass == .record {
      let len = domain.length
      let shape = value.shape
      var domainId: Int?
      var domainKey: String?
      var allStrings = shape > 0
      if shape > 0 {
        domainId = recordShapeIds[shape]
      } else {
        domainKey = makeDomainKey(domain)
        if let domainKey {
          allStrings = true
          domainId = recordDomainKeyIds[domainKey]
        }
      }
      if allStrings {
        if domainId == nil {
          if shape > 0 {
            domainKey = makeDomainKey(domain)
            if let domainKey, let known = recordDomainKeyIds[domainKey] {
              domainId = known
              recordShapeIds[shape] = known
            }
          }
        }
        if let domainId {
          pushWord(transferSharedRecordRefTag)
          pushHeader(value.flags, value.hash, value.fingerprint)
          pushWord(domainId)
          return try encodeValues(value.range) && encodeKeys(value.writtenKeys)
        }
        let nextId = recordDomainEntries.count
        if shape > 0 { recordShapeIds[shape] = nextId }
        if let domainKey { recordDomainKeyIds[domainKey] = nextId }
        recordDomainEntries.append((shape: shape, key: domainKey))
        pushWord(transferSharedRecordDefTag)
        pushHeader(value.flags, value.hash, value.fingerprint)
        pushWord(len)
        for index in 0..<len {
          guard case .string(let key) = domain[index] else { return false }
          pushString(key.text)
        }
        return try encodeValues(value.range) && encodeKeys(value.writtenKeys)
      }
    }
    if let interval {
      guard Int32(exactly: interval.low) != nil, Int32(exactly: interval.high) != nil else {
        return false
      }
    }
    pushWord(interval == nil ? transferFunctionTag : transferIntervalFunctionTag)
    pushWord(functionClassIndex(value.functionClass))
    pushHeader(value.flags, value.hash, value.fingerprint)
    pushWord(value.range.length)
    if let interval {
      pushWord(interval.low)
      pushWord(interval.high)
    }
    if interval == nil {
      if try !encodeValues(domain) { return false }
    }
    return try encodeValues(value.range) && encodeKeys(value.writtenKeys)
  }

  private func encodeValue(_ value: Value) throws -> Bool {
    switch value {
    case .boolean(let flag):
      pushWord(flag ? transferTrueTag : transferFalseTag)
      return true
    case .number(let number):
      guard let int32 = Int32(exactly: number) else { return false }
      pushWord(transferIntegerTag)
      pushWord(int32)
      return true
    case .string(let text):
      pushWord(transferStringTag)
      pushString(text.text)
      return true
    case .object(let object):
      if object.kind == .modelValue {
        pushWord(transferModelValueTag)
        pushString(object.asModelValue.name.text)
        return true
      }
      if object.kind == .interval {
        let interval = object.asInterval
        guard let low = Int32(exactly: interval.low), let high = Int32(exactly: interval.high)
        else { return false }
        pushWord(transferIntervalTag)
        pushWord(low)
        pushWord(high)
        return true
      }
      if object.kind == .set {
        let set = object.asSet
        return try pushObject(set) {
          pushWord(transferSetTag)
          pushHeader(set.flags, set.hash, set.fingerprint)
          pushWord(set.elements.length)
          return try encodeValues(set.elements) && encodeKeys(set.writtenElements)
        }
      }
      if let textUnits = object as? TextUnits {
        if textUnits.writtenKeys != nil { return false }
        return try pushObject(textUnits) {
          pushWord(transferTextUnitsTag)
          pushHeader(textUnits.flags, textUnits.hash, textUnits.fingerprint)
          pushString(textUnits.text.text)
          return true
        }
      }
      if object.kind == .function {
        let function = object.asFunction
        return try pushObject(function) {
          try encodeFunction(function)
        }
      }
      guard object.kind == .lazyFunction else { return false }
      let lazy = object.asLazyFunction
      guard let enumerated = lazy.enumerated,
        lazy.costModel == nil,
        lazy.source == nil || isLazyValueExpanded()
      else {
        return false
      }
      return try pushObject(lazy) {
        let lengths = lazy.boundTupleLengths
        pushWord(transferLazyFunctionTag)
        pushWord(lazy.flags)
        if let lengths {
          pushWord(lengths.count)
          for length in lengths { pushWord(length ?? -1) }
        } else {
          pushWord(-1)
        }
        return try encodeFunction(enumerated)
      }
    }
  }

  func encode(_ state: ValueArray, _ stateBase: ObjectBase? = nil) throws -> Bool {
    let start = words.count
    objects = [:]
    objectList = []
    recordShapeIds = [:]
    recordDomainKeyIds = [:]
    recordDomainEntries = []
    base = stateBase
    for index in 0..<state.length {
      if try !encodeValue(state[index]) {
        words.removeSubrange(start..<words.count)
        return false
      }
    }
    count += 1
    return true
  }

  func encodeEach(_ values: ValueArray) throws -> [Int] {
    objects = [:]
    objectList = []
    recordShapeIds = [:]
    recordDomainKeyIds = [:]
    recordDomainEntries = []
    base = nil
    var kept: [Int] = []
    for index in 0..<values.length {
      let start = words.count
      let known = objectList.count
      let knownDomains = recordDomainEntries.count
      if try encodeValue(values[index]) {
        kept.append(index)
        continue
      }
      words.removeSubrange(start..<words.count)
      for objectIndex in known..<objectList.count {
        objects.removeValue(forKey: ObjectIdentifier(objectList[objectIndex]))
      }
      objectList.removeSubrange(known..<objectList.count)
      for domainIndex in knownDomains..<recordDomainEntries.count {
        let entry = recordDomainEntries[domainIndex]
        if entry.shape > 0 { recordShapeIds.removeValue(forKey: entry.shape) }
        if let key = entry.key { recordDomainKeyIds.removeValue(forKey: key) }
      }
      recordDomainEntries.removeSubrange(knownDomains..<recordDomainEntries.count)
    }
    count += 1
    return kept
  }

  func getObjects() -> [AnyObject] { objectList }

  func getSeeds() -> Seeds { Seeds(objects: objectList, numbers: objects) }

  func finish() -> EncodedStates {
    EncodedStates(words: words, strings: strings, count: count)
  }
}

typealias StateDecoder = (
  _ encoded: EncodedStates,
  _ base: ObjectBase?,
  _ objectLists: inout [[AnyObject]]
) throws -> [ValueArray]

func createStateEncoder() throws -> StateEncoder {
  StateEncoder()
}

func createStateDecoder(_ width: Int, _ shareIntBuffers: Bool = false) throws -> StateDecoder {
  _ = shareIntBuffers
  return { encoded, base, objectLists in
    let words = encoded.words
    let strings = encoded.strings
    let baseSeeds = base?.seeds.objects
    let baseSeedLen = baseSeeds?.count ?? 0
    let baseObjects = base?.objects
    var cursor = 0
    var objects: [AnyObject] = []
    var recordDomains: [ValueArray] = []
    var recordShapes: [Int] = []
    var modelValueCache: [Int: ModelValue] = [:]

    func readWord() throws -> Int32 {
      guard cursor < words.count else {
        throw TlaError("Encoded state ended unexpectedly.")
      }
      let word = words[cursor]
      cursor += 1
      return word
    }

    func readString(_ id: Int) throws -> String {
      guard id >= 0 && id < strings.count else {
        throw TlaError("Encoded state refers to a string out of range.")
      }
      return strings[id]
    }

    func readRef(_ tag: Int32) throws -> AnyObject {
      guard cursor + 1 < words.count else {
        throw TlaError("Encoded state reference ended unexpectedly.")
      }
      let number = Int(words[cursor + 1])
      cursor += 2
      let object: AnyObject?
      if tag == transferReferenceTag {
        object = number >= 0 && number < objects.count ? objects[number] : nil
      } else if number >= 0 && number < baseSeedLen {
        object = baseSeeds?[number]
      } else if number >= baseSeedLen,
        let baseObjects,
        number - baseSeedLen < baseObjects.count
      {
        object = baseObjects[number - baseSeedLen]
      } else {
        object = nil
      }
      guard let object else {
        throw TlaError("A state written against a base was read without it.")
      }
      return object
    }

    func decodeValues(_ length: Int) throws -> ValueArray {
      let values = ValueArray()
      for _ in 0..<length {
        values.push(try decodeValue())
      }
      return values
    }

    func decodeKeys() throws -> ValueArray? {
      let length = Int(try readWord())
      return length == -1 ? nil : try decodeValues(length)
    }

    func decodeFunction(_ tag: Int32) throws -> FunctionValue {
      if tag == transferSharedRecordRefTag {
        let flags = try readWord()
        let hash = try readWord()
        let fingerprint = try readWord()
        let domainId = Int(try readWord())
        guard domainId >= 0 && domainId < recordDomains.count else {
          throw TlaError("Encoded state refers to a record domain out of range.")
        }
        let domain = recordDomains[domainId]
        let shape = recordShapes[domainId]
        let value = createSortedRecord(domain, try decodeValues(domain.length), shape)
        value.flags = flags
        value.hash = hash
        value.fingerprint = fingerprint
        value.writtenKeys = try decodeKeys()
        return value
      }
      if tag == transferSharedRecordDefTag {
        let flags = try readWord()
        let hash = try readWord()
        let fingerprint = try readWord()
        let len = Int(try readWord())
        let domain = ValueArray()
        for _ in 0..<len {
          let text = try readString(Int(try readWord()))
          domain.push(.string(TlaString.get(text)))
        }
        let shape = getRecordShape(domain)
        recordDomains.append(domain)
        recordShapes.append(shape)
        let value = createSortedRecord(domain, try decodeValues(len), shape)
        value.flags = flags
        value.hash = hash
        value.fingerprint = fingerprint
        value.writtenKeys = try decodeKeys()
        return value
      }
      if tag == transferUnitsTupleTag {
        let flags = try readWord()
        let hash = try readWord()
        let fingerprint = try readWord()
        let text = try readString(Int(try readWord()))
        let range = ValueArray()
        for unit in text.utf16 {
          range.push(.number(Int(unit)))
        }
        let value = createScalarTuple(range)
        value.flags = flags
        value.hash = hash
        value.fingerprint = fingerprint
        return value
      }
      let classIndex = Int(try readWord())
      let functionClass =
        classIndex >= 0 && classIndex < transferFunctionClasses.count
        ? transferFunctionClasses[classIndex] : nil
      let flags = try readWord()
      let hash = try readWord()
      let fingerprint = try readWord()
      let length = Int(try readWord())
      let domain: ValueArray
      if tag == transferIntervalFunctionTag {
        let low = Int(try readWord())
        let high = Int(try readWord())
        domain = getDomainOfInterval(IntervalValue(low, high))
      } else {
        domain = try decodeValues(length)
      }
      let value = setFunctionClass(
        createSortedFunction(domain, try decodeValues(length)),
        functionClass
      )
      value.flags = flags
      value.hash = hash
      value.fingerprint = fingerprint
      value.writtenKeys = try decodeKeys()
      return value
    }

    func decodeObject(_ tag: Int32) throws -> ObjectValue {
      if tag == transferBaseTag || tag == transferReferenceTag {
        let object = try readRef(tag)
        guard let value = object as? ObjectValue else {
          throw TlaError("A state refers to an object of another kind than it holds there.")
        }
        return value
      }
      let slot = objects.count
      objects.append(PendingTransferObject())
      cursor += 1
      if tag == transferSharedRecordRefTag {
        let flags = try readWord()
        let hash = try readWord()
        let fingerprint = try readWord()
        let domainId = Int(try readWord())
        guard domainId >= 0 && domainId < recordDomains.count else {
          throw TlaError("Encoded state refers to a record domain out of range.")
        }
        let domain = recordDomains[domainId]
        let range = try decodeValues(domain.length)
        let fn = createSortedRecord(domain, range, recordShapes[domainId])
        fn.flags = flags
        fn.hash = hash
        fn.fingerprint = fingerprint
        let keysLen = Int(try readWord())
        if keysLen != -1 { fn.writtenKeys = try decodeValues(keysLen) }
        objects[slot] = fn
        return fn
      }
      if tag == transferSetTag {
        let flags = try readWord()
        let hash = try readWord()
        let fingerprint = try readWord()
        let elementCount = Int(try readWord())
        let set = createSortedSet(ValueArray())
        objects[slot] = set
        set.flags = flags
        set.hash = hash
        set.fingerprint = fingerprint
        set.elements = try decodeValues(elementCount)
        set.writtenElements = try decodeKeys()
        return set
      }
      if tag == transferTextUnitsTag {
        let flags = try readWord()
        let hash = try readWord()
        let fingerprint = try readWord()
        let text = try readString(Int(try readWord()))
        let value = TextUnits(TlaString.get(text))
        objects[slot] = value
        value.flags = flags
        value.hash = hash
        value.fingerprint = fingerprint
        return value
      }
      if tag == transferPageTag || tag == transferCanonicalOutTag {
        throw TlaError("Encoded state uses a JS.tla canonical tag not supported in Swift.")
      }
      if tag == transferListTag || tag == transferUndefinedTag {
        throw TlaError("Encoded state uses a list tag outside a canonical page.")
      }
      if tag != transferLazyFunctionTag {
        let fn = try decodeFunction(tag)
        objects[slot] = fn
        return fn
      }
      let flags = try readWord()
      let count = Int(try readWord())
      let boundTupleLengths: [Int?]?
      if count == -1 {
        boundTupleLengths = nil
      } else {
        var lengths: [Int?] = []
        lengths.reserveCapacity(count)
        for _ in 0..<count {
          let length = Int(try readWord())
          lengths.append(length == -1 ? nil : length)
        }
        boundTupleLengths = lengths
      }
      let enumeratedTag = try readWord()
      let enumerated = try decodeFunction(enumeratedTag)
      let domain = try getDomain(.object(enumerated))
      let lazy = LazyFunctionValue(
        domain,
        isApplicationObserved: false
      ) { argument, _ in
        try applyFunction(.object(enumerated), argument)
      }
      lazy.boundTupleLengths = boundTupleLengths
      lazy.enumerated = enumerated
      lazy.flags = flags
      objects[slot] = lazy
      return lazy
    }

    func decodeValue() throws -> Value {
      guard cursor < words.count else {
        throw TlaError("Encoded state ended unexpectedly.")
      }
      let tag = words[cursor]
      switch tag {
      case transferFalseTag:
        cursor += 1
        return .boolean(false)
      case transferTrueTag:
        cursor += 1
        return .boolean(true)
      case transferIntegerTag:
        guard cursor + 1 < words.count else {
          throw TlaError("Encoded integer ended unexpectedly.")
        }
        let number = Int(words[cursor + 1])
        cursor += 2
        return .number(number)
      case transferStringTag:
        guard cursor + 1 < words.count else {
          throw TlaError("Encoded string ended unexpectedly.")
        }
        let text = try readString(Int(words[cursor + 1]))
        cursor += 2
        return .string(TlaString.get(text))
      case transferModelValueTag:
        guard cursor + 1 < words.count else {
          throw TlaError("Encoded model value ended unexpectedly.")
        }
        let strId = Int(words[cursor + 1])
        cursor += 2
        if let known = modelValueCache[strId] {
          return .object(known)
        }
        let created = try createModelValue(try readString(strId))
        modelValueCache[strId] = created
        return .object(created)
      case transferIntervalTag:
        guard cursor + 2 < words.count else {
          throw TlaError("Encoded interval ended unexpectedly.")
        }
        let low = Int(words[cursor + 1])
        let high = Int(words[cursor + 2])
        cursor += 3
        return .object(IntervalValue(low, high))
      default:
        return .object(try decodeObject(tag))
      }
    }

    var results: [ValueArray] = []
    results.reserveCapacity(encoded.count)
    for _ in 0..<encoded.count {
      objects = []
      recordDomains = []
      recordShapes = []
      let state = try decodeValues(width)
      objectLists.append(objects)
      results.append(state)
    }
    return results
  }
}
