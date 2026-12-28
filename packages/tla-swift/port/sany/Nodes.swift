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
