import Foundation

func hasSanyStandardModule(_ name: String, version: String = "master") -> Bool {
  version == "1.7.4"
    ? SANY_174_STANDARD_MODULE_NAMES.contains(name)
    : SANY_STANDARD_MODULE_NAMES.contains(name)
}

func getSanyStandardModuleText(_ name: String, version: String = "master") -> String? {
  if version != "1.7.4" {
    if let core = CORE_STANDARD_MODULES[name] { return core }
    guard SANY_STANDARD_MODULE_NAMES.contains(name) else { return nil }
  } else if !SANY_174_STANDARD_MODULE_NAMES.contains(name) {
    return nil
  }
  return getSanyStandardModules(version: version)[name]
}

private let standardHeaderRegex = try! NSRegularExpression(
  pattern: "^-{4,} MODULE ([A-Za-z0-9_]+) -{4,}")

private func getNonCoreStandardModuleName(_ text: String) -> String? {
  guard text.count >= 40, text.unicodeScalars.first == "-" else { return nil }
  let range = NSRange(location: 0, length: (text as NSString).length)
  guard let match = standardHeaderRegex.firstMatch(in: text, range: range),
    let nameRange = Range(match.range(at: 1), in: text)
  else { return nil }
  let name = String(text[nameRange])
  guard SANY_STANDARD_MODULE_NAMES.contains(name), CORE_STANDARD_MODULES[name] == nil else {
    return nil
  }
  return name
}

private let coreStoredTokensByText: [String: String] = Dictionary(
  uniqueKeysWithValues: CORE_STANDARD_MODULES.map { entry in
    (entry.value, CORE_STANDARD_TOKENS[entry.key] ?? "")
  })

private let storedTokensByText: [String: String]? = {
  var map: [String: String] = [:]
  for entry in SANY_STANDARD_MODULES {
    if let token = STANDARD_TOKENS[entry.key] { map[entry.value] = token }
  }
  return map
}()

private let storedTextsByText: [String: String]? = {
  var map: [String: String] = [:]
  for entry in SANY_STANDARD_MODULES {
    if let text = STANDARD_TEXTS[entry.key] { map[entry.value] = text }
  }
  return map
}()

func getStoredStandardTokens(_ text: String) -> String? {
  guard text.count >= 40, text.unicodeScalars.first == "-" else { return nil }
  if let core = coreStoredTokensByText[text] { return core }
  guard getNonCoreStandardModuleName(text) != nil else { return nil }
  return storedTokensByText?[text]
}

func getStoredStandardTexts(_ text: String) -> String? {
  guard getNonCoreStandardModuleName(text) != nil else { return nil }
  return storedTextsByText?[text]
}
