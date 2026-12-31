/// What `@Observable`, `@Published` and SwiftUI add to a class. Code outside can watch the
/// properties, but nothing that is checked does, so telling it about a change has no effect. An
/// observer in the checked code has no description, so the function that adds it is refused.
enum SilObservation {
  /// The property that `@Observable` adds.
  static let registrar = "_$observationRegistrar"
  private static let observation = "@$s11Observation0A9RegistrarV"

  private static let published = "@$s7Combine9PublishedV"

  static let results: [String: String] = [
    "@$s7Combine9PublishedV12initialValueACyxGx_tcfC": "$0",
    "@$s7Combine9PublishedV12wrappedValueACyxGx_tcfC": "$0",
    "@$s7Combine25ObservableObjectPublisherC4sendyyF": "0",
    "@$s7Combine25ObservableObjectPublisherCACycfC": "0",
    "@$s7Combine18PassthroughSubjectCACyxq_GycfC": "0",
    "@$s7Combine18PassthroughSubjectCACyxq_Gycfc": "0",
    // A task that is compared or stored keeps its number. `@Observable` compares each new value.
    "@$sScT2eeoiySbScTyxq_G_ABtFZ": "($0 = $1)",
  ]

  /// The value of a call that only tells code outside about a change.
  static func result(_ symbol: String) -> String? {
    if let known = results[symbol] { return known }
    let isNotice =
      ["ACycfC", "6access_", "7willSet_", "6didSet_"].contains {
        symbol.hasPrefix(observation + $0)
      }
    // The publisher that an ObservableObject gets by itself.
    let isPublisher =
      symbol.hasPrefix("@$s7Combine16ObservableObjectP") && symbol.hasSuffix("objecteF0AEvg")
    return isNotice || isPublisher || isEvent(symbol) || isAnimation(symbol) ? "0" : nil
  }

  /// A subject drops what it is sent when nothing subscribes to it.
  static func isSubject(_ type: String) -> Bool { type.hasPrefix("PassthroughSubject<") }

  static func isEvent(_ symbol: String) -> Bool {
    symbol.hasPrefix("@$s7Combine18PassthroughSubjectC4send")
      || symbol == "@$s7Combine7SubjectPAAyt6OutputRtzrlE4sendyyF"
  }

  /// How `@Published` reaches the property of the object that holds it.
  enum Access { case get, set, modify }

  static func access(_ symbol: String) -> Access? {
    guard symbol.hasPrefix(published + "18_enclosingInstance") else { return nil }
    if symbol.hasSuffix("luigZ") { return .get }
    if symbol.hasSuffix("luisZ") { return .set }
    return symbol.hasSuffix("luiMZ") ? .modify : nil
  }

  /// The place, from the last argument, of the closure that the call runs once at once.
  static func closurePlace(_ symbol: String) -> Int? {
    if symbol.hasPrefix(observation + "12withMutation") { return 1 }
    return symbol == "@$s7SwiftUI13withAnimationyxAA0D0VSg_xyKXEtKlF" ? 0 : nil
  }

  /// A kind of animation, which has no effect on what is checked.
  private static func isAnimation(_ symbol: String) -> Bool {
    symbol.hasPrefix("@$s7SwiftUI9AnimationV") && !symbol.contains("2ee")
      && (symbol.hasSuffix("ACvgZ") || symbol.contains("ACSd") && symbol.hasSuffix("FZ"))
  }

  static func isDescribed(_ symbol: String) -> Bool {
    result(symbol) != nil || closurePlace(symbol) != nil || access(symbol) != nil
  }
}

/// Whether the compiler printed a function that `@Observable` wrote. The macro leaves out each one
/// that the class has already, so a function with the same name can also be the user's. Since Swift
/// 6.2 the macro's generic parameters have names that nobody can write.
func isWrittenByObservable(_ declaration: String) -> Bool {
  let line = declaration.trimmingCharacters(in: .whitespaces)
    .replacingOccurrences(of: "nonisolated final func", with: "nonisolated func")
  return line.contains("ObservablefMm")
    || line.hasPrefix("internal nonisolated func access<Member>(keyPath: ")
    || line.hasPrefix("internal nonisolated func withMutation<Member, MutationResult>(")
}

extension SilModule {
  /// Whether `@Observable` wrote the function for its own use.
  func isMadeForObservation(_ function: SilFunction) -> Bool {
    observationFunctions.contains(function.name.prefix { $0 != "<" } + "")
  }

  /// Whether `@Observable` wrote this function, which says if a new value differs from the last one.
  /// The setter stores the value in both cases, and only its notices depend on the answer.
  func comparesForNotice(_ function: SilFunction?) -> Bool {
    let name = function?.name.replacingOccurrences(of: "specialized ", with: "")
    return name?.contains(".shouldNotifyObservers<") == true
      && function.map(isMadeForObservation) == true
  }

  /// Gives the storage behind each `@Observable` and `@Published` property the name and the type of
  /// the property. `modifiers` are those of the variables, and `storage` has the variables that
  /// a property of `@Observable` keeps its value in.
  mutating func nameObservedStorage(
    _ modifiers: [String: Set<Substring>], storage: Set<String>
  ) {
    var renamed: [String: String] = [:]
    for (owner, nominal) in nominals.declared where nominal.kind == .object {
      var fields: [(name: String, type: String)] = []
      let isObservable = nominal.fields.contains { $0.name == SilObservation.registrar }
      for field in nominal.fields where field.name != SilObservation.registrar {
        let name = String(field.name.dropFirst())
        let own = modifiers["\(owner).\(name)"]
        let isPublished =
          own?.contains("@Published") == true && field.type.hasPrefix("Published<")
        guard field.name.hasPrefix("_"),
          isPublished || isObservable && storage.contains("\(owner).\(field.name)"), let own
        else {
          fields.append(field)
          continue
        }
        fields.append((name, isPublished ? silArguments(field.type)[0] : field.type))
        if isPublished { nominals[owner]?.publishedFields.append(name) }
        renamed["#\(owner)._\(name)"] = "#\(owner).\(name)"
        let isProtected = !own.isDisjoint(with: [
          "private", "fileprivate", "private(set)", "fileprivate(set)",
        ])
        nominals[owner]?.protectedFields.remove("_" + name)
        if isProtected { nominals[owner]?.protectedFields.insert(name) }
      }
      nominals[owner]?.fields = fields
    }
    guard !renamed.isEmpty else { return }
    for function in functions.values {
      for (index, line) in function.lines.enumerated() where line.contains("._") {
        let text = renameStorage(String(line), renamed)
        if text != line { function.lines[index] = text[...] }
      }
    }
  }
}

private func renameStorage(_ line: String, _ names: [String: String]) -> String {
  let parts = line.split(separator: "#", omittingEmptySubsequences: false)
  return parts.enumerated().map { index, part in
    guard index > 0 else { return String(part) }
    let path = part.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." || $0 == "$" }
    let name = names["#\(path)"] ?? "#\(path)"
    return name + part.dropFirst(path.count)
  }.joined()
}
