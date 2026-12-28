let constantLevel = 0
let variableLevel = 1
let actionLevel = 2
let temporalLevel = 3

struct SanyLocation: Equatable, Hashable {
  let file: String
  let beginLine: Int
  let beginColumn: Int
  let endLine: Int
  let endColumn: Int
}

func formatSanyLocation(_ location: SanyLocation) -> String {
  if location.beginLine == 0 && location.beginColumn == 0 && location.endLine == 0
    && location.endColumn == 0
  {
    return "In module \(location.file)"
  }
  return
    "line \(location.beginLine), col \(location.beginColumn) to line \(location.endLine), col \(location.endColumn) of module \(location.file)"
}
