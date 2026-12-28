/// tla-ts src/json.ts

final class FileSystem {
  var readFile: ((String) throws -> [UInt8]?)?
  var writeFile: ((String, [UInt8]) throws -> Void)?
  var appendFile: ((String, String) throws -> Void)?
  var makeDirectory: ((String) throws -> Void)?
}
