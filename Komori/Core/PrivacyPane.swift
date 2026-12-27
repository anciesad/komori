import Foundation

public enum PrivacyPane: String, CaseIterable {
  case accessibility = "Privacy_Accessibility"
  case bluetooth = "Privacy_Bluetooth"
  case folders = "Privacy_FilesAndFolders"
  case screen = "Privacy_ScreenCapture"
  case audio = "Privacy_AudioCapture"
  case calendars = "Privacy_Calendars"
  case reminders = "Privacy_Reminders"
  case camera = "Privacy_Camera"
  case automation = "Privacy_Automation"

  public static func calendar(eventsGranted: Bool) -> Self {
    eventsGranted ? .reminders : .calendars
  }

  public var links: [URL] {
    let modern = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
    return ["\(modern)?\(rawValue)", "x-apple.systempreferences:com.apple.preference.security?\(rawValue)", modern]
      .compactMap { URL(string: $0) }
  }
}
