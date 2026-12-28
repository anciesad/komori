/// One sampled process or a group rooted at an app. Never merge unrelated apps by display name.
public struct LoadProcess: Identifiable, Equatable, Sendable {
  public let pid: Int32
  public let parent: Int32
  public let name: String
  public let started: UInt64
  public private(set) var mem: Double
  public private(set) var cpu: Double
  public enum Metric: Sendable { case memory, cpu, network }
  public private(set) var traffic = NetworkTraffic()
  public private(set) var members: [Self] = []
  public var id: String { members.isEmpty ? "\(pid)-\(started)" : "group-\(pid)-\(started)" }
  public var isWebKit: Bool { name.hasPrefix("com.apple.WebKit.") }

  public init(pid: Int32, parent: Int32, name: String, started: UInt64, mem: Double, cpu: Double) {
    self.pid = pid
    self.parent = parent
    self.name = name
    self.started = started
    self.mem = mem
    self.cpu = cpu
  }

  public static func groups(_ rows: [Int32: Self], apps: Set<Int32>) -> [Self] {
    var groups: [Int32: [Self]] = [:]
    for row in rows.values {
      var root = row
      for _ in 0..<24 {
        guard !apps.contains(root.pid), root.parent > 1, let up = rows[root.parent],
              up.pid != root.pid else { break }
        root = up
      }
      // WebKit services are launched independently by macOS.
      groups[root.isWebKit ? -1 : root.pid, default: []].append(row)
    }
    return groups.compactMap { pid, members in
      guard let root = rows[pid] ?? members.min(by: { $0.pid < $1.pid }) else { return nil }
      if members.count == 1 { return root }
      var group = Self(pid: pid, parent: root.parent, name: pid == -1 ? "WebKit" : root.name,
                       started: pid == -1 ? 0 : root.started, mem: 0, cpu: 0)
      for row in members { group.mem += row.mem; group.cpu += row.cpu }
      group.members = members
      return group
    }
  }

  public func withTraffic(_ rates: [Int32: NetworkTraffic]) -> Self {
    var copy = self
    if members.isEmpty {
      copy.traffic = rates[pid] ?? NetworkTraffic()
    } else {
      copy.members = members.map { $0.withTraffic(rates) }
      copy.traffic = copy.members.reduce(NetworkTraffic()) { $0 + $1.traffic }
    }
    return copy
  }

  public func value(for metric: Metric) -> Double {
    switch metric {
    case .memory: mem
    case .cpu: cpu
    case .network: traffic.total
    }
  }

  public static func ranked(_ rows: [Self], by metric: Metric) -> [Self] {
    rows.sorted {
      let a = $0.value(for: metric), b = $1.value(for: metric)
      return a == b ? $0.pid < $1.pid : a > b
    }
  }
}

extension LoadProcess {
  /// A shared renderer cannot be attributed to any one tab.
  public static func uniqueTabs(_ text: String) -> [Int32: String] {
    var names: [Int32: String] = [:]
    var seen = Set<Int32>()
    for line in text.split(whereSeparator: \.isNewline) {
      let pair = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
      guard pair.count == 2, let pid = Int32(pair[0]), pid > 0 else { continue }
      if seen.insert(pid).inserted, !pair[1].isEmpty { names[pid] = String(pair[1]) }
      else { names[pid] = nil }
    }
    return names
  }
}
