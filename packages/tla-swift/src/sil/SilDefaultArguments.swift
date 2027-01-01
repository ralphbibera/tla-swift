import Foundation

/// The pass in which the compiler removes the default arguments of public functions that nothing
/// in the module uses. Code outside the module has copies of its own.
let silRemovalPass = "late-deadfuncelim"

/// The program with the default arguments of its public functions, and with what only they use.
/// `listing` is the program before `silRemovalPass`, and `early` has the linkage as written.
func restoreDefaultArguments(in text: String, from listing: String, early: String) -> String {
  var own: Set<Substring> = []
  var comment: Substring = ""
  for line in early.split(separator: "\n") {
    if line.hasPrefix("// default argument ") { comment = line }
    guard line.hasPrefix("sil ") else { continue }
    if line.hasPrefix("sil non_abi "), !comment.isEmpty, let symbol = findSymbol(line) {
      own.insert(symbol)
    }
    comment = ""
  }
  guard !own.isEmpty else { return text }
  // The compiler makes them shared, as it does with the copies of library functions.
  func expose(_ line: Substring) -> Substring {
    guard line.hasPrefix("sil shared "), let symbol = findSymbol(line), own.contains(symbol) else {
      return line
    }
    return "sil " + line.dropFirst("sil shared ".count)
  }
  var known: Set<Substring> = []
  var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
  for (index, line) in lines.enumerated() where line.hasPrefix("sil") {
    guard let symbol = findSymbol(line) else { continue }
    known.insert(symbol)
    lines[index] = expose(line)
  }
  let parts = splitParts(listing)
  var pending = own.subtracting(known).sorted()
  while let symbol = pending.popLast() {
    guard known.insert(symbol).inserted, let part = parts[symbol] else { continue }
    lines += part.map(expose)
    for line in part {
      pending += line.split { " ,()".contains($0) }.filter { $0.hasPrefix("@") }
    }
  }
  return lines.joined(separator: "\n")
}

extension SilModule {
  /// A default argument is as public as the function that has it.
  mutating func addPublicDefaultArguments() {
    for function in functions.values where function.name.hasPrefix("default argument ") {
      guard let start = function.name.range(of: " of ") else { continue }
      let owner = function.name[start.upperBound...]
      let plain = silWithoutArguments(
        String(owner.hasPrefix("static ") ? owner.dropFirst(7) : owner))
      guard publicNames.contains(plain) || publicNames.contains("." + plain) else { continue }
      publicNames.formUnion([function.name, silWithoutArguments(function.name)])
    }
  }
}

/// The functions and global variables in a listing, each with the comments in front of it.
private func splitParts(_ listing: String) -> [Substring: [Substring]] {
  var parts: [Substring: [Substring]] = [:]
  var comments: [Substring] = []
  var open: Substring?
  for line in listing.split(separator: "\n") {
    if let symbol = open {
      parts[symbol]?.append(line)
      if line.hasPrefix("}") { open = nil }
    } else if line.hasPrefix("// ") {
      comments.append(line)
    } else {
      if line.hasPrefix("sil ") || line.hasPrefix("sil_global "), let symbol = findSymbol(line) {
        parts[symbol] = comments + [line]
        if line.hasSuffix("{") { open = symbol }
      }
      comments = []
    }
  }
  return parts
}

/// The symbol that a line declares.
private func findSymbol(_ line: Substring) -> Substring? {
  guard let colon = line.range(of: " : $"),
    let start = line[..<colon.lowerBound].range(of: " @", options: .backwards)
  else { return nil }
  return line[line.index(after: start.lowerBound)..<colon.lowerBound]
}
