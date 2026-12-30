import Foundation

public struct SwiftSourceFileError: Error, CustomStringConvertible {
  public let path: String
  public let line: Int
  public let column: Int
  public let message: String

  public var description: String { "\(path):\(line):\(column): \(message)" }
}

/// Compiles several Swift files of one model together without import statements.
public enum SwiftMultiFileCompiler {
  public static func moduleName(for paths: [String]) -> String {
    let model = paths.first { $0.hasSuffix(".tla.swift") } ?? paths[0]
    let name = (model as NSString).lastPathComponent
    if name.hasSuffix(".tla.swift") { return String(name.dropLast(10)) }
    if name.hasSuffix(".swift") { return (name as NSString).deletingPathExtension }
    return name
  }

  public static func compile(
    paths: [String], moduleName: String? = nil, calls: Int = 2
  ) throws -> Contract {
    precondition(!paths.isEmpty)
    let modelPath = paths.first { $0.hasSuffix(".tla.swift") } ?? paths[0]
    var pieces: [(path: String, text: String, startLine: Int)] = []
    var parsedFiles: [(path: String, program: SwiftSourceProgram)] = []
    var allStateNames = Set<String>()
    var allHelpers: [String: SwiftSourceFunction] = [:]
    var hiddenFunctions = Set<String>()
    var combined = ""
    var nextLine = 1
    for path in paths {
      let original: String
      do {
        original = try String(contentsOfFile: path, encoding: .utf8)
      } catch {
        throw SwiftSourceFileError(
          path: path, line: 1, column: 1,
          message: "cannot read \(path): \(error.localizedDescription)")
      }
      let program: SwiftSourceProgram
      do {
        program = try SwiftSourceParser.parse(original)
      } catch let error as SwiftSourceError {
        throw SwiftSourceFileError(
          path: path, line: error.line, column: error.column, message: error.message)
      }
      parsedFiles.append((path, program))
      allStateNames.formUnion(program.variables.map(\.name))
      for function in program.functions where allHelpers[function.name] == nil {
        allHelpers[function.name] = function
      }
      if path != modelPath {
        for function in program.functions where !function.isPrivate {
          hiddenFunctions.insert(function.name)
        }
      }
      pieces.append((path, original, nextLine))
      combined += original
      if !original.hasSuffix("\n") { combined += "\n" }
      nextLine = combined.components(separatedBy: "\n").count
    }
    var hiddenActions: [(name: String, path: String, line: Int)] = []
    for (path, program) in parsedFiles where path != modelPath {
      for function in program.functions
      where !function.isPrivate && function.returnType != .bool
        && SwiftSourceCompiler.containsStateMutation(
          function.body, stateNames: allStateNames, helpers: allHelpers,
          locals: Set(function.parameters.map(\.name)))
      {
        hiddenActions.append((function.name, path, function.line))
      }
    }
    func locate(_ line: Int) -> (path: String, line: Int) {
      let found = pieces.last { $0.startLine <= line } ?? pieces[0]
      return (found.path, max(1, line - found.startLine + 1))
    }
    let name = moduleName ?? self.moduleName(for: paths)
    let directory = URL(fileURLWithPath: paths[0]).deletingLastPathComponent()
    do {
      var contract = try SwiftSourceCompiler.compile(
        source: combined, moduleName: name, sourceDirectory: directory, calls: calls,
        hiddenFunctions: hiddenFunctions)
      for action in hiddenActions {
        contract.notes.append(
          "TLA-swift does not run `\(action.name)` from \((action.path as NSString).lastPathComponent):\(action.line) as an action: only functions declared in the model file become actions; call it from a model action or move it to \((modelPath as NSString).lastPathComponent)"
        )
      }
      return contract
    } catch let error as SwiftSourceError {
      let place = locate(error.line)
      throw SwiftSourceFileError(
        path: place.path, line: place.line, column: error.column, message: error.message)
    } catch let error as ContractError {
      throw SwiftSourceFileError(
        path: paths[0], line: 1, column: 1, message: "\(error)")
    }
  }
}
