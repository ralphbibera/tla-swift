var price = 0.1
func step() { while price < 1 { price += 0.2 } }
/// @always
func ok() -> Bool { price != 1.0999999999999999 }
