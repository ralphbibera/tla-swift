/// A Swift check or parameterized invariant: a Boolean formula evaluated in every state.
public struct ContractCheck {
  public let name: String
  public let body: ContractExpression
  public let parameters: [ContractActionParameter]

  public init(name: String, body: ContractExpression, parameters: [ContractActionParameter] = []) {
    self.name = name
    self.body = body
    self.parameters = parameters
  }

  var tlaText: String {
    guard !parameters.isEmpty else { return body.tlaText }
    let bounds = parameters.map { "\($0.name) \\in \($0.domain)" }.joined(separator: ", ")
    return "(\\A \(bounds) : \(body.tlaText))"
  }
}

extension ContractExpression {
  /// Forces evaluation of a Swift value while making the result safe for an invariant.
  func checkedValue() -> Self {
    let equality = "(\(tlaText) = \(tlaText))"
    return ContractExpression(text: equality, references: references)
  }
}
