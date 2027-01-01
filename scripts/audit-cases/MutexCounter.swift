import Synchronization
struct Bank { var cents = 0; var log: [String] = [] }
struct Poor: Error { let missing: Int }
final class Account: Sendable {
  private let bank = Mutex(Bank())
  var cents: Int { bank.withLock { $0.cents } }
  func add(_ n: Int) { bank.withLock { $0.cents += n; $0.log.append("add") } }
  func pay(_ n: Int) throws -> Int { try bank.withLock { b in guard b.cents >= n else { throw Poor(missing: n - b.cents) }; b.cents -= n; return b.log.count } }
}
var r = 0
func step() { let a = Account(); a.add(5); a.add(2); do { r = try a.pay(3) * 100; r += try a.pay(9) } catch let e as Poor { r += e.missing } catch {}; r = r * 10 + a.cents }
/// @always
func ok() -> Bool { r != 2054 }
