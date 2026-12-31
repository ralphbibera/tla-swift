final class U { var age: Int; init(_ a: Int) { age = a } }
final class VM { var us: [U] = [U(3), U(1)]; var c: [Int: Int] = [:]; init() {}
 func go() { us.sort { $0.age < $1.age }; c[1, default: 0] += us[0].age; c[1]! *= 10; us.last?.age += 4 } }
/// @always
func ok(_ v: VM) -> Bool { !(v.us[0].age == 1 && v.c[1] == 10 && v.us[1].age == 7) }
