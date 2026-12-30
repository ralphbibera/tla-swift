import XCTest

@testable import TLA

final class LambdaDomainTests: XCTestCase {
  private func run(_ body: String) -> (status: CheckStatus, output: String) {
    let source = "---- MODULE LambdaDomain ----\n\(body)\n===="
    var options = CheckOptions(source: .text(source), config: .text(""))
    var output = ""
    options.onPrint = { output += $0 }
    do {
      let result = try checkSequentially(options, 0, Clock { 0 })
      if let message = result.failure?.message { output += message }
      if let message = result.violation?.message { output += message }
      return (result.status, output)
    } catch let error as TlaError {
      let message = (try? error.message) ?? "\(error)"
      return (.error, output + message)
    } catch {
      return (.error, output + "\(error)")
    }
  }

  func testDomainOfConvertedLambdaDoesNotOverflow() {
    let result = run("ASSUME DOMAIN [x \\in {1, 2} |-> x] = {1, 2}")
    XCTAssertEqual(result.status, .success, result.output)
  }

  func testDomainOfLazyLambdaOverNonReducibleSet() {
    let result = run("ASSUME DOMAIN [x \\in SUBSET {1} |-> x] = SUBSET {1}")
    XCTAssertEqual(result.status, .success, result.output)
  }

  func testDomainOfMultiParameterLambda() {
    let result = run("ASSUME DOMAIN [x \\in {1}, y \\in {2} |-> x] = {<<1, 2>>}")
    XCTAssertEqual(result.status, .success, result.output)
  }

  func testApplyingLambdaOutsideDomainReportsError() {
    let result = run("ASSUME [x \\in {1, 2} |-> x][3] = 3")
    XCTAssertNotEqual(result.status, .success, result.output)
    XCTAssertTrue(result.output.contains("which is not in its domain."), result.output)
  }
}
