public struct NetworkTraffic: Equatable, Sendable {
  public var down: Double
  public var up: Double
  public var total: Double { down + up }

  public init(down: Double = 0, up: Double = 0) {
    self.down = down
    self.up = up
  }

  public static func + (lhs: Self, rhs: Self) -> Self {
    Self(down: lhs.down + rhs.down, up: lhs.up + rhs.up)
  }
}

public struct NetworkSample: Sendable {
  private struct Counter: Sendable {
    let received: UInt64
    let sent: UInt64
    let started: UInt64
  }

  private let time: Double
  private var counters = [Int32: Counter]()

  /// nettop -P reports one cumulative row per process. Read from the right
  /// because process names may themselves contain periods or commas.
  public init?(csv: String, time: Double, startTime: (Int32) -> UInt64) {
    var lines = csv.split(whereSeparator: \.isNewline).makeIterator()
    guard let header = lines.next(), header.split(separator: ",") == ["bytes_in", "bytes_out"] else { return nil }
    self.time = time
    while let line = lines.next() {
      var fields = line.split(separator: ",", omittingEmptySubsequences: false)
      if fields.last?.isEmpty == true { fields.removeLast() }
      guard fields.count >= 3, let sent = UInt64(fields.removeLast()),
            let received = UInt64(fields.removeLast()), let name = fields.last,
            let dot = name.lastIndex(of: "."), let pid = Int32(name[name.index(after: dot)...]), pid > 0 else { continue }
      counters[pid] = Counter(received: received, sent: sent, started: startTime(pid))
    }
  }

  public func rates(since previous: Self) -> [Int32: NetworkTraffic] {
    let elapsed = time - previous.time
    guard elapsed > 0, elapsed.isFinite else { return [:] }
    var result = [Int32: NetworkTraffic]()
    for (pid, counter) in counters {
      guard let old = previous.counters[pid], counter.started == old.started else { continue }
      func rate(_ current: UInt64, _ before: UInt64) -> Double {
        current > before ? Double(current - before) / elapsed : 0
      }
      let traffic = NetworkTraffic(down: rate(counter.received, old.received), up: rate(counter.sent, old.sent))
      if traffic.total > 0 { result[pid] = traffic }
    }
    return result
  }
}
