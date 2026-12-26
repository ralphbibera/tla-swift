import Foundation
import TLA

private let usage = """
  Usage: tla file.tla|file.swift [-config file.cfg] [-seed n] [-tool] [-deadlock] [-continue] [-nowarning]
    -config     Use this configuration instead of the module's sibling .cfg file
    -seed       Use this seed for the Randomization and RandomElement operators
    -tool       Emit TLC tool messages
    -deadlock   Disable deadlock checking
    -continue   Continue after a violation
    -nowarning  Suppress warnings

  A .swift file is compiled to TLA+ and checked in memory. Swift source errors are
  reported with file, line and column.
  """

private func fail(_ message: String, status: Int32 = 255) -> Never {
  FileHandle.standardError.write(Data("Error: \(message)\n".utf8))
  exit(status)
}

private func describe(_ error: ContractError) -> String {
  switch error {
  case .missingVariables: return "the Swift source declares no state variables"
  case .missingActions: return "the Swift source declares no action functions"
  case .invalidName(let name): return "invalid TLA+ name '\(name)'"
  case .duplicateName(let name): return "duplicate TLA+ name '\(name)'"
  case .unknownVariable(let name): return "unknown variable '\(name)'"
  case .nonconstantInitialValue(let name): return "initial value of '\(name)' is not constant"
  }
}

private func checkSwift(_ path: String, options: CheckOptions, reporter: Reporter) -> Int32 {
  do {
    let contract = try SwiftSourceCompiler.compile(file: URL(fileURLWithPath: path))
    return try contract.check(reporter: reporter, options: options)
  } catch let error as SwiftSourceError {
    fail("\(path):\(error.line):\(error.column): \(error.message)")
  } catch let error as ContractError {
    fail("\(path):1:1: \(describe(error))")
  } catch {
    fail("\(path):1:1: \(error)")
  }
}

private func run() -> Int32 {
  let arguments = Array(CommandLine.arguments.dropFirst())
  if arguments.first == "tlapm" {
    return Int32(runTlapm(Array(arguments.dropFirst())))
  }
  var options = CheckOptions()
  let reporter = Reporter { print($0, terminator: "") }
  var modulePath: String?
  var configPath: String?
  var iterator = arguments.dropFirst().makeIterator()
  while let argument = iterator.next() {
    switch argument {
    case "-help", "--help", "-h":
      print(usage)
      return 0
    case "-config":
      guard configPath == nil, let path = iterator.next(), !path.hasPrefix("-") else {
        fail("Expected one configuration file after -config.\n\(usage)")
      }
      configPath = path
    case "-seed":
      guard let text = iterator.next(), let seed = Int64(text) else {
        fail("Expected an integer seed after -seed.\n\(usage)")
      }
      options.seed = seed
    case "-tool": reporter.isToolMode = true
    case "-deadlock": options.checksDeadlock = false
    case "-continue": options.continuesAfterViolation = true
    case "-nowarning": reporter.showsWarnings = false
    default:
      guard !argument.hasPrefix("-"), modulePath == nil else {
        fail("Unexpected argument \(argument).\n\(usage)")
      }
      modulePath = argument
    }
  }
  guard let modulePath else { fail("Missing module.\n\(usage)") }
  if modulePath.hasSuffix(".swift") {
    guard configPath == nil else {
      fail("A Swift source file is checked with its generated configuration; -config is not supported.")
    }
    return checkSwift(modulePath, options: options, reporter: reporter)
  }
  let module = URL(fileURLWithPath: modulePath.hasSuffix(".tla") ? modulePath : modulePath + ".tla")
  let directory = module.deletingLastPathComponent()
  let base = module.deletingPathExtension()
  let config = configPath.map { URL(fileURLWithPath: $0.hasSuffix(".cfg") ? $0 : $0 + ".cfg") }
    ?? base.appendingPathExtension("cfg")
  guard let source = try? String(contentsOf: module, encoding: .utf8) else {
    fail("Cannot read module \(module.path)", status: 150)
  }
  guard let configuration = try? String(contentsOf: config, encoding: .utf8) else {
    fail("Cannot read configuration \(config.path)", status: 151)
  }
  return ModelChecker.run(
    module: base.lastPathComponent, config: configuration, options: options, reporter: reporter
  ) { name in
    if name == base.lastPathComponent { return source }
    return try? String(contentsOf: directory.appendingPathComponent(name + ".tla"), encoding: .utf8)
  }
}

exit(run())
