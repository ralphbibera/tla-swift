import Foundation
import XCTest

@testable import scripts

extension ScriptsTests {
  private func rules() throws -> CommitRules {
    try CommitRules(email: "dev@example.com", blocked: ["", "hidden.word", "second"])
  }

  func testCommitSubjects() throws {
    let rules = try rules()
    let limit = "feat(parser): " + String(repeating: "x", count: 86)
    for title in ["feat: add an option", "docs(tlc): TLC notes", "fix(a/b_2): repair", limit] {
      try rules.checkMessage(title)
    }
    for title in [
      "", "Add a test", "feature: add", "fix: ", "fix: add.", "fix: Fix it",
      "docs(a): Update it", "Merge branch", "fixup! fix: repair", "squash! a", "amend! a",
      limit + "x",
    ] {
      XCTAssertThrowsError(try rules.checkMessage(title), title)
    }
    try rules.checkMessage(
      "# comment\nfix: repair\n# ------------------------ >8 ------------------------\nsecond",
      editing: true)
    XCTAssertThrowsError(try rules.checkMessage("fix: repair\n# second"))
  }

  func testBlockedTextInMessagesAndFiles() throws {
    let rules = try rules()
    let trailer = "Co-authored" + "-by: "
    for text in [
      "HiDDen.Word", "SECOND", trailer + "Test Author", trailer + "helper[b" + "ot]",
      "Generated " + "with help", "generated " + "by a tool", "A" + "I", "Co" + "dex",
      "Clau" + "de", "ChatG" + "PT", "Cop" + "ilot",
    ] {
      XCTAssertThrowsError(try rules.checkMessage("fix: repair\n\n" + text), text)
      XCTAssertThrowsError(try rules.checkLine(text, isSwift: true, inString: true), text)
    }
    try rules.checkMessage("fix: repair hiddenXword")
  }

  func testEmail() throws {
    let rules = try rules()
    try rules.checkIdentity(author: "DEV@example.com", committer: "dev@example.com")
    XCTAssertThrowsError(try rules.checkIdentity(author: "b", committer: "dev@example.com"))
    XCTAssertThrowsError(try rules.checkIdentity(author: "dev@example.com", committer: "b"))
    try CommitRules(email: "", blocked: []).checkIdentity(author: "a", committer: "b")
  }

  func testGeneratedFilesAndSizes() throws {
    let rules = try rules()
    for path in [
      ".build/out", "docs/dist/file", "node_modules/p", "states/a", "a/DerivedData/x",
      ".swiftpm/x", "x.o", "x.swiftmodule", "x.class", ".DS_Store", "x.log", "x.orig",
      "x.rej", "x_TTrace_1", "sub/_Temp1",
    ] {
      XCTAssertThrowsError(try rules.checkPath(path, newSize: nil), path)
    }
    try rules.checkPath("small", newSize: 1_048_576)
    XCTAssertThrowsError(try rules.checkPath("big", newSize: 1_048_577))
  }

  func testSecretsAndPathsEvenInStrings() throws {
    let rules = try rules()
    let suffix = String(repeating: "a", count: 30)
    let tokens = ["ghp_", "gho_", "ghu_", "ghs_", "ghr_", "github_pat_", "AIza", "xoxb-"].map {
      $0 + suffix
    }
    for text in tokens + [
      "AKIA" + String(repeating: "A", count: 16), "-----BEGIN " + "RSA PRIVATE KEY-----",
      "/Users/" + "dev", "/home/" + "dev",
    ] {
      XCTAssertThrowsError(try rules.checkLine(text, isSwift: true, inString: true))
      XCTAssertThrowsError(try rules.checkLine(text, isSwift: false, inString: false))
    }
  }

  func testSwiftAndMultilineStrings() throws {
    let rules = try rules()
    for text in [
      "try" + "! f()", "as" + "! Int", "/" + "/ TODO", "/" + "/ FIXME",
      "fatalError" + "(not implemented)", "fatalError" + "(placeholder)", "<<<<<<<", "=======",
      ">>>>>>>", "x ",
    ] {
      XCTAssertThrowsError(try rules.checkLine(text, isSwift: true, inString: false), text)
      try rules.checkLine(text, isSwift: true, inString: true)
    }
    try rules.checkLine("fatalError(\"unexpected value\")", isSwift: true, inString: false)
    let quotes = String(repeating: "\"", count: 3)
    let source = [quotes, "=======", quotes, "======="]
    try checkPatch("@@ -1,0 +2 @@\n+=======", path: "Spec.swift", source: source, rules: rules)
    XCTAssertThrowsError(
      try checkPatch("@@ -2 +4 @@\n+=======", path: "Spec.swift", source: source, rules: rules))
  }

