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
  let spec = try TLA.compile(source: makeTestProof(source).source, fileName: "Program.tla")
  let options = TLA.ProveOptions(workers: 1, isCacheDisabled: true)
  let result = try await TLA.prove(spec, options: options)
  XCTAssertFalse(result.obligations.isEmpty)
  return result.obligations.allSatisfy { $0.status == .proved || $0.status == .trivial }
}
