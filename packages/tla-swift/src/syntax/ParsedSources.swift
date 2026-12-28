import Foundation

// Swift String equality folds canonically equivalent spellings. Source offsets need exact bytes.
final class ParsedSources {
  let standard: StandardSources?

  init(standard: StandardSources?) {
    self.standard = standard
  }

  var modules: [Data: [SyntaxModule]] = [:]
  var tokens: [Data: [SyntaxToken]] = [:]
}

// One serial CLI process owns these value snapshots. Syntax and semantic nodes stay in the check.
package final class StandardSources {
  let sources = Set(CORE_STANDARD_MODULES.values.map { Data($0.utf8) })
  var tokens: [Data: [SyntaxToken]] = [:]
  var orderTokens: [Data: [OrderToken]] = [:]
  var files: [String: SourceFile] = [:]

  package init() {}
}