  func testPushUpdates() throws {
    let repository = CommitRepository()
    let a = String(repeating: "a", count: 40)
    let b = String(repeating: "b", count: 40)
    let zero = String(repeating: "0", count: 40)
    for line in [
      "bad", "HEAD \(a) refs/heads/side \(b)", "HEAD \(a) refs/tags/v1 \(b)",
      "refs/tags/v1.0 \(a) refs/tags/v1.0 \(zero)",
      "refs/tags/v0.1.0 \(a) refs/tags/v0.1.0 \(b)",
      "(delete) \(zero) refs/tags/v0.1.0 \(a)",
      "(delete) \(zero) refs/heads/main \(a)", "HEAD \(a) refs/heads/main \(zero)",
    ] {
      XCTAssertThrowsError(try repository.pushRange(line), line)
    }
  }

  func testStagedFilesAndPushedHistory() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    @discardableResult
    func git(_ arguments: String...) throws -> String {
      let result = try runCommand(
        [
          "git", "-c", "user.name=Test Author", "-c", "user.email=dev@example.com",
          "-c", "commit.gpgsign=false", "-c", "core.hooksPath=.unused",
        ] + arguments, in: directory)
      guard result.exitCode == 0 else { throw ScriptError(result.errorOutput) }
      return trimmingTrailingWhitespace(result.output)
    }
    let repository = CommitRepository(directory: directory)
    let rules = try rules()
    try git("init", "-q", "-b", "main")
    try git("commit", "--allow-empty", "-m", "test: start")
    let base = try git("rev-parse", "HEAD")
    let file = directory.appendingPathComponent("sample.txt")
    try writeText("clean", to: file)
    try git("add", ".")
    try writeText("ghp_" + String(repeating: "x", count: 30), to: file)
    try repository.checkChanges(rules, revision: "")
    try git("add", ".")
    XCTAssertThrowsError(try repository.checkChanges(rules, revision: ""))
    try git("commit", "-m", "test: add a file")
    try git("commit", "--allow-empty", "-m", "Bad title")
    try git(
      "commit", "--allow-empty", "--author=Test Author <other@example.com>", "-m",
      "test: change author")
    try git("commit", "--allow-empty", "-m", "test: finish")
    let head = try git("rev-parse", "HEAD")
    let zero = String(repeating: "0", count: head.count)
    XCTAssertEqual(
      try repository.pushRange("refs/tags/v0.1.0 \(base) refs/tags/v0.1.0 \(zero)"), "")
    XCTAssertThrowsError(
      try repository.pushRange("refs/tags/v0.1.0 \(head) refs/tags/v0.1.0 \(base)"))
    XCTAssertThrowsError(try repository.pushRange("HEAD \(base) refs/heads/main \(head)"))
    XCTAssertEqual(
      try repository.pushRange("HEAD \(head) refs/heads/swarm-a \(zero)"),
      "refs/remotes/origin/main..\(head)")
    XCTAssertEqual(
      try repository.pushRange("(delete) \(zero) refs/heads/swarm-a \(head)"), "")
    XCTAssertThrowsError(try repository.pushRange("HEAD \(head) refs/heads/other \(zero)"))
    let range = try repository.pushRange("HEAD \(head) refs/heads/main \(base)")
    XCTAssertThrowsError(try repository.checkRange(range, rules: rules)) { error in
      for reason in ["Possible secret", "Expected type", "tla.requiredEmail"] {
        XCTAssertTrue(String(describing: error).contains(reason), reason)
      }
    }
    try repository.checkRange("HEAD^..HEAD", rules: rules)
    try writeText("dirty", to: file)
    XCTAssertThrowsError(try repository.checkPush())
  }

  func testMainCI() throws {
    try checkMain(status: "completed success", failedJobs: "", repair: false)
    try checkMain(status: "completed failure", failedJobs: "tests", repair: true)
    XCTAssertThrowsError(try checkMain(status: "completed failure", failedJobs: "", repair: false))
    XCTAssertThrowsError(
      try checkMain(status: "completed success", failedJobs: "cancelled", repair: false))
  }
}
