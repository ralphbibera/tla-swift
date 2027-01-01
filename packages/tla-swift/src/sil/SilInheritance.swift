/// Marks the second of two methods that SIL gives the same name, such as `f(a:)` and `f(b:)`.
let silSecondEntry = " again"

/// The method that a thunk in the table of a class passes a call on to.
private func silThunkTarget(_ function: SilFunction?) -> String? {
  guard let name = function?.name, name.hasPrefix("vtable thunk for "),
    let mark = name.range(of: " dispatching to ")
  else { return nil }
  return String(name[mark.upperBound...])
}

/// Whether two types of a method have their optionals in the same places. Swift needs no thunk
/// between an object and an optional one, because both are one pointer.
func hasSameOptionals(_ first: String, _ second: String) -> Bool {
  func places(_ type: String) -> [Bool] {
    let result = type.range(of: " -> ", options: .backwards).map { String(type[$0.upperBound...]) }
    return (SilTranslator.parameterTypes(type) + [result ?? ""]).map {
      removeAttributes($0).type.hasPrefix("Optional<")
    }
  }
  return places(first) == places(second)
}

extension SilModule {
  /// Puts the stored properties of its superclasses before those of each class.
  mutating func inheritFields() {
    let classes = nominals.declared.filter { $0.value.kind == .object }
    // A class can't see a private property of its superclass, so it can use the name again.
    for (name, nominal) in classes where !nominal.hasInheritedFields {
      for parent in superclasses(name).dropFirst() {
        for (field, _) in nominal.fields
        where nominals[parent]?.fields.contains(where: { $0.name == field }) == true {
          nominals[parent]?.renamedFields[field] =
            "\(parent.replacingOccurrences(of: ".", with: "_"))_\(field)"
        }
      }
    }
    for (name, _) in classes {
      guard let nominal = nominals[name], !nominal.hasInheritedFields else { continue }
      nominals[name]?.fields = nominal.fields.map {
        (nominal.renamedFields[$0.name] ?? $0.name, $0.type)
      }
    }
    for (name, _) in classes { inherit(name) }
    inheritConformances()
  }

  /// A class conforms to the protocols of its superclasses with their witnesses.
  private mutating func inheritConformances() {
    for (name, nominal) in nominals.declared where nominal.kind == .object {
      for parent in superclasses(name).dropFirst() {
        dispatch.conformances[name, default: []].formUnion(dispatch.conformances[parent] ?? [])
      }
      for (requirement, targets) in dispatch.methods
      where !targets.contains(where: { $0.tag == name }) {
        let parent = superclasses(name).lazy.compactMap { parent in
          targets.first { $0.tag == parent }
        }.first
        if let parent {
          dispatch.methods[requirement]?.append(SilTarget(tag: name, symbol: parent.symbol))
        }
      }
    }
  }

  private mutating func inherit(_ name: String) {
    guard var nominal = nominals[name], !nominal.hasInheritedFields,
      let parent = nominal.superclass,
      let first = nominals[parent], first.kind == .object
    else { return }
    nominal.hasInheritedFields = true
    nominals[name] = nominal
    inherit(parent)
    guard let superclass = nominals[parent] else { return }
    nominal.layoutRefusal = superclass.layoutRefusal
    if !superclass.generics.isEmpty, !superclass.fields.isEmpty {
      nominal.layoutRefusal = "\(name) inherits from \(parent), which is generic"
    }
    for field in superclass.fields {
      nominal.fieldOwners[field.name] = superclass.fieldOwners[field.name] ?? parent
    }
    nominal.fields = superclass.fields + nominal.fields
    nominal.publishedFields = superclass.publishedFields + nominal.publishedFields
    nominal.protectedFields.formUnion(superclass.protectedFields)
    nominal.constantFields.formUnion(superclass.constantFields)
    nominals[name] = nominal
  }

  /// A class and the classes that it inherits from, nearest first.
  func superclasses(_ name: String) -> [String] {
    var found = [name]
    while let next = nominals[found[found.count - 1]]?.superclass, !found.contains(next),
      nominals[next]?.kind == .object
    {
      found.append(next)
    }
    return found
  }

  /// A class and the classes that inherit from it.
  func subclasses(_ name: String) -> [String] {
    [name]
      + nominals.declared.map(\.key).filter { $0 != name && superclasses($0).contains(name) }
  }

  /// Properties that only objects of a subclass have, and that lead to other objects.
  func hiddenHolders(_ type: String, _ readable: Set<String>) -> [String] {
    subclasses(type).dropFirst().flatMap { name -> [String] in
      (nominals[name]?.fields ?? []).compactMap { field in
        let owner = nominals[name]?.fieldOwners[field.name] ?? name
        guard owner == name, readable.contains("\(name).\(field.name).getter"),
          let inside = findObject(in: field.type, nominals)
        else { return nil }
        return "code outside that calls a method of the \(inside) in \(name).\(field.name)"
      }
    }
  }

  func hasInheritance(_ name: String) -> Bool {
    superclasses(name).count > 1 || subclasses(name).count > 1
  }

  /// The class whose declaration or extension a method or accessor is in.
  func classOf(_ function: SilFunction) -> String? {
    function.name.hasPrefix("static ") ? nil : classOf(named: function.name)
  }

