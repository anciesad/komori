import Testing
@testable import KomoriCore

@Suite struct OrphanRuleTests {
  let command = #"/usr/bin/log stream --predicate process == "x""#

  @Test func onlyAdoptedCopiesOfTheSameCommand() {
    let ps = """
      501     1 \(command)
    79159 79155 \(command)
      777     1 \(command) AND more
      888     1 /usr/bin/log stream
     1001     1 \(command)
    """
    #expect(OrphanRule.pids(ps: ps, command: command) == [501, 1001])
  }

  @Test func brokenOutput() {
    #expect(OrphanRule.pids(ps: "", command: command).isEmpty)
    #expect(OrphanRule.pids(ps: "abc\n1 1\n  \n0 1 \(command)", command: command).isEmpty)
  }
}
