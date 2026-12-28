import Testing
import KomoriCore

struct LoadProcessTests {
  private func row(_ pid: Int32, _ parent: Int32, _ name: String, _ mem: Double, _ cpu: Double) -> LoadProcess {
    LoadProcess(pid: pid, parent: parent, name: name, started: UInt64(pid), mem: mem, cpu: cpu)
  }

  @Test func rankedMembers() throws {
    let rows = [10: row(10, 1, "Browser", 2, 1), 11: row(11, 10, "Helper", 8, 2),
                12: row(12, 11, "Renderer", 1, 8), 13: row(13, 10, "Browser", 6, 13)] as [Int32: LoadProcess]
    let groups = LoadProcess.groups(rows, apps: [10, 13])
    #expect(groups.count == 2)
    let group = try #require(groups.first { $0.pid == 10 })
    #expect(group.mem == 11 && group.cpu == 11)
    #expect(LoadProcess.ranked(group.members, by: .memory).map(\.pid) == [11, 10, 12])
    #expect(LoadProcess.ranked(group.members, by: .cpu).map(\.pid) == [12, 11, 10])
    #expect(LoadProcess.ranked(groups, by: .cpu).first?.pid == 13)
  }

  @Test func independentWebKitProcesses() {
    let rows: [Int32: LoadProcess] = [2: row(2, 1, "com.apple.WebKit.WebContent", 5, 2),
                                     3: row(3, 1, "com.apple.WebKit.GPU", 6, 1)]
    let groups = LoadProcess.groups(rows, apps: [])
    #expect(groups.count == 1)
    #expect(groups.first?.members.count == 2)
    #expect(groups.first?.pid == -1)
  }

  @Test func onlyUnambiguousTabs() {
    let text = "32\tNews\n32\tForum\n33\tOne\n32\tThird\n0\tMissing\n34\t\n"
    #expect(LoadProcess.uniqueTabs(text) == [33: "One"])
  }

  @Test func reusedPIDHasNewIdentity() {
    let a = row(12, 1, "Helper", 1, 1)
    let b = LoadProcess(pid: 12, parent: 1, name: "Helper", started: 123, mem: 1, cpu: 1)
    #expect(a.id != b.id)
  }
}
