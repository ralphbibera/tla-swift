/// @always @skipsCrashes
func closedStaysClosed(_ before: AggregatorState, _ after: AggregatorState) -> Bool {
  if case .closed = before { if case .closed = after { return true } else { return false } }
  return true
}
