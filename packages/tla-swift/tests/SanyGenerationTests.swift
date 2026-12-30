import XCTest

@testable import TLA

final class SanyGenerationTests: XCTestCase {
  private final class Messages {
    var items: [SanyMessage] = []
  }

  private func formatMessages(_ messages: [SanyMessage]) -> String {
    messages.map(\.text).joined(separator: "\n")
  }

  private func generateSpec(_ parsed: [ParsedSanySource]) throws -> SanySpecification {
    try generateSanySpecification(
      parsed.map { ParsedSource(text: $0.text, module: $0.module, tokens: $0.tokens) })
  }

  private func makeModule(id: Int = 0, name: String = "M", location: SanyLocation) -> ModuleNode {
    ModuleNode(
      id: id, name: name, location: location, extendees: [], context: createContext(),
      constantDecls: nil, variableDecls: nil, opDefs: nil, thmOrAssDefs: nil, topLevel: [],
      definitions: [], opDefsInRecursiveSection: [], isLevelChecked: false, levelCorrect: true,
      argLevelParams: OrderedMap(), levelConstraints: OrderedMap(),
      argLevelConstraints: OrderedMap(), records: [])
  }

  private func generation(_ source: String = "---- MODULE M ----\nV == 1\n====\n") throws -> (
    ModuleGeneration, Messages
  ) {
    let messages = Messages()
    var nextId = 0
    let location = SanyLocation(file: "M", beginLine: 1, beginColumn: 1, endLine: 1, endColumn: 1)
    let module = makeModule(id: 0, name: "M", location: location)
    let nop = OpDefNode(
      fields: createLevelFields(0), defKind: .builtIn, name: "$Nop", arity: 1, params: [],
      body: nil, isLocal: false, location: location, module: module, source: nil, preComments: [],
      isDefined: true, inRecursive: false, inRecursiveSection: false, recursiveSection: -1,
      letInLevel: 0, weights: [], isLeibnizArg: nil, isLeibniz: true, opLevelCond: nil,
      maxLevels: [], minMaxLevel: nil, labels: OrderedMap(), step: nil)
    let builtins = OrderedMap<String, OpDefNode>()
    builtins.set("$Nop", nop)
    let file = try createSourceFile(name: "M", source: source)
    let generation = ModuleGeneration(
      version: nil,
      addError: { location, text in
        messages.items.append(SanyMessage(location: location, text: text, isWarning: false))
      },
      addWarning: { warningLocation, text in
        messages.items.append(
          SanyMessage(location: .location(warningLocation ?? location), text: text, isWarning: true)
        )
      },
      getId: {
        nextId += 1
        return nextId
      },
      builtinsByName: builtins,
      externalModules: OrderedMap(),
      nullApplicationId: 0,
      file: file,
      contexts: [module.context],
      currentModule: module,
      recursion: Recursion(),
      assumeProveScopes: WeakMap(),
      labelGoals: WeakMap())
    return (generation, messages)
  }

  private var locationFallback: SanyLocation {
    SanyLocation(file: "M", beginLine: 1, beginColumn: 1, endLine: 1, endColumn: 1)
  }

  func testCreatesOperatorDefinitionsAndApplications() throws {
    let (generation, messages) = try generation()
    let location = SanyLocation(
      file: "M", beginLine: 2, beginColumn: 1, endLine: 2, endColumn: 5)
    let definition = createOpDef(generation, name: "Op", location: location)
    let argument = createFormalParam(generation, "x", 0, location, false)
    definition.params = [argument]
    definition.arity = 1
    let value = createString(generation, "hi", location)
    let application = createOpAppl(
      generation, .opDef(definition), [value.asExprOrOpArgNode], location)
    XCTAssertEqual(application.operator.name, "Op")
    XCTAssertEqual(application.operands.count, 1)
    XCTAssertTrue(messages.items.isEmpty)
  }

  func testDefEntryRejectsOneHeir() throws {
    let file = try createSourceFile(name: "M", source: "---- MODULE M ----\nV == 1\n====\n")
    let module = try parseModule("---- MODULE M ----\nV == 1\n====\n")
    let expression = module.definitions[0].body
    let errors = getDefEntryErrors(file, expression)
    XCTAssertEqual(
      errors.map { $0.message }, ["DEF clause entry should describe a defined operator."])
  }

