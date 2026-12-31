struct Temperature {
  private(set) var celsius = 0
  init() {}
  var kelvin: Int { get { celsius + 273 } set { celsius = newValue - 273 } }
}
/// @always
func ok(_ temperature: Temperature) -> Bool { temperature.celsius > -273 }
