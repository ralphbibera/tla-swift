import Foundation

private let volatile = [2185, 2186, 2187, 2188, 2189, 2200, 2219, 2220, 2262, 2271, 2401]
private let statistics = [2190, 2192, 2193, 2194, 2199, 2267, 2268]
private let marker = try! NSRegularExpression(
  pattern: #"@!@!@(?:STARTMSG (\d+):(\d+)|ENDMSG (\d+)) @!@!@"#)
private let normalizationLock = NSLock()

private struct Message {
  let code: Int
  let severity: String
  let slot: Int
  var lines: [String] = []
}

func normalize(_ output: String, directory: URL, model: Bool) throws -> String {
  normalizationLock.lock()
  defer { normalizationLock.unlock() }
  var entries: [String?] = []
  var stack: [Message] = []
  func append(_ text: String) {
    if text.range(of: #"^\s+at [\w.$<>]+\(.*\)$"#, options: .regularExpression) != nil { return }
    let line = text.replacingOccurrences(of: directory.path + "/", with: "")
      .replacingOccurrences(
        of: #"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d"#, with: "<date>", options: .regularExpression
      )
      .replacingOccurrences(
        of: #"\bVersion \d{4}\.\d\d\.\d\d\.\d{6}\b"#, with: "Version <build>",
        options: .regularExpression
      )
      .replacingOccurrences(
        of: #"\bin (\d+h )?(\d+min )?\d+(s|ms)\b"#, with: "in <time>", options: .regularExpression
      )
      .replacingOccurrences(
        of:
          #"\b(__DebuggerExpr__|__DebuggerModule__|_PossibleModule_|_PossibleAC_\w+_|neg_prop_)\d+"#,
        with: "$1<id>", options: .regularExpression
      )
      .replacingOccurrences(
        of: #"\b([\w.$]+)@[0-9a-f]{5,8}\b"#, with: "$1@<id>", options: .regularExpression)
    if !stack.isEmpty {
      stack[stack.count - 1].lines.append(line)
    } else if !line.trimmingCharacters(in: .whitespaces).isEmpty,
      !["Parsing file ", "Semantic processing of module ", "Linting of module "].contains(
        where: line.hasPrefix)
    {
      entries.append("| " + line)
    }
  }
  for line in output.components(separatedBy: "\n") {
    let text = line as NSString
    var offset = 0
    for match in marker.matches(in: line, range: NSRange(location: 0, length: text.length)) {
      if match.range.location > offset {
        append(
          text.substring(with: NSRange(location: offset, length: match.range.location - offset)))
      }
      offset = NSMaxRange(match.range)
      if match.range(at: 1).location != NSNotFound,
        let code = Int(text.substring(with: match.range(at: 1)))
      {
        stack.append(
          Message(
            code: code, severity: text.substring(with: match.range(at: 2)), slot: entries.count))
        entries.append(nil)
      } else {
        guard let message = stack.popLast(), match.range(at: 3).location != NSNotFound,
          message.code == Int(text.substring(with: match.range(at: 3)))
        else { throw ReplayError("Mismatched tool marker") }
        if volatile.contains(message.code) || (!model && statistics.contains(message.code)) {
          continue
        }
        let body = message.lines.joined(separator: "\n")
          .replacingOccurrences(
            of: #"install \|->\s+"[^"]*""#, with: #"install |-> "<install>""#,
            options: .regularExpression
          )
          .replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        entries[message.slot] = "\(message.code):\(message.severity) \(body)"
      }
    }
    if offset == 0 || offset < text.length { append(text.substring(from: offset)) }
  }
  guard stack.isEmpty else { throw ReplayError("Incomplete tool message") }
  return entries.compactMap { $0 }.joined(separator: "\n")
}

func normalizeFile(_ text: String, directory: URL) -> String {
  normalizationLock.lock()
  defer { normalizationLock.unlock() }
  let directories = [
    directory.path,
    directory.path.replacingOccurrences(of: "^/private", with: "", options: .regularExpression),
  ]
  return text.components(separatedBy: "\n").map { line in
    var cleaned = line
    for directory in directories {
      cleaned = cleaned.replacingOccurrences(of: directory + "/", with: "")
    }
    cleaned =
      cleaned
      .replacingOccurrences(
        of: #"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d"#, with: "<date>", options: .regularExpression
      )
      .replacingOccurrences(
        of: #"\bVersion \d{4}\.\d\d\.\d\d\.\d{6}\b"#, with: "Version <build>",
        options: .regularExpression
      )
      .replacingOccurrences(
        of: #"\bin (\d+h )?(\d+min )?\d+(s|ms)\b"#, with: "in <time>", options: .regularExpression
      )
      .replacingOccurrences(
        of:
          #"\b(__DebuggerExpr__|__DebuggerModule__|_PossibleModule_|_PossibleAC_\w+_|neg_prop_)\d+"#,
        with: "$1<id>", options: .regularExpression
      )
      .replacingOccurrences(
        of: #"\b([\w.$]+)@[0-9a-f]{5,8}\b"#, with: "$1@<id>", options: .regularExpression)
    if cleaned.range(of: #"^(\\\* Generated on ).+$"#, options: .regularExpression) != nil {
      cleaned = cleaned.replacingOccurrences(
        of: #"^(\\\* Generated on ).+$"#, with: "$1<date>", options: .regularExpression)
    }
    return cleaned
  }.joined(separator: "\n")
}
