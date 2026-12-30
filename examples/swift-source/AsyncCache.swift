actor ImageCache {
  var hasEntry: Bool = false
  var loads: Int = 0

  func fetchFromNetwork() async {}

  func load() async {
    if hasEntry { return }
    await fetchFromNetwork()
    hasEntry = true
    loads += 1
  }
}

let cache = ImageCache()

/// @always
func loadsAtMostOnce() -> Bool {
  return cache.loads <= 1
}
