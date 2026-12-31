final class Log { private(set) var lines: Int; init(lines: Int) { self.lines = lines }; convenience init() { self.init(lines: 0) }; func add() { lines += 1 } }
struct Service {
  private let log: Log
  private(set) var calls = 0
  init(log: Log) { self.log = log }
  mutating func call() { if calls < 2 { calls += 1; log.add() } }
  func isSame() -> Bool { log.lines == calls }
}
/// @always
func ok(_ service: Service) -> Bool { service.isSame() }
