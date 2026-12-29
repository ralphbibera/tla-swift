/// tla-ts src/scratch-files.ts

func runWithScratchFiles<Result>(_ files: FileSystem, _ run: () throws -> Result) rethrows
  -> Result
{
  let originalReadFile = files.readFile
  let originalWriteFile = files.writeFile
  let originalAppendFile = files.appendFile
  let originalMakeDirectory = files.makeDirectory
  var scratch: [String: [UInt8]] = [:]
  let readFile: (String) throws -> [UInt8]? = { path in
    if let bytes = scratch[path] { return bytes }
    return try originalReadFile?(path)
  }
  files.readFile = readFile
  files.writeFile = { path, content in
    scratch[path] = content
  }
  files.appendFile = { path, content in
    var bytes = (try readFile(path)) ?? []
    bytes.append(contentsOf: content.utf8)
    scratch[path] = bytes
  }
  files.makeDirectory = nil
  defer {
    files.readFile = originalReadFile
    files.writeFile = originalWriteFile
    files.appendFile = originalAppendFile
    files.makeDirectory = originalMakeDirectory
  }
  return try run()
}
