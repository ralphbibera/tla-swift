// audit: refused
struct Token: ~Copyable { var list: [Int] = []; deinit { _ = list[0] } }
func use() { _ = Token() }
