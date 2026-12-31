private var stored = 0
var total: Int { get { stored } set { stored = newValue * 2 } }
/// @always
func ok() -> Bool { stored != 6 }