  func testLetBuildsContextAndRestoresLevel() throws {
    let (generation, _) = try generation("---- MODULE M ----\nV == LET x == 1 IN 1\n====\n")
    let module = try parseModule("---- MODULE M ----\nV == LET x == 1 IN 1\n====\n")
    let expression = module.definitions[0].body
    expression.definitions = []
    let node = try generateLet(generation, expression)
    XCTAssertTrue(node.opDefs.isEmpty)
    XCTAssertEqual(generation.curLevel, 0)
    XCTAssertTrue(node.context.symbols.isEmpty)
  }

  func testSelectorSplitsQualifiedNames() throws {
    let module = try parseModule("---- MODULE M ----\nV == A!B\n====\n")
    let items = getSelectorItems(module.definitions[0].body)
    XCTAssertEqual(items?.map { $0.name }, ["A", "B"])
    XCTAssertTrue(isGeneralId(items ?? []))
  }

  func testGenerateNumberExpression() throws {
    let (generation, _) = try generation("---- MODULE M ----\nV == 42\n====\n")
    let module = try parseModule("---- MODULE M ----\nV == 42\n====\n")
    let node = try generateExpression(generation, module.definitions[0].body)
    guard case .numeral(let numeral) = node else {
      return XCTFail("Expected numeral")
    }
    XCTAssertEqual(numeral.value, "42")
  }

  func testGeneratesSimpleSpecification() throws {
    let source = "---- MODULE M ----\nA == 1\n====\n"
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    XCTAssertEqual(specification.root.name, "M")
    XCTAssertTrue(specification.messages.isEmpty, formatMessages(specification.messages))
  }

  func testGeneratesSimpleProof() throws {
    let source = "---- MODULE M ----\nTHEOREM TRUE\nPROOF OBVIOUS\n====\n"
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    XCTAssertEqual(specification.root.name, "M")
    XCTAssertFalse(specification.root.topLevel.isEmpty)
  }

  func testSufficesAssumeContextDoesNotLeakAcrossTheorems() throws {
    let source = """
      ---- MODULE M ----
      THEOREM T1 == TRUE
      <1>. SUFFICES ASSUME NEW n \\in Nat PROVE n = n
        OBVIOUS
      <1>. QED OBVIOUS
      THEOREM T2 == TRUE
      <1>. SUFFICES ASSUME NEW n \\in Nat PROVE n = n
        OBVIOUS
      <1>. QED OBVIOUS
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    let warnings = specification.messages.filter {
      $0.text.contains("Multiple declarations or definitions for symbol n")
    }
    XCTAssertTrue(warnings.isEmpty, formatMessages(specification.messages))
  }

  func testAssumeProveLabelsStayInProofStepScope() throws {
    let source = """
      ---- MODULE M ----
      THEOREM bar == ASSUME NEW v, lv :: v = v PROVE TRUE
      <1>1. bar!lv
      <1>2. ASSUME NEW z, lz :: z = 1 PROVE TRUE
        <2>1. ASSUME NEW w PROVE <1>2!lz
        <2> QED
      <1>3. SUFFICES ASSUME NEW q, lq :: q = q PROVE TRUE
        OBVIOUS
      <1>4. <1>3!lq
        OBVIOUS
      <1> QED
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    let errors = specification.messages.filter { !$0.isWarning }
    XCTAssertTrue(errors.isEmpty, formatMessages(specification.messages))
  }

  func testProofStepReferenceReportsHaveStepError() throws {
    let source = """
      ---- MODULE M ----
      THEOREM T == TRUE
      <1>1. HAVE TRUE
      <1>2. <1>1
      <1> QED
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text == "HAVE proof step selected instead of expression."
      }, formatMessages(specification.messages))
  }

  func testTemporalEqualityOperandReportsLevelErrors() throws {
    let source = """
      ---- MODULE M ----
      THEOREM ASSUME NEW TEMPORAL x PROVE x = x
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    let levelCheck = SanyLevelCheck(messages: SanyMessageList(), isTlc174: false)
    _ = checkSanyModuleLevels(specification.root, levelCheck)
    let levelErrors = (specification.messages + levelCheck.messages.items).filter {
      $0.text.contains("Level error in applying operator =")
    }
    XCTAssertEqual(levelErrors.count, 2, formatMessages(specification.messages))
  }

