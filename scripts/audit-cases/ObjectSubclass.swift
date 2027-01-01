// audit: refused
class Animal { var n = 0; init() {} }
final class Dog: Animal {}
var n = 0
func use(_ dog: Dog) { n = dog.n + 1 }
/// @always
func ok() -> Bool { n == 0 }
