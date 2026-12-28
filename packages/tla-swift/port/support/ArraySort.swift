/// The order in which V8 sorts an array decides which comparison fails first, so this is its TimSort.
struct ArraySort<Element> {
  private var work: [Element]
  private let compare: (Element, Element) throws -> Int
  private var minimumGallop = 7
  private var runs: [(base: Int, length: Int)] = []

  /// JavaScript's `[...elements].sort(compare)`.
  static func sort(_ elements: [Element], _ compare: (Element, Element) throws -> Int) throws
    -> [Element]
  {
    try withoutActuallyEscaping(compare) { compare in
      var state = ArraySort(work: elements, compare: compare)
      try state.sort()
      return state.work
    }
  }

  private init(work: [Element], compare: @escaping (Element, Element) throws -> Int) {
    self.work = work
    self.compare = compare
  }

  private mutating func sort() throws {
    if work.count < 2 { return }
    // V8 14 only inserts up to this length. V8 13 counted a run first.
    if work.count <= 7 { return try insertBinary(0, 0, work.count) }
    var low = 0
    var remaining = work.count
    var minimumRun = remaining
    var rest = 0
    while minimumRun >= 64 {
      rest |= minimumRun & 1
      minimumRun >>= 1
    }
    minimumRun += rest
    while remaining != 0 {
      var length = try countRun(low, low + remaining)
      if length < minimumRun {
        let forced = min(minimumRun, remaining)
        try insertBinary(low, low + length, low + forced)
        length = forced
      }
      runs.append((low, length))
      try mergeCollapse()
      low += length
      remaining -= length
    }
    while runs.count > 1 {
      var index = runs.count - 2
      if index > 0 && runs[index - 1].length < runs[index + 1].length { index -= 1 }
      try mergeRuns(index)
    }
  }

  private mutating func countRun(_ start: Int, _ high: Int) throws -> Int {
    let low = start + 1
    if low == high { return 1 }
    var length = 2
    let isDescending = try compare(work[low], work[low - 1]) < 0
    var index = low + 1
    while index < high {
      if try (compare(work[index], work[index - 1]) < 0) != isDescending { break }
      length += 1
      index += 1
    }
    if isDescending { work[start..<start + length].reverse() }
    return length
  }

  private mutating func insertBinary(_ low: Int, _ first: Int, _ high: Int) throws {
    var start = low == first ? first + 1 : first
    while start < high {
      var left = low
      var right = start
      let pivot = work[start]
      while left < right {
        let middle = left + ((right - left) >> 1)
        if try compare(pivot, work[middle]) < 0 { right = middle } else { left = middle + 1 }
      }
      var position = start
      while position > left {
        work[position] = work[position - 1]
        position -= 1
      }
      work[left] = pivot
      start += 1
    }
  }

  private func isInvariantKept(_ index: Int) -> Bool {
    index < 2 || runs[index - 2].length > runs[index - 1].length + runs[index].length
  }

  private mutating func mergeCollapse() throws {
    while runs.count > 1 {
      var index = runs.count - 2
      if !isInvariantKept(index + 1) || !isInvariantKept(index) {
        if runs[index - 1].length < runs[index + 1].length { index -= 1 }
        try mergeRuns(index)
      } else if runs[index].length <= runs[index + 1].length {
        try mergeRuns(index)
      } else {
        break
      }
    }
  }

  private mutating func mergeRuns(_ index: Int) throws {
    var (baseA, lengthA) = runs[index]
    let (baseB, countB) = runs[index + 1]
    runs[index].length = lengthA + countB
    runs.remove(at: index + 1)
    let skipped = try gallopRight(work, work[baseB], baseA, lengthA, 0)
    baseA += skipped
    lengthA -= skipped
    if lengthA == 0 { return }
    let lengthB = try gallopLeft(work, work[baseA + lengthA - 1], baseB, countB, countB - 1)
    if lengthB == 0 { return }
    if lengthA <= lengthB {
      try mergeLow(baseA, lengthA, baseB, lengthB)
    } else {
      try mergeHigh(baseA, lengthA, baseB, lengthB)
    }
  }

  private func gallopLeft(
    _ array: [Element], _ key: Element, _ base: Int, _ length: Int, _ hint: Int
  ) throws -> Int {
    var last = 0
    var offset = 1
    if try compare(array[base + hint], key) < 0 {
      let maximum = length - hint
      while offset < maximum {
        if try compare(array[base + hint + offset], key) >= 0 { break }
        last = offset
        offset = (offset << 1) + 1
      }
      offset = min(offset, maximum)
      last += hint
      offset += hint
    } else {
      let maximum = hint + 1
      while offset < maximum {
        if try compare(array[base + hint - offset], key) < 0 { break }
        last = offset
        offset = (offset << 1) + 1
      }
      offset = min(offset, maximum)
      (last, offset) = (hint - offset, hint - last)
    }
    last += 1
    while last < offset {
      let middle = last + ((offset - last) >> 1)
      if try compare(array[base + middle], key) < 0 { last = middle + 1 } else { offset = middle }
    }
    return offset
  }

