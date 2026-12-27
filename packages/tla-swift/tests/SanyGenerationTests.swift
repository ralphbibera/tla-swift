import XCTest
@testable import TLA

final class SanyGenerationTests: XCTestCase {
  private final class Messages {
    var items: [SanyMessage] = []
  }

  private func generation() -> (ModuleGeneration, Messages) {
    let messages = Messages()
    var nextId = 0
    let module = ModuleNode(
      id: 0, name: "M",
      location: SanyLocation(file: "M", beginLine: 1, beginColumn: 1, endLine: 1, endColumn: 1))
    let nop = OpDefNode(
      id: 0, name: "$Nop", arity: 1, params: [], body: nil,
      location: SanyLocation(file: "M", beginLine: 1, beginColumn: 1, endLine: 1, endColumn: 1),
      module: module)
    let generation = ModuleGeneration(
      builtinsByName: ["$Nop": nop], currentModule: module,
      addError: { location, text in
        messages.items.append(SanyMessage(location: location, text: text, isWarning: false))
      },
      addWarning: { location, text in
        messages.items.append(SanyMessage(location: location, text: text, isWarning: true))
      },
      nextId: {
        nextId += 1
        return nextId
      }, nullApplicationId: 0)
    generation.contexts = [module.context]
    return (generation, messages)
  }

  func testCreatesOperatorDefinitionsAndApplications() throws {
    let (generation, messages) = generation()
    let location = SanyLocation(
      file: "M", beginLine: 2, beginColumn: 1, endLine: 2, endColumn: 5)
    let definition = createOpDef(generation, name: "Op", location: location)
    let argument = createFormalParam(
      generation, name: "x", arity: 0, location: location, isAdded: false)
    definition.params = [argument]
    definition.arity = 1
    let value = createString(generation, value: "hi", location: location)
    let application = createOpAppl(
      generation, operator: .opDef(definition), operands: [.expr(value)], location: location)
    XCTAssertEqual(application.operator.name, "Op")
    XCTAssertEqual(application.operands.count, 1)
    XCTAssertTrue(messages.items.isEmpty)
  }

  func testDefEntryRejectsOneHeir() throws {
    let token = SyntaxToken(
      kind: .number, text: "1", spelling: nil, line: 1, column: 1, endColumn: 1)
    let file = SourceFile(
      name: "M", source: "1", characters: Array("1"), tokens: [token], lineOffsets: [0, 0])
    let expression = SyntaxExpression(
      kind: .number, location: SyntaxPoint(line: 1, column: 1))
    let errors = getDefEntryErrors(file, expression)
    XCTAssertEqual(errors.map(\.message), ["DEF clause entry should describe a defined operator."])
  }

  func testLetBuildsContextAndRestoresLevel() throws {
    let (generation, _) = generation()
    let token = SyntaxToken(
      kind: .identifier, text: "x", spelling: nil, line: 1, column: 1, endColumn: 1)
    generation.file = SourceFile(
      name: "M", source: "x", characters: Array("x"), tokens: [token], lineOffsets: [0, 0])
    let body = SyntaxExpression(kind: .number, location: SyntaxPoint(line: 1, column: 1))
    let expression = SyntaxExpression(kind: .letIn, location: SyntaxPoint(line: 1, column: 1))
    expression.body = body
    let node = generateLet(generation, expression)
    XCTAssertTrue(node.opDefs.isEmpty)
    XCTAssertEqual(generation.curLevel, 0)
    XCTAssertTrue(node.context.symbols.isEmpty)
  }

  func testSelectorSplitsQualifiedNames() {
    let expression = SyntaxExpression(
      kind: .identifier, location: SyntaxPoint(line: 1, column: 1))
    expression.name = "A!B"
    let items = getSelectorItems(expression)
    XCTAssertEqual(items?.map(\.name), ["A", "B"])
    XCTAssertTrue(isGeneralId(items ?? []))
  }

  func testGenerateNumberExpression() throws {
    let (generation, _) = generation()
    let token = SyntaxToken(kind: .number, text: "42", spelling: nil, line: 1, column: 1, endColumn: 2)
    generation.file = SourceFile(
      name: "M", source: "42", characters: Array("42"), tokens: [token], lineOffsets: [0, 0])
    let expression = SyntaxExpression(kind: .number, location: SyntaxPoint(line: 1, column: 1))
    expression.text = "42"
    expression.value = 42
    let node = generateExpression(generation, expression)
    guard case .numeral(let numeral) = node else {
      return XCTFail("Expected numeral")
    }
    XCTAssertEqual(numeral.value, "42")
  }

  func testGeneratesSimpleSpecification() throws {
    let source = "---- MODULE M ----\nA == 1\n====\n"
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = generateSanySpecification(parsed)
    XCTAssertEqual(specification.root.name, "M")
    XCTAssertTrue(specification.messages.isEmpty, formatSanyErrors(specification.messages))
  }

