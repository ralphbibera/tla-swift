/// tla-ts src/cli/java-launch.ts

let javaMainClasses = ["tlc2.TLC", "tla2sany.xml.XMLExporter"]

private let tlaLibraryProperty = "-DTLA-Library="
private let tlcVersionProperty = "-Dtla-ts.tlc="

struct JavaLaunch {
  let mainClass: String
  let args: [String]
  var java: JavaProperties
}

private func parseSystemProperty(_ argument: String) -> (key: String, value: String)? {
  let bytes = Array(argument.utf8)
  guard bytes.count >= 2 && bytes[0] == 0x2d && bytes[1] == 0x44 else { return nil }
  if let equals = bytes[2...].firstIndex(of: 0x3d) {
    let key = String(decoding: bytes[2..<equals], as: UTF8.self)
    let value = String(decoding: bytes[(equals + 1)...], as: UTF8.self)
    return (key, value)
  }
  let key = String(decoding: bytes[2...], as: UTF8.self)
  return (key, "")
}

func getJavaLaunch(_ args: [String]) -> JavaLaunch? {
  var java = JavaProperties(systemProperties: OrderedMap(), libraries: [])
  var index = 0
  while index < args.count {
    let argument = args[index]
    if let property = parseSystemProperty(argument) {
      java.systemProperties.set(property.key, property.value)
    }
    if argument == "-cp" || argument == "-classpath" || argument == "--class-path" {
      index += 1
      java.classPath = index < args.count ? args[index] : nil
    } else if argument == "-jar" {
      java.classPath = index + 1 < args.count ? args[index + 1] : nil
      let rest = index + 2 < args.count ? Array(args[(index + 2)...]) : []
      return JavaLaunch(mainClass: "tlc2.TLC", args: rest, java: java)
    } else if argument.utf8.starts(with: tlaLibraryProperty.utf8) {
      let value = String(argument.dropFirst(tlaLibraryProperty.count))
      java.libraries.append(
        contentsOf: value.split(separator: ":", omittingEmptySubsequences: false).map(String.init))
    } else if argument.utf8.starts(with: tlcVersionProperty.utf8) {
      let value = String(argument.dropFirst(tlcVersionProperty.count))
      java.tlcVersion = value == "1.7.4" ? .v174 : .master
    } else if !argument.utf8.starts(with: "-D".utf8) && !argument.utf8.starts(with: "-X".utf8) {
      let isLaunch = index > 0 || javaMainClasses.contains(argument)
      if !isLaunch { return nil }
      let rest = index + 1 < args.count ? Array(args[(index + 1)...]) : []
      return JavaLaunch(mainClass: argument, args: rest, java: java)
    }
    index += 1
  }
  return nil
}

func isServiceChecked(_ args: [String]) throws -> Bool {
  if args.first == "tlapm" { return false }
  let launch = getJavaLaunch(args)
  if let launch, launch.mainClass != "tlc2.TLC" { return false }
  return try getSpecArguments(launch?.args ?? args).contains(where: isService)
}
