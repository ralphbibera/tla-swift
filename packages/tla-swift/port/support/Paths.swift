/// tla-ts src/paths.ts, without its Windows paths.

func getParentDirectory(_ path: String) -> String {
  let end = path.lastIndex(of: "/") ?? path.startIndex
  let root = path.isEmpty ? path.startIndex : path.index(after: path.startIndex)
  return String(path[..<max(end, root)])
}
