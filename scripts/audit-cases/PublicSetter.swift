public struct Gauge {
  public init() {}
  private var value = 0
  public subscript(_ key: Int) -> Int {
    get { value }
    set { value = key + newValue }
  }
}

/// @always @public
func ok(_ gauge: Gauge) -> Bool { gauge[0] < 4 }