  func testGeneratesSimpleProof() throws {
    let source = "---- MODULE M ----\nTHEOREM TRUE\nPROOF OBVIOUS\n====\n"
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = generateSanySpecification(parsed)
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
    let specification = generateSanySpecification(parsed)
    let warnings = specification.messages.filter {
      $0.text.contains("Multiple declarations or definitions for symbol n")
    }
    XCTAssertTrue(warnings.isEmpty, formatSanyErrors(specification.messages))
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
    let specification = generateSanySpecification(parsed)
    let errors = specification.messages.filter { !$0.isWarning }
    XCTAssertTrue(errors.isEmpty, formatSanyErrors(specification.messages))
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
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text == "HAVE proof step selected instead of expression."
      }, formatSanyErrors(specification.messages))
  }

  func testTemporalEqualityOperandReportsLevelErrors() throws {
    let source = """
      ---- MODULE M ----
      THEOREM ASSUME NEW TEMPORAL x PROVE x = x
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = generateSanySpecification(parsed)
    let levelErrors = specification.messages.filter {
      $0.text.contains("Level error in applying operator =")
    }
    XCTAssertEqual(levelErrors.count, 2, formatSanyErrors(specification.messages))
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
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("Multiply-defined module 'Naturals'")
          && $0.text.contains("with the one at line 1, col 1")
      }, formatSanyErrors(specification.messages))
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
      guard let fatal = error as? SanyFatalError else {
        return XCTFail("Expected SanyFatalError, got \(error)")
      }
      XCTAssertEqual(fatal.location, "In module M")
      XCTAssertEqual(
        fatal.message,
        "Cannot find source file for module Missing imported in module M.")
    }
  }

  func testWarningOnlyMessagesAreReported() {
    var output = ""
    let reporter = Reporter { output += $0 }
    let warning = SanyMessage(
      location: .unknown, text: "Warning text", isWarning: true, code: nil)
    XCTAssertFalse(reportSanyMessages([warning], reporter))
    XCTAssertTrue(output.contains("Warning text"))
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
      Parser.extractModule(source: source, name: $0)
    }
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("Multiply-defined module 'Later'")
          && $0.text.contains("with the one at line 1, col 1")
      }, formatSanyErrors(specification.messages))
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
      Parser.extractModule(source: source, name: $0)
    }
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("Multiply-defined module 'J'")
          && $0.text.contains("with the one at line 1, col 1")
      }, formatSanyErrors(specification.messages))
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
      Parser.extractModule(source: source, name: $0)
    }
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("Multiply-defined module 'I'")
          && $0.text.contains("with the one at line 1, col 1")
      }, formatSanyErrors(specification.messages))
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
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(specification.messages.isEmpty, formatSanyErrors(specification.messages))
  }

  func testExceptUpdateOperandIsRejected() throws {
    let source = """
      ---- MODULE M ----
      Op == [<<1>> EXCEPT ![1] = 2]
      Test == Op!2 = 2
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text == "Selecting subexpression of an EXCEPT not yet implemented."
      }, formatSanyErrors(specification.messages))
  }

  func testLetNameSelectorThroughColon() throws {
    let source = """
      ---- MODULE M ----
      Op == LET a == 3 IN a = 3
      Test == Op!:!a = 3
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(specification.messages.isEmpty, formatSanyErrors(specification.messages))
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
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(specification.messages.isEmpty, formatSanyErrors(specification.messages))
  }

  func testHideFactRejectsExpression() throws {
    let source = """
      ---- MODULE M ----
      THEOREM T == FALSE
      HIDE TRUE
      ====
      """
    let parsed = try parseSanySpecification(source) { _ in nil }
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("The only expression allowed as a fact in a HIDE")
      }, formatSanyErrors(specification.messages))
  }

  func testDuplicateSymbolReportsConflict() {
    let (generation, messages) = generation()
    let location = SanyLocation(
      file: "M", beginLine: 2, beginColumn: 1, endLine: 2, endColumn: 5)
    let first = createFormalParam(
      generation, name: "x", arity: 0, location: location, isAdded: true)
    _ = createFormalParam(
      generation, name: "x", arity: 1, location: location, isAdded: true)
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
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text.contains("Accessing subexpression labeled `a'")
          && $0.text.contains("from outside that declaration's scope")
      }, formatSanyErrors(specification.messages))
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
    let specification = generateSanySpecification(parsed)
    let texts = specification.messages.map(\.text)
    XCTAssertTrue(
      texts.contains {
        $0 == "Accessing ASSUME/PROVE clause within the scope of a declaration\n from outside that declaration's scope."
      }, formatSanyErrors(specification.messages))
    XCTAssertTrue(
      texts.contains {
        $0.contains("Accessing subexpression labeled `lab'")
      }, formatSanyErrors(specification.messages))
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
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(specification.messages.isEmpty, formatSanyErrors(specification.messages))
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
    let specification = generateSanySpecification(parsed)
    XCTAssertTrue(
      specification.messages.contains {
        $0.text == "A MODULE  may not appear within a recursive definition section."
      }, formatSanyErrors(specification.messages))
  }

  func testDependencyCycleReportsModulePath() {
    let modules = [
      "M": "---- MODULE M ----\nEXTENDS N\n====\n",
      "N": "---- MODULE N ----\nEXTENDS M\n====\n",
    ]
    XCTAssertThrowsError(try parseSanySpecification(modules["M"]!) { modules[$0] }) { error in
      XCTAssertTrue(error is SanyFatalError)
      XCTAssertTrue(
        "\(error)".contains("Circular dependency among .tla files; dependency cycle is:"))
      XCTAssertTrue("\(error)".contains("M.tla --> N.tla --> M.tla"))
    }
  }
}
