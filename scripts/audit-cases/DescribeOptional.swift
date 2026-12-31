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
var text = ""
func step() {
  let some: Int? = 3; let none: Int? = nil; text = String(describing: some) + String(describing: none)
}
/// @always
func ok() -> Bool { text != "Optional(3)nil" }
