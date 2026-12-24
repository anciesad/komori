import Testing
@testable import KomoriCore

@Suite struct MicrophoneRuleTests {
  @Test func systemAudioAloneIsNotACall() {
    #expect(MicrophoneRule.listeners(inputDevices: [0], anyInputDeviceRunning: { false }).isEmpty)
    #expect(MicrophoneRule.listeners(inputDevices: [], anyInputDeviceRunning: { true }).isEmpty)
  }

  @Test func onlyTheAppWithAMicrophoneCounts() {
    #expect(MicrophoneRule.listeners(inputDevices: [0, 1, 2], anyInputDeviceRunning: { true }) == [1, 2])
  }

  @Test func unnamedDeviceStillCountsWhileAMicrophoneRecords() {
    #expect(MicrophoneRule.listeners(inputDevices: [0, 0], anyInputDeviceRunning: { true }) == [0, 1])
  }
}
