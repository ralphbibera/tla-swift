public final class Price { public let n: Int; public init(_ n: Int) { self.n = n } }
public func find(_ n: Int) -> Price { Price(10 / n) }
public func pay(_ n: Int = find(0).n) -> Int { n }