  func testDuplicateNestedModuleReportsExistingModuleLocation() throws {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      ---- MODULE Naturals ----
      ====
      INSTANCE Naturals
      ====
      """
    let parsed = try parseSanySpecification(source) {
      getSanyStandardModuleText($0)
    }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("Multiply-defined module 'Naturals'")
          && $0.text.contains("with the one at line 1, col 1")
      }, formatMessages(specification.messages))
  }

  func testMissingProofInstanceModuleThrowsFatalError() {
    let source = """
      ---- MODULE M ----
      THEOREM TRUE
      PROOF <1>a..... INSTANCE Missing
      <1>b..... QED
      ====
      """
    XCTAssertThrowsError(try parseSanySpecification(source) { _ in nil }) { error in
      guard let fatal = error as? TlaSanyFatalError else {
        return XCTFail("Expected TlaSanyFatalError, got \(error)")
      }
      XCTAssertEqual(fatal.location, "M")
      XCTAssertEqual(
        (try? fatal.message) ?? "",
        "Cannot find source file for module Missing imported in module M.")
    }
  }

  func testWarningOnlyMessagesAreReported() throws {
    let source = """
      ---- MODULE W ----
      foo == 1
      R == [foo |-> 1]
      ====
      """
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("tla-sany-warn-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("W.tla")
    try source.write(to: fileURL, atomically: true, encoding: .utf8)
    let report = try getSanyReport(fileURL.path, { _ in nil }).analyze()
    XCTAssertFalse(report.isFailed)
    XCTAssertTrue(report.text.contains("The field name \"foo\""), report.text)
  }

  func testExtendingLaterInnerModuleConflictsWithExtractedModule() throws {
    let source = """
      ---- MODULE M ----
      EXTENDS Later
      ---- MODULE Later ----
      ====
      ====
      """
    let parsed = try parseSanySpecification(source) {
      extractModule(source, $0)
    }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("Multiply-defined module 'Later'")
          && $0.text.contains("with the one at line 1, col 1")
      }, formatMessages(specification.messages))
  }

  func testInstanceOfInnerModuleDoesNotExposeItsNestedModule() throws {
    let source = """
      ---- MODULE M ----
      ---- MODULE I ----
      ---- MODULE J ----
      A == 7
      ====
      ====
      INSTANCE I
      INSTANCE J
      ====
      """
    let parsed = try parseSanySpecification(source) {
      extractModule(source, $0)
    }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("Multiply-defined module 'J'")
          && $0.text.contains("with the one at line 1, col 1")
      }, formatMessages(specification.messages))
  }

  func testInstanceOfLaterSiblingConflictsWithExtractedModule() throws {
    let source = """
      ---- MODULE M ----
      ---- MODULE J ----
      INSTANCE I
      ====
      ---- MODULE I ----
      A == 8
      ====
      ====
      """
    let parsed = try parseSanySpecification(source) {
      extractModule(source, $0)
    }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("Multiply-defined module 'I'")
          && $0.text.contains("with the one at line 1, col 1")
      }, formatMessages(specification.messages))
  }

  func testAssumeProveTheoremClauseSelectors() throws {
    let source = """
      ---- MODULE M ----
      THEOREM T == ASSUME 1 = 1 PROVE 2 = 2
      Test == T!1 /\\ T!2
      ASSUME Test
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(specification.messages.isEmpty, formatMessages(specification.messages))
  }

  func testExceptUpdateOperandIsRejected() throws {
    let source = """
      ---- MODULE M ----
      Op == [<<1>> EXCEPT ![1] = 2]
      Test == Op!2 = 2
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text == "Selecting subexpression of an EXCEPT not yet implemented."
      }, formatMessages(specification.messages))
  }

  func testLetNameSelectorThroughColon() throws {
    let source = """
      ---- MODULE M ----
      Op == LET a == 3 IN a = 3
      Test == Op!:!a = 3
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(specification.messages.isEmpty, formatMessages(specification.messages))
  }

