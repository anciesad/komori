import Testing
import KomoriCore

struct NetworkTrafficTests {
  private func sample(_ rows: String, _ time: Double, started: UInt64 = 1) throws -> NetworkSample {
    try #require(NetworkSample(csv: ",bytes_in,bytes_out,\n" + rows, time: time, startTime: { _ in started }))
  }

  @Test func measuresBothDirectionsOverActualInterval() throws {
    let before = try sample("app,helper.test.42,10,20,\nidle.7,1,2,", 10)
    let after = try sample("app,helper.test.42,18,50,\nidle.7,1,2,\nnew.8,900,900,", 12)
    #expect(after.rates(since: before) == [42: NetworkTraffic(down: 4, up: 15)])
  }

  @Test func ignoresInvalidCountersAndReusedIDs() throws {
    let before = try sample("app.42,100,200,", 10)
    let reset = try sample("app.42,10,20,\ninvalid", 11)
    let reused = try sample("other.42,500,600,", 11, started: 2)
    #expect(reset.rates(since: before).isEmpty)
    #expect(reused.rates(since: before).isEmpty)
    #expect(before.rates(since: reset).isEmpty)
    #expect(NetworkSample(csv: ",bytes_out,bytes_in,", time: 1, startTime: { _ in 1 }) == nil)
  }

  @Test func ranksByCombinedTrafficAndCountsEachMemberOnce() throws {
    func row(_ pid: Int32, _ parent: Int32) -> LoadProcess {
      LoadProcess(pid: pid, parent: parent, name: "app", started: 1, mem: 0, cpu: 0)
    }
    let groups = LoadProcess.groups([2: row(2, 1), 3: row(3, 2), 4: row(4, 1)], apps: [2, 4])
    let rates: [Int32: NetworkTraffic] = [2: .init(down: 5), 3: .init(up: 20), 4: .init(down: 23)]
    let list = LoadProcess.ranked(groups.map { $0.withTraffic(rates) }, by: .network)
    #expect(list.map(\.pid) == [2, 4])
    let first = try #require(list.first)
    #expect(first.traffic == NetworkTraffic(down: 5, up: 20))
    #expect(LoadProcess.ranked(first.members, by: .network).map(\.pid) == [3, 2])
  }
}
