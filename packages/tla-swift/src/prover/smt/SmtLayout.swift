/// tla-ts src/prover/smt/layout.ts

private enum Sexp {
  case atom(String)
  case list([Sexp])
}

private func toDoc(_ docs: [Doc]) -> Doc {
  docs.map { .doc($0) }
}

private func parseSexp(_ command: String) -> Sexp? {
  let units = Array(command.utf8)
  var stack: [[Sexp]] = [[]]
  var index = 0
  while index < units.count {
    let unit = units[index]
    if unit == 124 {
      let close = units[(index + 1)...].firstIndex(of: 124)
      if let close = close {
        let token = String(decoding: units[index...close], as: UTF8.self)
        if !stack.isEmpty { stack[stack.count - 1].append(.atom(token)) }
        index = close + 1
      } else {
        index += 1
      }
      continue
    }
    if unit == 40 || unit == 41 {
      if unit == 40 {
        stack.append([])
      } else {
        let done = stack.popLast() ?? []
        if !stack.isEmpty { stack[stack.count - 1].append(.list(done)) }
      }
      index += 1
      continue
    }
    if unit == 9 || unit == 10 || unit == 11 || unit == 12 || unit == 13 || unit == 32 {
      index += 1
      continue
    }
    let start = index
    while index < units.count && units[index] != 9 && units[index] != 10 && units[index] != 11
      && units[index] != 12 && units[index] != 13 && units[index] != 32 && units[index] != 40
      && units[index] != 41 && units[index] != 124
    {
      index += 1
    }
    let token = String(decoding: units[start..<index], as: UTF8.self)
    if !stack.isEmpty { stack[stack.count - 1].append(.atom(token)) }
  }
  return stack.first?.first
}

private func printFlat(_ sexp: Sexp) -> String {
  switch sexp {
  case .atom(let value):
    return value
  case .list(let items):
    return "(" + items.map(printFlat).joined(separator: " ") + ")"
  }
}

private func printSexpr(_ docs: Doc...) -> Doc {
  [.doc(format("@[<hov2>(")), .doc(toDoc(docs)), .doc(format("@])"))]
}

private func printBox(_ doc: Doc) -> Doc {
  format("@[<hov0>%a@]", doc)
}

private func printSpaced(_ docs: [Doc]) -> [Doc] {
  docs.enumerated().flatMap { index, doc in index == 0 ? [doc] : [format("@ "), doc] }
}

private func getList(_ sexp: Sexp?) -> [Sexp] {
  if case .list(let items)? = sexp { return items }
  return []
}

private func getSexp(_ items: [Sexp], _ index: Int) -> Sexp? {
  index >= 0 && index < items.count ? items[index] : nil
}

private func printAttributes(_ attributes: [Sexp]) -> [Doc] {
  var result: [Doc] = []
  for index in attributes.indices {
    if index % 2 == 1 { continue }
    let attribute = attributes[index]
    let value = index + 1 < attributes.count ? attributes[index + 1] : .atom("")
    if case .atom(":pattern") = attribute {
      result.append(
        toDoc([text(":pattern "), printSexpr(toDoc(printSpaced(getList(value).map(printTerm))))]))
    } else {
      result.append(text("\(printFlat(attribute)) \(printFlat(value))"))
    }
  }
  return result
}

private func printTerm(_ sexp: Sexp) -> Doc {
  printBox(printExpression(sexp))
}

private func printExpression(_ sexp: Sexp) -> Doc {
  if case .atom(let value) = sexp { return text(value) }
  let items = getList(sexp)
  guard let first = items.first else { return printSexpr() }
  let head = printFlat(first)
  let args = Array(items.dropFirst())
  if head == "forall" || head == "exists" {
    return printSexpr(
      text(head),
      format("@ "),
      printSexpr(
        toDoc(printSpaced(getList(getSexp(args, 0)).map { binding in text(printFlat(binding)) }))),
      format("@ "),
      printTerm(getSexp(args, 1) ?? .atom(""))
    )
  }
  if head == "let" {
    return printSexpr(
      text("let "),
      printSexpr(
        toDoc(
          printSpaced(
            getList(getSexp(args, 0)).map { binding in
              let parts = getList(binding)
              return toDoc([
                text("(\(printFlat(getSexp(parts, 0) ?? .atom(""))) "),
                printExpression(getSexp(parts, 1) ?? .atom("")),
                text(")"),
              ])
            }))
      ),
      format("@ "),
      printTerm(getSexp(args, 1) ?? .atom(""))
    )
  }
  if head == "!" {
    return printSexpr(
      text("!"),
      format("@ "),
      printTerm(getSexp(args, 0) ?? .atom("")),
      format("@ "),
      toDoc(printSpaced(printAttributes(Array(args.dropFirst()))))
    )
  }
  return printSexpr(text(head), format("@ "), toDoc(printSpaced(args.map(printTerm))))
}

func layOutCommand(_ command: String) -> String {
  let sexp = getList(parseSexp(command))
  if case .atom("declare-fun")? = sexp.first {
    return renderDoc(
      printSexpr(
        text("declare-fun \(printFlat(getSexp(sexp, 1) ?? .atom(""))) ("),
        toDoc(printSpaced(getList(getSexp(sexp, 2)).map { sort in text(printFlat(sort)) })),
        text(") \(printFlat(getSexp(sexp, 3) ?? .atom("")))")
      )
    )
  }
  if case .atom("assert")? = sexp.first {
    return renderDoc(
      printSexpr(text("assert"), format("@ "), printTerm(getSexp(sexp, 1) ?? .atom(""))))
  }
  return command
}
