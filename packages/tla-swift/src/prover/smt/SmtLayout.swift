import Foundation

indirect enum SmtSexp: Equatable {
  case atom(String)
  case list([SmtSexp])
}

private func parseSexp(_ command: String) -> SmtSexp? {
  let pattern = "\\|[^|]*\\||[()]|[^\\s()|]+"
  guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
  let ns = command as NSString
  let matches = regex.matches(in: command, range: NSRange(location: 0, length: ns.length))
  let tokens = matches.map { ns.substring(with: $0.range) }
  var stack: [[SmtSexp]] = [[]]
  for token in tokens {
    if token == "(" {
      stack.append([])
      continue
    }
    if token == ")" {
      let done = stack.popLast() ?? []
      if !stack.isEmpty { stack[stack.count - 1].append(.list(done)) }
      continue
    }
    stack[stack.count - 1].append(.atom(token))
  }
  return stack[0].first
}

private func printFlat(_ sexp: SmtSexp) -> String {
  switch sexp {
  case .atom(let text): return text
  case .list(let items): return "(" + items.map(printFlat).joined(separator: " ") + ")"
  }
}

private func printSexpr(_ docs: [Doc]) -> Doc {
  .group([format("@[<hov2>(")] + docs + [format("@])")])
}

private func printBox(_ doc: Doc) -> Doc {
  format("@[<hov0>%a@]", doc)
}

private func printSpaced(_ docs: [Doc]) -> [Doc] {
  docs.enumerated().flatMap { index, doc in
    index == 0 ? [doc] : [format("@ "), doc]
  }
}

private func getList(_ sexp: SmtSexp?) -> [SmtSexp] {
  if case .list(let items)? = sexp { return items }
  return []
}

private func printAttributes(_ attributes: [SmtSexp]) -> [Doc] {
  var result: [Doc] = []
  var index = 0
  while index < attributes.count {
    if index % 2 == 1 {
      index += 1
      continue
    }
    let attribute = attributes[index]
    let value = index + 1 < attributes.count ? attributes[index + 1] : .atom("")
    if attribute == .atom(":pattern") {
      result.append(
        .group([
          text(":pattern "),
          printSexpr(printSpaced(getList(value).map(printTerm))),
        ]))
    } else {
      result.append(text("\(printFlat(attribute)) \(printFlat(value))"))
    }
    index += 1
  }
  return result
}

private func printTerm(_ sexp: SmtSexp) -> Doc {
  printBox(printExpression(sexp))
}

private func printExpression(_ sexp: SmtSexp) -> Doc {
  if case .atom(let value) = sexp { return text(value) }
  let items: [SmtSexp]
  if case .list(let list) = sexp { items = list } else { items = [] }
  guard let first = items.first else { return text("") }
  let head = printFlat(first)
  let args = Array(items.dropFirst())
  if head == "forall" || head == "exists" {
    return printSexpr([
      text(head),
      format("@ "),
      printSexpr(
        printSpaced(
          getList(args.first).map { binding in text(printFlat(binding)) })),
      format("@ "),
      printTerm(args.count > 1 ? args[1] : .atom("")),
    ])
  }
  if head == "let" {
    return printSexpr([
      text("let "),
      printSexpr(
        printSpaced(
          getList(args.first).map { binding in
            let parts = getList(binding)
            let firstPart = parts.first ?? .atom("")
            let secondPart = parts.count > 1 ? parts[1] : .atom("")
            return .group([
              text("(\(printFlat(firstPart)) "), printExpression(secondPart), text(")"),
            ])
          })),
      format("@ "),
      printTerm(args.count > 1 ? args[1] : .atom("")),
    ])
  }
  if head == "!" {
    return printSexpr([
      text("!"),
      format("@ "),
      printTerm(args.first ?? .atom("")),
      format("@ "),
      .group(printSpaced(printAttributes(Array(args.dropFirst())))),
    ])
  }
  return printSexpr([
    text(head), format("@ "), .group(printSpaced(args.map(printTerm))),
  ])
}

func layOutCommand(_ command: String) -> String {
  let sexp = getList(parseSexp(command))
  guard let first = sexp.first else { return command }
  let head = printFlat(first)
  if head == "declare-fun" {
    let name = sexp.count > 1 ? printFlat(sexp[1]) : ""
    let sorts = sexp.count > 2 ? getList(sexp[2]) : []
    let sort = sexp.count > 3 ? printFlat(sexp[3]) : ""
    return renderDoc(
      printSexpr([
        text("declare-fun \(name) ("),
        .group(printSpaced(sorts.map { text(printFlat($0)) })),
        text(") \(sort)"),
      ]))
  }
  if head == "assert" {
    return renderDoc(
      printSexpr([
        text("assert"), format("@ "), printTerm(sexp.count > 1 ? sexp[1] : .atom("")),
      ]))
  }
  return command
}
