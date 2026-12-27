import Foundation
import Testing
@testable import KomoriCore

/// Made-up macOS answers for the five onboarding steps:
/// 0 Accessibility, 1 Bluetooth, 2 folders, 3 screen recording, 4 calendars.
private final class FakeMac {
  var states: [PermState] = Array(repeating: .notAsked, count: 5)
  var now = Date(timeIntervalSince1970: 0)
  func state(_ i: Int) -> PermState { states[i] }
  func pass(_ s: TimeInterval) { now += s }
}

private func makeFlow() -> OnboardFlow {
  OnboardFlow(answers: [.settings, .prompt, .prompt, .settings, .prompt])
}

@Suite("First launch")
struct OnboardFlowTests {
  @Test func startsAtHelloAndGoesToFirstStep() {
    let mac = FakeMac()
    var f = makeFlow()
    f.start(saved: nil, state: mac.state)
    #expect(f.screen == .hello)
    f.next(state: mac.state)
    #expect(f.screen == .step(0))
    #expect(f.position == 1)
  }

  @Test func allowWaitsInTheNotchAndMovesOnOnlyWhenGranted() {
    let mac = FakeMac()
    var f = makeFlow()
    f.jump(to: 2) // Bluetooth
    f.wait(now: mac.now, state: mac.state)
    #expect(f.screen == .waiting(1))
    // Nothing answered yet: keeps waiting.
    for _ in 0..<10 { mac.pass(0.5); f.tick(now: mac.now, state: mac.state) }
    #expect(f.screen == .waiting(1))
    // Granted in the prompt: on to folders.
    mac.states[1] = .granted
    f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .step(2))
  }

  @Test func refusedPromptComesBackAtOnceWithSkip() {
    let mac = FakeMac()
    var f = makeFlow()
    f.jump(to: 3) // folders
    f.wait(now: mac.now, state: mac.state)
    mac.pass(2); mac.states[2] = .denied
    f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .denied(2))
    f.next(state: mac.state)
    #expect(f.screen == .step(3))
  }

  @Test func settingsSwitchTimesOutToNotGrantedThenLaterGrantStillMovesOn() {
    let mac = FakeMac()
    var f = makeFlow()
    f.jump(to: 1) // Accessibility, switched on in System Settings
    f.wait(now: mac.now, state: mac.state)
    mac.states[0] = .denied // our own note after asking; macOS never says "no" here
    mac.pass(30); f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .waiting(0))
    mac.pass(31); f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .denied(0))
    // Switched on a minute later while "not granted" is shown.
    mac.states[0] = .granted
    f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .step(1))
  }

  @Test func grantWhileStepPageIsShownMovesOnWithoutAnyButton() {
    let mac = FakeMac()
    var f = makeFlow()
    f.jump(to: 4) // screen recording page, nothing pressed
    mac.states[3] = .granted
    f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .step(4))
  }

  @Test func alreadyGrantedStepsAreSkipped() {
    let mac = FakeMac()
    mac.states = [.granted, .granted, .notAsked, .granted, .notAsked]
    var f = makeFlow()
    f.start(saved: nil, state: mac.state)
    f.next(state: mac.state)
    #expect(f.screen == .step(2))
    f.next(state: mac.state)
    #expect(f.screen == .step(4))
    f.next(state: mac.state)
    #expect(f.screen == .done)
  }

  @Test func relaunchContinuesFromSavedStepAndSkipsWhatWasGrantedMeanwhile() {
    // "Quit & Reopen" after switching screen recording on.
    let mac = FakeMac()
    mac.states = [.granted, .granted, .granted, .granted, .notAsked]
    var f = makeFlow()
    f.start(saved: 4, state: mac.state)
    #expect(f.screen == .step(4))
    var g = makeFlow()
    g.start(saved: 99, state: mac.state)
    #expect(g.screen == .hello)
  }

  @Test func relaunchOnLastStepWithEverythingGrantedGoesToDone() {
    let mac = FakeMac()
    mac.states = Array(repeating: .granted, count: 5)
    var f = makeFlow()
    f.start(saved: 5, state: mac.state)
    #expect(f.screen == .done)
  }

  @Test func pointerPassingTheNotchOnTheWayToThePromptDoesNotBringTheIslandBack() {
    let mac = FakeMac()
    var f = makeFlow()
    f.jump(to: 2)
    f.wait(now: mac.now, state: mac.state)
    // Right after "Allow" the pointer is still on the island.
    f.pointer(onNotch: true, now: mac.now)
    mac.pass(0.5); f.pointer(onNotch: true, now: mac.now)
    #expect(f.screen == .waiting(1))
    // Later it only crosses the notch.
    mac.pass(2); f.pointer(onNotch: true, now: mac.now)
    mac.pass(0.3); f.pointer(onNotch: false, now: mac.now)
    mac.pass(0.3); f.pointer(onNotch: true, now: mac.now)
    #expect(f.screen == .waiting(1))
    // Rests there: comes back.
    mac.pass(0.9); f.pointer(onNotch: true, now: mac.now)
    #expect(f.screen == .denied(1))
  }

  @Test func waitIsIgnoredWhenAlreadyWaitingOrNotOnAStep() {
    let mac = FakeMac()
    var f = makeFlow()
    f.wait(now: mac.now, state: mac.state)
    #expect(f.screen == .hello)
    f.jump(to: 2)
    f.wait(now: mac.now, state: mac.state)
    mac.pass(170)
    f.wait(now: mac.now, state: mac.state) // a second prompt in the same step must not restart the timer
    mac.pass(11); f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .denied(1))
  }

  @Test func openSettingsFromNotGrantedWaitsWithTheSettingsTimeout() {
    // A refused prompt step: the second visit goes to System Settings, where macOS reports nothing new.
    let mac = FakeMac()
    mac.states[1] = .denied
    var f = makeFlow()
    f.jump(to: 2)
    f.tick(now: mac.now, state: mac.state)
    f.wait(now: mac.now, state: mac.state)
    mac.pass(5); f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .waiting(1)) // "denied" at the start is not an answer
    mac.pass(56); f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .denied(1))
  }

  @Test func fullRunWithMixedAnswers() {
    let mac = FakeMac()
    var f = makeFlow()
    f.start(saved: nil, state: mac.state)
    f.next(state: mac.state)                                     // Accessibility
    f.wait(now: mac.now, state: mac.state)
    mac.pass(4); mac.states[0] = .granted
    f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .step(1))                                // Bluetooth
    f.next(state: mac.state)                                     // Later
    #expect(f.screen == .step(2))                                // folders
    f.wait(now: mac.now, state: mac.state)
    mac.pass(2); mac.states[2] = .denied
    f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .denied(2))
    f.next(state: mac.state)                                     // Skip
    #expect(f.screen == .step(3))                                // screen recording
    f.wait(now: mac.now, state: mac.state)
    mac.pass(10); mac.states[3] = .granted
    f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .step(4))                                // calendars
    f.wait(now: mac.now, state: mac.state)
    mac.pass(3); mac.states[4] = .granted
    f.tick(now: mac.now, state: mac.state)
    #expect(f.screen == .done)
    #expect(f.position == 6)
  }
}

@Test func extendedPermissionsResumeAndSkip() {
  var flow = OnboardFlow(answers: Array(repeating: .prompt, count: 11))
  var states = Array(repeating: PermState.granted, count: 11)
  states[5] = .notAsked
  states[7] = .notAsked
  states[10] = .denied
  flow.start(saved: 6) { states[$0] }
  #expect(flow.screen == .step(5))
  flow.next { states[$0] }
  #expect(flow.screen == .step(7))
  flow.wait(now: Date()) { states[$0] }
  states[7] = .denied
  flow.tick(now: Date()) { states[$0] }
  #expect(flow.screen == .denied(7))
  flow.next { states[$0] }
  #expect(flow.screen == .step(10))
  flow.next { states[$0] }
  #expect(flow.screen == .done)
}
