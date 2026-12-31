protocol Shape { var area: Int { get } }
struct Square: Shape { var area = 1 }
struct Circle: Shape { var area = 2 }
class Animal {}
final class Dog: Animal {}
enum Mode { case on, off(Int) }
enum Fail: Error { case net }
struct Outer { struct Inner {} }
struct Named: CustomStringConvertible { var description: String { "n!" } }
enum Own: CustomStringConvertible { case a; var description: String { "own" } }
func isSame<A, B>(_ a: A, _ b: B) -> Bool { A.self == B.self }
var n = 0
func step() {
  let items: [Any] = [1, "a"]; n = items.filter { type(of: $0) == String.self }.count
}
/// @always
func ok() -> Bool { n != 1 }
