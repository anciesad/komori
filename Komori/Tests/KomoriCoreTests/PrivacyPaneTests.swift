import Testing
import KomoriCore

@Test func privacyDestinations() {
  let anchors = ["Accessibility", "Bluetooth", "FilesAndFolders", "ScreenCapture", "AudioCapture", "Calendars", "Reminders", "Camera", "Automation"]
  #expect(PrivacyPane.allCases.count == anchors.count)
  for (pane, anchor) in zip(PrivacyPane.allCases, anchors) {
    let links = pane.links
    #expect(links.count == 3)
    #expect(links.allSatisfy { $0.scheme == "x-apple.systempreferences" })
    #expect(links.prefix(2).allSatisfy { $0.query == "Privacy_" + anchor })
    #expect(links.last?.query == nil)
  }
  #expect(PrivacyPane.calendar(eventsGranted: false) == .calendars)
  #expect(PrivacyPane.calendar(eventsGranted: true) == .reminders)
}
