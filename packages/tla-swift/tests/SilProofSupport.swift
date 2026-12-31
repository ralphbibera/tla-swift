import XCTest

@testable import TLA

func makeTestProof(_ source: String) throws -> SilProof {
  let file = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString + ".swift")
  defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
  try Data(source.utf8).write(to: file)
  return try makeSilProof([file.path], name: "Program")
}

func isTestProved(_ source: String) async throws -> Bool {
  var options = ProveOptions(source: try makeTestProof(source).source)
  options.workers = 1
  options.cache = .disabled
  options.isTyped = true
  let result = try await prove(options)
  XCTAssertFalse(result.obligations.isEmpty)
  return result.obligations.allSatisfy { $0.status == .proved || $0.status == .trivial }
}