  private func gallopRight(
    _ array: [Element], _ key: Element, _ base: Int, _ length: Int, _ hint: Int
  ) throws -> Int {
    var last = 0
    var offset = 1
    if try compare(key, array[base + hint]) < 0 {
      let maximum = hint + 1
      while offset < maximum {
        if try compare(key, array[base + hint - offset]) >= 0 { break }
        last = offset
        offset = (offset << 1) + 1
      }
      offset = min(offset, maximum)
      (last, offset) = (hint - offset, hint - last)
    } else {
      let maximum = length - hint
      while offset < maximum {
        if try compare(key, array[base + hint + offset]) < 0 { break }
        last = offset
        offset = (offset << 1) + 1
      }
      offset = min(offset, maximum)
      last += hint
      offset += hint
    }
    last += 1
    while last < offset {
      let middle = last + ((offset - last) >> 1)
      if try compare(key, array[base + middle]) < 0 { offset = middle } else { last = middle + 1 }
    }
    return offset
  }

  private mutating func mergeLow(_ baseA: Int, _ countA: Int, _ baseB: Int, _ countB: Int) throws {
    var lengthA = countA
    var lengthB = countB
    let copy = Array(work[baseA..<baseA + lengthA])
    var target = baseA
    var cursor = 0
    var cursorB = baseB
    func takeB(_ work: inout [Element]) {
      work[target] = work[cursorB]
      target += 1
      cursorB += 1
      lengthB -= 1
    }
    func takeA(_ work: inout [Element]) {
      work[target] = copy[cursor]
      target += 1
      cursor += 1
      lengthA -= 1
    }
    /// Copies what is left. V8 ends here when either side has at most one element to place.
    func finish(_ work: inout [Element]) {
      while lengthB > 0 { takeB(&work) }
      while lengthA > 0 { takeA(&work) }
    }
    takeB(&work)
    if lengthB == 0 || lengthA == 1 { return finish(&work) }
    while true {
      var winsA = 0
      var winsB = 0
      while true {
        if try compare(work[cursorB], copy[cursor]) < 0 {
          takeB(&work)
          winsB += 1
          winsA = 0
          if lengthB == 0 { return finish(&work) }
          if winsB >= minimumGallop { break }
        } else {
          takeA(&work)
          winsA += 1
          winsB = 0
          if lengthA == 1 { return finish(&work) }
          if winsA >= minimumGallop { break }
        }
      }
      minimumGallop += 1
      var isFirst = true
      while winsA >= 7 || winsB >= 7 || isFirst {
        isFirst = false
        minimumGallop = max(1, minimumGallop - 1)
        winsA = try gallopRight(copy, work[cursorB], cursor, lengthA, 0)
        for _ in 0..<winsA { takeA(&work) }
        if winsA > 0 && lengthA <= 1 { return finish(&work) }
        takeB(&work)
        if lengthB == 0 { return finish(&work) }
        winsB = try gallopLeft(work, copy[cursor], cursorB, lengthB, 0)
        for _ in 0..<winsB { takeB(&work) }
        if winsB > 0 && lengthB == 0 { return finish(&work) }
        takeA(&work)
        if lengthA == 1 { return finish(&work) }
      }
      minimumGallop += 1
    }
  }

  private mutating func mergeHigh(_ baseA: Int, _ countA: Int, _ baseB: Int, _ countB: Int) throws {
    var lengthA = countA
    var lengthB = countB
    let copy = Array(work[baseB..<baseB + lengthB])
    var target = baseB + lengthB - 1
    var cursor = lengthB - 1
    var cursorA = baseA + lengthA - 1
    func takeA(_ work: inout [Element]) {
      work[target] = work[cursorA]
      target -= 1
      cursorA -= 1
      lengthA -= 1
    }
    func takeB(_ work: inout [Element]) {
      work[target] = copy[cursor]
      target -= 1
      cursor -= 1
      lengthB -= 1
    }
    func finish(_ work: inout [Element]) {
      while lengthA > 0 { takeA(&work) }
      while lengthB > 0 { takeB(&work) }
    }
    takeA(&work)
    if lengthA == 0 || lengthB == 1 { return finish(&work) }
    while true {
      var winsA = 0
      var winsB = 0
      while true {
        if try compare(copy[cursor], work[cursorA]) < 0 {
          takeA(&work)
          winsA += 1
          winsB = 0
          if lengthA == 0 { return finish(&work) }
          if winsA >= minimumGallop { break }
        } else {
          takeB(&work)
          winsB += 1
          winsA = 0
          if lengthB == 1 { return finish(&work) }
          if winsB >= minimumGallop { break }
        }
      }
      minimumGallop += 1
      var isFirst = true
      while winsA >= 7 || winsB >= 7 || isFirst {
        isFirst = false
        minimumGallop = max(1, minimumGallop - 1)
        winsA = lengthA - (try gallopRight(work, copy[cursor], baseA, lengthA, lengthA - 1))
        for _ in 0..<winsA { takeA(&work) }
        if winsA > 0 && lengthA == 0 { return finish(&work) }
        takeB(&work)
        if lengthB == 1 { return finish(&work) }
        winsB = lengthB - (try gallopLeft(copy, work[cursorA], 0, lengthB, lengthB - 1))
        for _ in 0..<winsB { takeB(&work) }
        if winsB > 0 && lengthB <= 1 { return finish(&work) }
        takeA(&work)
        if lengthA == 0 { return finish(&work) }
      }
      minimumGallop += 1
    }
  }
}
