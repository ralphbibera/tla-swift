import XCTest

@testable import TLA

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

final class SanyXmlTests: XCTestCase {
  private var directory: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "sany-xml-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: directory)
  }

  private func generate(_ source: String, version: TlcVersion = .master) throws
    -> SanySpecification
  {
    let parsed = try parseSanySpecification(source) { name in
      getSanyStandardModuleText(name, version)
    }
    let specification = try generateSanySpecification(
      parsed.map { ParsedSource(text: $0.text, module: $0.module, tokens: $0.tokens) },
      SanyGenerationOptions(version: version == .v174 ? .v174 : nil))
    let messages = SanyMessageList()
    for module in specification.modules {
      let check = SanyLevelCheck(messages: messages, isTlc174: version == .v174)
      _ = checkSanyModuleLevels(module, check)
    }
    XCTAssertFalse(
      messages.items.contains { !$0.isWarning },
      messages.items.map(\.text).joined(separator: "\n"))
    return specification
  }

  private func runExportXml(_ arguments: [String]) throws -> (
    status: Int, stdout: String, stderr: String
  ) {
    var stdoutPipe: [Int32] = [0, 0]
    var stderrPipe: [Int32] = [0, 0]
    XCTAssertEqual(pipe(&stdoutPipe), 0)
    XCTAssertEqual(pipe(&stderrPipe), 0)
    let savedStdout = dup(STDOUT_FILENO)
    let savedStderr = dup(STDERR_FILENO)
    fflush(stdout)
    fflush(stderr)
    dup2(stdoutPipe[1], STDOUT_FILENO)
    dup2(stderrPipe[1], STDERR_FILENO)
    close(stdoutPipe[1])
    close(stderrPipe[1])
    let status = try exportXml(
      arguments, JavaProperties(systemProperties: OrderedMap(), libraries: []))
    fflush(stdout)
    fflush(stderr)
    dup2(savedStdout, STDOUT_FILENO)
    dup2(savedStderr, STDERR_FILENO)
    close(savedStdout)
    close(savedStderr)
    let outData = FileHandle(fileDescriptor: stdoutPipe[0], closeOnDealloc: true)
      .readDataToEndOfFile()
    let errData = FileHandle(fileDescriptor: stderrPipe[0], closeOnDealloc: true)
      .readDataToEndOfFile()
    return (
      status,
      String(decoding: outData, as: UTF8.self),
      String(decoding: errData, as: UTF8.self)
    )
  }

  func testExportsModulesWithReferencesAndComments() throws {
    let source = """
      ---- MODULE Probe ----
      EXTENDS Naturals
      CONSTANT N
      VARIABLE x
      \\* Starts at zero.
      Init == x = 0 /\\ N = 0
      Next == x' = x + 1
      ====
      """
    let xml = try exportSanyXml(generate(source))
    let lines = xml.components(separatedBy: "\n")
    XCTAssertEqual(
      Array(lines.prefix(3)),
      [
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?>",
        "<modules>",
        "  <RootModule>Probe</RootModule>",
      ])
    XCTAssertTrue(xml.contains("<OpDeclNode>"))
    XCTAssertTrue(xml.contains("<uniquename>Init</uniquename>"))
    XCTAssertTrue(xml.contains("<pre-comments><![CDATA[\\* Starts at zero.]]></pre-comments>"))
    XCTAssertEqual(Array(lines.suffix(2)), ["</modules>", ""])
  }

  func testSupportsTerseRestrictedAndUncommentedOutput() throws {
    let source = """
      ---- MODULE Composed ----
      EXTENDS Integers
      \\* First line.
      \\* Second line.
      A == 1
      ====
      """
    let xml = try exportSanyXml(
      generate(source),
      XmlExportOptions(
        version: .master, isRestricted: true, isUncommented: true, isTerse: true))
    XCTAssertTrue(
      xml.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?><modules>"))
    XCTAssertTrue(
      xml.contains("<pre-comments><![CDATA[First line.\nSecond line.]]></pre-comments>"))
    XCTAssertTrue(xml.contains("<uniquename>A</uniquename>"))
  }

  func testExportsEmptyAndSupplementaryCharacters() throws {
    let source = """
      ---- MODULE Characters ----
      S == <<"", "\u{1F600}">>
      ====
      """
    let xml = try exportSanyXml(generate(source))
    XCTAssertTrue(xml.contains("<StringValue/>"))
    XCTAssertTrue(xml.contains("<StringValue>&#128512;</StringValue>"))
  }

  func testRejectsUnrepresentableCharacters() throws {
    let source = """
      ---- MODULE FormFeed ----
      S == "a\u{000C}b"
      ====
      """
    XCTAssertThrowsError(try exportSanyXml(generate(source))) { error in
      guard let error = error as? TlaUnsupportedError else { return XCTFail("\(error)") }
      XCTAssertEqual(getExitCode(error), XmlExportExitCode.unrepresentableCharacter)
      XCTAssertTrue(((try? error.message) ?? "").contains("U+000C in the StringValue element"))
    }
  }

  func testExportsNumberedProofsAndAtSteps() throws {
    let source = """
      ---- MODULE Proofs ----
      EXTENDS Naturals
      F == 1
      THEOREM TRUE
      <1>1. F + 1 = 2
        OBVIOUS
      <1>2. @ = 2
        OBVIOUS
      <1> QED
        BY <1>1, <1>2
      ====
      """
    let xml = try exportSanyXml(generate(source))
    XCTAssertTrue(xml.contains("<TheoremDefNode>"))
    XCTAssertTrue(xml.contains("<uniquename>&lt;1&gt;2</uniquename>"))
    XCTAssertTrue(xml.contains("<TheoremDefRef>"))
  }

  func testCommandPrintsUsageAndRejectsUnknownArguments() throws {
    let help = try runExportXml(["-help"])
    XCTAssertEqual(help.status, 0)
    XCTAssertTrue(help.stdout.contains("\u{1B}[1mNAME\u{1B}[0m"), help.stdout)

    let invalid = try runExportXml(["-x", "Probe.tla"])
    XCTAssertEqual(invalid.status, 1)
    XCTAssertTrue(
      invalid.stderr.hasPrefix("ERROR: Only one TLA file to check allowed!\n"), invalid.stderr)
  }

  func testCommandExportsAFileFromTheCurrentDirectory() throws {
    try "---- MODULE Probe ----\nA == 1\n====\n".write(
      to: directory.appendingPathComponent("Probe.tla"), atomically: true, encoding: .utf8)
    let previous = FileManager.default.currentDirectoryPath
    FileManager.default.changeCurrentDirectoryPath(directory.path)
    defer { FileManager.default.changeCurrentDirectoryPath(previous) }
    let output = try runExportXml(["-o", "-t", "Probe.tla"])
    XCTAssertEqual(output.status, 0)
    XCTAssertTrue(output.stdout.hasPrefix("<?xml version=\"1.0\""), output.stdout)
    XCTAssertTrue(output.stdout.contains("<RootModule>Probe</RootModule>"), output.stdout)
  }

  func testExportsOtherLeavesIn174() throws {
    let source = """
      ---- MODULE Other ----
      A == CASE TRUE -> 1 [] OTHER -> 2
      Op == <<{1 + 2}>>
      ====
      """
    let xml = try exportSanyXml(
      generate(source, version: .v174),
      XmlExportOptions(
        version: .v174, isRestricted: false, isUncommented: false, isTerse: false))
    XCTAssertEqual(xml.components(separatedBy: "<StringNode>$Other</StringNode>").count - 1, 2)
  }
}