  func testHideFactAllowsTheoremName() throws {
    let source = """
      ---- MODULE M ----
      THEOREM T == FALSE
      HIDE T
      Test == TRUE
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(specification.messages.isEmpty, formatMessages(specification.messages))
  }

  func testHideFactRejectsExpression() throws {
    let source = """
      ---- MODULE M ----
      THEOREM T == FALSE
      HIDE TRUE
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("The only expression allowed as a fact in a HIDE")
      }, formatMessages(specification.messages))
  }

  func testDuplicateSymbolReportsConflict() throws {
    let (generation, messages) = try generation()
    let location = SanyLocation(
      file: "M", beginLine: 2, beginColumn: 1, endLine: 2, endColumn: 5)
    let first = createFormalParam(generation, "x", 0, location, true)
    _ = createFormalParam(generation, "x", 1, location, true)
    XCTAssertEqual(first.name, "x")
    XCTAssertTrue(messages.items.contains { $0.text.contains("Multiply-defined symbol 'x'") })
  }

  func testAssumptionLabelScopeAcrossStatements() throws {
    let source = """
      ---- MODULE M ----
      THEOREM T == ASSUME NEW x, a :: ASSUME x = 1 PROVE TRUE PROVE TRUE
      THEOREM U == TRUE
      PROOF BY T!a
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("Accessing subexpression labeled `a'")
          && $0.text.contains("from outside that declaration's scope")
      }, formatMessages(specification.messages))
  }

  func testInstanceTheoremClauseSelectorScope() throws {
    let modules = [
      "Inner": """
      ---- MODULE Inner ----
      THEOREM T == ASSUME NEW y, y = 1 PROVE lab:: y = y
      ====
      """,
      "M": """
      ---- MODULE M ----
      I == INSTANCE Inner
      U == I!T!2
      V == I!T!lab
      ====
      """,
    ]
    let parsed = try parseSanySpecification(modules["M"]!) { modules[$0] }
    let specification = try generateSpec(parsed)
    let texts = specification.messages.map(\.text)
    XCTAssertTrue(
      texts.contains {
        $0
          == "Accessing ASSUME/PROVE clause within the scope of a declaration\n from outside that declaration's scope."
      }, formatMessages(specification.messages))
    XCTAssertTrue(
      texts.contains {
        $0.contains("Accessing subexpression labeled `lab'")
      }, formatMessages(specification.messages))
  }

  func testRecursiveSectionsStaySeparateAcrossNestedModules() throws {
    let source = """
      ---- MODULE M ----
      ---- MODULE Inner ----
      VARIABLE w
      RECURSIVE S(_)
      S(p) == IF p THEN []w ELSE S(p)
      ====
      RECURSIVE R(_)
      R(p) == IF p THEN 1 ELSE R(p)
      ASSUME R(TRUE)
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(specification.messages.isEmpty, formatMessages(specification.messages))
  }

  func testRecursiveSectionRejectsNestedModule() throws {
    let source = """
      ---- MODULE M ----
      RECURSIVE F(_)
      ---- MODULE Inner ----
      CONSTANT c
      ====
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = try generateSpec(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text == "A MODULE  may not appear within a recursive definition section."
      }, formatMessages(specification.messages))
  }

  func testDependencyCycleReportsModulePath() {
    let modules = [
      "M": "---- MODULE M ----\nEXTENDS N\n====\n",
      "N": "---- MODULE N ----\nEXTENDS M\n====\n",
    ]
    XCTAssertThrowsError(try parseSanySpecification(modules["M"]!) { modules[$0] }) { error in
      XCTAssertTrue(error is TlaSanyFatalError)
      let message = (error as? TlaError).flatMap { try? $0.message } ?? ""
      XCTAssertTrue(
        message.contains("Circular dependency among .tla files; dependency cycle is:"), message)
      XCTAssertTrue(message.contains("M.tla --> N.tla --> M.tla"), message)
    }
  }
}
