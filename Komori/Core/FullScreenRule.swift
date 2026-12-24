/// Decides whether an app is full screen on a display, from what WindowServer reports about it.
public enum FullScreenRule {
  /// The type WindowServer gives to a full-screen (or Split View) space; an ordinary desktop is 0.
  public static let fullScreenSpaceType = 4

  /// - Parameters:
  ///   - spaceType: type of the display's current space, nil if macOS didn't say.
  ///   - menuBar: a menu bar window is listed on the display.
  ///   - covering: a normal window as wide as the display reaches down to its bottom.
  ///
  /// The menu bar alone can't tell: macOS 27 can keep its window listed in a full-screen space too.
  /// It still catches apps that cover the desktop without a space of their own.
  /// A covering window is always required, so Split View doesn't count.
  public static func isFullScreen(spaceType: Int?, menuBar: Bool, covering: Bool) -> Bool {
    covering && (spaceType == fullScreenSpaceType || !menuBar)
  }

  /// The current space's type for a display in the list from `SLSCopyManagedDisplaySpaces`.
  /// With "Displays have separate Spaces" off there is one shared entry, "Main".
  public static func spaceType(in displays: [[String: Any]], display uuid: String?) -> Int? {
    func id(_ d: [String: Any]) -> String? { d["Display Identifier"] as? String }
    let entry = displays.first { uuid != nil && id($0) == uuid } ?? displays.first { id($0) == "Main" }
    return (entry?["Current Space"] as? [String: Any])?["type"] as? Int
  }
}
