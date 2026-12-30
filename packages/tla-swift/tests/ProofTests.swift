import Foundation
import XCTest

@testable import TLA

final class ProofTests: XCTestCase {
  private var directory: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: directory)
  }

  private func write(_ name: String, _ contents: String) throws -> String {
    let url = directory.appendingPathComponent(name)
    try contents.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  private func run(_ arguments: [String], in directory: URL) async throws -> (
    status: Int, stdout: String, stderr: String
  ) {
    let previous = FileManager.default.currentDirectoryPath
    FileManager.default.changeCurrentDirectoryPath(directory.path)
    defer { FileManager.default.changeCurrentDirectoryPath(previous) }
    let outPipe = Pipe()
    let errPipe = Pipe()
    let outFD = dup(STDOUT_FILENO)
    let errFD = dup(STDERR_FILENO)
    dup2(outPipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
    dup2(errPipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
    let status: Int
    do {
      status = try await runTlapm(arguments)
    } catch {
      fflush(stdout)
      fflush(stderr)
      dup2(outFD, STDOUT_FILENO)
      dup2(errFD, STDERR_FILENO)
      close(outFD)
      close(errFD)
      try? outPipe.fileHandleForWriting.close()
      try? errPipe.fileHandleForWriting.close()
      throw error
    }
    fflush(stdout)
    fflush(stderr)
    dup2(outFD, STDOUT_FILENO)
    dup2(errFD, STDERR_FILENO)
    close(outFD)
    close(errFD)
    try? outPipe.fileHandleForWriting.close()
    try? errPipe.fileHandleForWriting.close()
    let stdout = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return (status, stdout, stderr)
  }

  func testObligationAndToolboxOutput() async throws {
    _ = try write(
      "Basic.tla",
      "---- MODULE Basic ----\nCONSTANT N\nTHEOREM N = N\n  OBVIOUS\n====\n")
    let result = try await run(
      ["-N", "--toolbox", "0", "0", "--printallobs", "Basic.tla"], in: directory)
    XCTAssertEqual(result.status, 0)
    let expected = """
      @!!BEGIN
      @!!type:obligation
      @!!id:1
      @!!loc:4:3:4:10
      @!!status:to be proved
      @!!obl:ASSUME NEW CONSTANT N
      PROVE  N = N

      @!!END

      @!!BEGIN
      @!!type:obligationsnumber
      @!!count:1
      @!!END
      """
    XCTAssertEqual(
      result.stderr.trimmingCharacters(in: .newlines),
      expected.trimmingCharacters(in: .newlines))
  }

  func testSummaryAndStrictIncompleteStatus() async throws {
    _ = try write(
      "Incomplete.tla",
      "---- MODULE Incomplete ----\nCONSTANT N\nTHEOREM N = N\n<1>1. QED\n  OMITTED\n"
        + "THEOREM N = N\n  OBVIOUS\n====\n")
    let summary = try await run(["--summary", "Incomplete.tla"], in: directory)
    XCTAssertEqual(summary.status, 0)
    XCTAssertTrue(summary.stdout.contains("obligations_count = 2"))
    XCTAssertTrue(summary.stdout.contains("omitted_proofs_count = 1"))
    let strict = try await run(["-N", "--strict", "Incomplete.tla"], in: directory)
    XCTAssertEqual(strict.status, 11)
    XCTAssertTrue(strict.stderr.contains("Proof incomplete in module \"Incomplete\""))
  }

  func testDeclarationInDefinitionClauseWarnsAndKeepsObligation() async throws {
    _ = try write(
      "Warn.tla",
      "---- MODULE Warn ----\nCONSTANT N\nTHEOREM N = N\n  BY DEF N\n====\n")
    let result = try await run(["-N", "--toolbox", "0", "0", "Warn.tla"], in: directory)
    XCTAssertEqual(result.status, 0)
    XCTAssertTrue(
      result.stderr.contains(
        "@!!msg:File \"./Warn.tla\", line 4, character 10 :\n"
          + "\"N\" is not a definition and cannot be used in a DEF clause.\n"
          + "@!!END"))
    XCTAssertTrue(result.stderr.contains("@!!loc:4:3:4:5"))
  }

  func testMissingFileIsAbnormalFailure() async throws {
    let result = try await run(["-N", "Missing.tla"], in: directory)
    XCTAssertEqual(result.status, 3)
    XCTAssertEqual(
      result.stderr,
      """
      File "<unknown>":
      Error: File "Missing.tla" not found
       tlapm ending abnormally with Failure("Module.Parser.parse_file")


      """)
  }
}
