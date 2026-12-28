import Foundation

// Swift String equality folds canonically equivalent spellings. Source offsets need exact bytes.
final class ParsedSources {
  var modules: [Data: [SyntaxModule]] = [:]
  var tokens: [Data: [SyntaxToken]] = [:]
}
