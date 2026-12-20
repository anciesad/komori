import Foundation

/// What macOS says about one permission, as onboarding sees it.
public enum PermState: Equatable, Sendable {
  case granted, notAsked, denied
}

/// First-launch logic with no UI and no macOS calls, so it can be tested with made-up permission answers.
///
/// Screens: hello, one step per permission, "not granted" for a step, waiting in the notch while a macOS prompt
/// or System Settings is up, and done. The island only draws what `screen` says; every decision lives here.
///
/// Rules (Alex, 20.12):
/// - a step moves on only when macOS really reports the access, never on a button press alone;
/// - while a prompt is up the island steps aside into the notch, so it never covers the prompt;
/// - a step that is already granted is never shown (also after a relaunch in the middle of first launch);
/// - "Later" and "Skip" always move on.
public struct OnboardFlow: Equatable, Sendable {
  public enum Screen: Equatable, Sendable {
    case hello
    /// Step i (0-based): the explanation with "Later" and "Allow".
    case step(Int)
    /// Step i came back without access: "Skip" and "Open Settings".
    case denied(Int)
    /// Step i is waiting in the notch for a macOS prompt or System Settings.
    case waiting(Int)
    case done
  }

  /// How a step gets its answer.
  public enum Answer: Equatable, Sendable {
    /// A macOS prompt whose answer we can read (Bluetooth, folders, calendars): a refusal ends the wait at once.
    case prompt
    /// A switch in System Settings (Accessibility, screen recording): macOS never reports "no", so the wait times out.
    case settings
  }

  public let answers: [Answer]
  public private(set) var screen: Screen = .hello

  /// Waiting: when it started, the step's state at that moment, and how long the pointer has been on the notch.
  private var waitStart: Date?
  private var waitInitial: PermState?
  private var hoverStart: Date?

  /// How long to wait for a prompt we can read, and for a switch in Settings, before coming back by ourselves.
  public var promptTimeout: TimeInterval = 180
  public var settingsTimeout: TimeInterval = 60
  /// The pointer brings the island back from the notch only if it rests there this long, and not right after leaving:
  /// on the way to a prompt just under the notch it must not pop back over the prompt.
  public var hoverDwell: TimeInterval = 0.8
  public var hoverGrace: TimeInterval = 1.5

  public init(answers: [Answer]) { self.answers = answers }

  public var count: Int { answers.count }

  /// The step the screen belongs to, if any.
  public var stepIndex: Int? {
    switch screen {
    case .step(let i), .denied(let i), .waiting(let i): i
    case .hello, .done: nil
    }
  }

  /// The number saved between launches and used by the island: 0 hello, 1…count steps, count + 1 done.
  public var position: Int {
    switch screen {
    case .hello: 0
    case .step(let i), .denied(let i), .waiting(let i): i + 1
    case .done: count + 1
    }
  }

  public var isWaiting: Bool { if case .waiting = screen { true } else { false } }
  public var isDenied: Bool { if case .denied = screen { true } else { false } }

  // MARK: Events

  /// First launch starts at hello; a relaunch in the middle continues from the saved step, skipping granted ones.
  public mutating func start(saved: Int?, state: (Int) -> PermState) {
    clearWait()
    if let s = saved, (1...count + 1).contains(s) {
      screen = firstOpen(from: s - 1, state: state)
    } else {
      screen = .hello
    }
  }

  /// "Start", "Later", "Skip": the next step that isn't granted yet, or done.
  public mutating func next(state: (Int) -> PermState) {
    clearWait()
    switch screen {
    case .hello: screen = firstOpen(from: 0, state: state)
    case .step(let i), .denied(let i), .waiting(let i): screen = firstOpen(from: i + 1, state: state)
    case .done: break
    }
  }

  /// "Allow" or "Open Settings": step aside into the notch and wait. Does nothing if already waiting.
  public mutating func wait(now: Date, state: (Int) -> PermState) {
    guard let i = stepIndex, !isWaiting else { return }
    screen = .waiting(i)
    waitStart = now
    waitInitial = state(i)
    hoverStart = nil
  }

  /// Called often (twice a second) and whenever permissions change.
  public mutating func tick(now: Date, state: (Int) -> PermState) {
    guard let i = stepIndex else { return }
    let st = state(i)
    // Granted, on any page of the step: move on.
    if st == .granted {
      clearWait()
      screen = firstOpen(from: i + 1, state: state)
      return
    }
    guard isWaiting, let start = waitStart else { return }
    let answered = answers[i] == .prompt && waitInitial == .notAsked && st == .denied
    let limit = answers[i] == .prompt && waitInitial == .notAsked ? promptTimeout : settingsTimeout
    if answered || now.timeIntervalSince(start) >= limit { comeBack(i) }
  }

  /// The pointer is over the island in the notch (true) or not (false).
  public mutating func pointer(onNotch: Bool, now: Date) {
    guard case .waiting(let i) = screen, let start = waitStart else { hoverStart = nil; return }
    guard onNotch, now.timeIntervalSince(start) >= hoverGrace else { hoverStart = nil; return }
    if let h = hoverStart {
      if now.timeIntervalSince(h) >= hoverDwell { comeBack(i) }
    } else {
      hoverStart = now
    }
  }

  /// Back from the notch now, without access: the "not granted" page. Does nothing unless waiting.
  public mutating func stopWaiting() {
    if case .waiting(let i) = screen { comeBack(i) }
  }

  /// For the debug command `onboard N`.
  public mutating func jump(to position: Int) {
    clearWait()
    let p = max(0, min(position, count + 1))
    screen = p == 0 ? .hello : p == count + 1 ? .done : .step(p - 1)
  }

  // MARK: Helpers

  private mutating func comeBack(_ i: Int) {
    clearWait()
    screen = .denied(i)
  }

  private mutating func clearWait() {
    waitStart = nil
    waitInitial = nil
    hoverStart = nil
  }

  private func firstOpen(from i: Int, state: (Int) -> PermState) -> Screen {
    var j = max(0, i)
    while j < count, state(j) == .granted { j += 1 }
    return j < count ? .step(j) : .done
  }
}
