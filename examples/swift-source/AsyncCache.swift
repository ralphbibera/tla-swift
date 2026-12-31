actor ImageCache {
  var hasEntry: Bool = false
  var loads: Int = 0

  func fetchFromNetwork() async { await Task.yield() }

  func load() async {
    if hasEntry { return }
    await fetchFromNetwork()
    hasEntry = true
    loads += 1
  }

  /// @always
  func loadsAtMostOnce() -> Bool {
    return loads <= 1
  }
}

let cache = ImageCache()
