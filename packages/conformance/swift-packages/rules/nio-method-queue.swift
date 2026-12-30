/// @always @skipsCrashes
func popShrinksOrEmpties(_ q: HTTPServerRequestMethodQueue) -> Bool {
  var copy = q
  var pops = 0
  while copy.popFirst() != nil { pops += 1; if pops > 9 { return false } }
  return true
}