  private func classOf(named full: String) -> String? {
    let path = full.hasPrefix("static ") ? full.dropFirst(7) : full[...]
    let name = path.prefix { !"(<".contains($0) }
    guard let dot = name.lastIndex(of: ".") else { return nil }
    var owner = String(name[..<dot])
    if nominals[owner] == nil, let dot = owner.lastIndex(of: ".") { owner = String(owner[..<dot]) }
    return nominals[owner]?.kind == .object ? owner : nil
  }

  /// The classes under `type` whose objects run this function when code calls the method.
  func receivers(of function: SilFunction, under type: String) -> [String] {
    guard let owner = classOf(function) else { return [] }
    let table = nominals[owner]?.methods ?? [:]
    let keys = table.filter { $0.value == function.symbol }.keys.sorted()
    let thunks = table.filter { silThunkTarget(functions[$0.value]) == function.name }.keys.sorted()
    let key = keys.first ?? thunks.first
    return subclasses(type).filter { name in
      guard superclasses(name).contains(owner) else { return false }
      // Code calls a method that is in no table, such as a final one, directly.
      guard let key else { return true }
      return nominals[name]?.methods[key] == table[key]
    }
  }

  /// The function that each class of the program runs for a method, or none when SIL doesn't say
  /// which method it is.
  func implementations(_ method: String) -> [SilTarget] {
    guard let owner = receiverClass(method), let key = tableKey(method, in: owner) else {
      return []
    }
    return subclasses(owner).sorted().compactMap { name in
      nominals[name]?.methods[key].map { SilTarget(tag: name, symbol: $0) }
    }
  }

  /// Every function that a call of the method could run, also when SIL names more than one.
  func possibleImplementations(_ method: String) -> [String] {
    let known = implementations(method)
    guard known.isEmpty, let owner = receiverClass(method) else { return known.map(\.symbol) }
    let member = memberName(method, in: owner)
    return subclasses(owner).flatMap { name in
      (nominals[name]?.methods ?? [:]).filter { entry in
        guard let own = receiverClass(entry.key) else { return false }
        return memberName(entry.key, in: own) == member
      }.values.sorted()
    }
  }

  private func receiverClass(_ method: String) -> String? {
    var path = method.prefix { $0 != ":" && $0 != "!" }
    while let dot = path.lastIndex(of: ".") {
      path = path[..<dot]
      if nominals[String(path)]?.kind == .object { return String(path) }
    }
    return nil
  }

  private func memberName(_ method: String, in owner: String) -> Substring {
    method.dropFirst(owner.count + 1).prefix { $0 != ":" }
  }

  /// The table of a class names an override after the method that it overrides, unless the override
  /// has other types or can be seen from more places. A call names the method that it sees.
  private func tableKey(_ method: String, in owner: String) -> String? {
    guard let table = nominals[owner]?.methods else { return nil }
    if table[method] != nil { return table[method + silSecondEntry] == nil ? method : nil }
    let member = String(memberName(method, in: owner))
    let found = table.keys.filter { key in
      guard let own = receiverClass(key), own != owner, memberName(key, in: own) == member,
        let target = table[key].flatMap({ functions[$0] })
      else { return false }
      return classOf(named: silThunkTarget(target) ?? target.name) == owner
    }
    guard found.count > 1 else { return found.first }
    // One method can stand under the names of several that it overrides, the nearest one first.
    let names = Set(
      found.compactMap { table[$0].flatMap { functions[$0] } }.map {
        silThunkTarget($0) ?? $0.name
      })
    let owners = Set(found.compactMap(receiverClass))
    let isOneMethod =
      names.count == 1 && owners.count == found.count
      && Set(found.map { $0.dropFirst((receiverClass($0) ?? "").count) }.map { types(String($0)) })
        .count == 1
    if isOneMethod {
      return superclasses(owner).lazy.compactMap { name in
        found.first { self.receiverClass($0) == name }
      }.first
    }
    func types(_ key: String) -> String? {
      let plain = key.replacingOccurrences(of: silSecondEntry, with: "")
      return plain.range(of: ") -> ").map { String(plain[$0.upperBound...]) }
    }
    let same = found.filter { types($0) == types(method) }
    return same.count == 1 ? same[0] : nil
  }

  /// What a static function or init gets as its type.
  func metatypeValue(_ metatype: String) -> String {
    let name = String(metatype.dropLast(".Type".count))
    return hasInheritance(name) ? "\"\(name)\"" : "0"
  }

  /// Static functions that do something else when code calls them on a subclass.
  func metatypeLimits(_ functions: [SilFunction]) -> [String] {
    functions.filter { function in
      function.name.hasPrefix("static ")
        && silParameters(function).last.map {
          isSilMetatype($0.type) && subclasses(String($0.type.dropLast(".Type".count))).count > 1
        } == true
        && function.blocks.flatMap(\.instructions).contains {
          silLookedUpMethod($0)?.contains(".Type) -> ") == true
        }
    }.map { "code outside that calls \($0.name.dropFirst("static ".count)) on a subclass" }
  }

  /// The convenience inits of superclasses with which code outside can make an object of a class.
  func inheritedInits(_ name: String) -> [String] {
    var found: [String] = []
    for (child, parent) in zip(superclasses(name), superclasses(name).dropFirst()) {
      guard nominals[child]?.inheritsInits == true else { break }
      found += declarations.filter {
        $0.owner == parent && !$0.isPrivate && $0.text.contains("convenience init")
      }.compactMap { declaredName($0.text) }.map {
        "\(name).\($0), which it inherits from \(parent)"
      }
    }
    return found
  }
}
