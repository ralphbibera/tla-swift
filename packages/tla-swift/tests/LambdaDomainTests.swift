import XCTest
@testable import TLA

final class LambdaDomainTests: XCTestCase {
  private func run(_ body: String) -> (code: Int32, output: String) {
    var output = ""
    let source = "---- MODULE LambdaDomain ----\n\(body)\n===="
    let result = ModelChecker.run(
      module: "LambdaDomain", config: "", options: .init(), reporter: Reporter { output += $0 }
    ) { _ in source }
    return (result, output)
  }

  func testDomainOfConvertedLambdaDoesNotOverflow() {
    let result = run("ASSUME DOMAIN [x \\in {1, 2} |-> x] = {1, 2}")
    XCTAssertEqual(result.code, 0, result.output)
  }

  func testDomainOfLazyLambdaOverNonReducibleSet() {
    let result = run("ASSUME DOMAIN [x \\in SUBSET {1} |-> x] = SUBSET {1}")
    XCTAssertEqual(result.code, 0, result.output)
  }

  func testDomainOfMultiParameterLambda() {
    let result = run("ASSUME DOMAIN [x \\in {1}, y \\in {2} |-> x] = {<<1, 2>>}")
    XCTAssertEqual(result.code, 0, result.output)
  }

  func testApplyingLambdaOutsideDomainReportsError() {
    let result = run("ASSUME [x \\in {1, 2} |-> x][3] = 3")
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(
      result.output.contains("which is not in the domain of the function."), result.output)
  }
}
