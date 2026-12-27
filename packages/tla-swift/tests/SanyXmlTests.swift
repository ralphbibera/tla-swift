import XCTest
@testable import TLA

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
    let standardVersion = version == .v174 ? "1.7.4" : "master"
    let parsed = try parseSanySpecification(source) { name in
      getSanyStandardModuleText(name, version: standardVersion)
    }
    let specification = generateSanySpecification(
      parsed, options: SanyGenerationOptions(version: version == .v174 ? "1.7.4" : nil))
    let messages = Messages()
    for module in specification.modules {
      var check = LevelCheck(messages: messages.items, isTlc174: version == .v174)
      _ = checkModuleLevels(module, check)
      messages.items = check.messages
    }
    XCTAssertFalse(
      messages.items.contains { !$0.isWarning }, formatSanyErrors(messages.items))
    return specification
  }

  private final class Messages {
    var items: [SanyMessage] = []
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
    XCTAssertEqual(Array(lines.prefix(3)), [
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
      options: XmlExportOptions(
        version: .master, isRestricted: true, isUncommented: true, isTerse: true))
    XCTAssertTrue(xml.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?><modules>"))
    XCTAssertTrue(xml.contains("<pre-comments><![CDATA[First line.\nSecond line.]]></pre-comments>"))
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
      guard let error = error as? XmlExportError else { return XCTFail("\(error)") }
      XCTAssertEqual(error.exitCode, 7)
      XCTAssertTrue(error.message.contains("U+000C in the StringValue element"))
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

  func testCommandPrintsUsageAndRejectsUnknownArguments() {
    let help = XmlExportCommand.launch(
      arguments: ["tla2sany.xml.XMLExporter", "-help"])
    XCTAssertEqual(help?.status, 0)
    XCTAssertTrue(help?.stdout.contains("\u{1B}[1mNAME\u{1B}[0m") == true)

    let invalid = XmlExportCommand.launch(
      arguments: ["tla2sany.xml.XMLExporter", "-x", "Probe.tla"])
    XCTAssertEqual(invalid?.status, 1)
    XCTAssertTrue(invalid?.stderr.hasPrefix("ERROR: Only one TLA file to check allowed!\n") == true)
  }

  func testCommandExportsAFileFromTheCurrentDirectory() throws {
    try "---- MODULE Probe ----\nA == 1\n====\n".write(
      to: directory.appendingPathComponent("Probe.tla"), atomically: true, encoding: .utf8)
    let previous = FileManager.default.currentDirectoryPath
    FileManager.default.changeCurrentDirectoryPath(directory.path)
    defer { FileManager.default.changeCurrentDirectoryPath(previous) }
    let output = XmlExportCommand.launch(
      arguments: ["tla2sany.xml.XMLExporter", "-o", "-t", "Probe.tla"])
    XCTAssertEqual(output?.status, 0)
    XCTAssertTrue(output?.stdout.hasPrefix("<?xml version=\"1.0\"") == true)
    XCTAssertTrue(output?.stdout.contains("<RootModule>Probe</RootModule>") == true)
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
      options: XmlExportOptions(
        version: .v174, isRestricted: false, isUncommented: false, isTerse: false))
    XCTAssertEqual(xml.components(separatedBy: "<StringNode>$Other</StringNode>").count - 1, 2)
  }
}
