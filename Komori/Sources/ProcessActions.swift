import AppKit
import KomoriCore

extension LoadProcess {
  var isCurrent: Bool { pid > 0 && started != 0 && SystemLoad.startTime(pid) == started }

  var regularApp: NSRunningApplication? {
    guard isCurrent, let app = NSRunningApplication(processIdentifier: pid),
          app.activationPolicy == .regular, !app.isTerminated else { return nil }
    return app
  }

  var fileURL: URL? {
    if let url = regularApp?.bundleURL { return url }
    guard isCurrent else { return nil }
    var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
    let size = UInt32(path.count)
    guard proc_pidpath(pid, &path, size) > 0 else { return nil }
    return URL(fileURLWithPath: String(cString: path))
  }

  func openProcess() {
    if let app = regularApp, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
       app.activate(options: [.activateAllWindows]) { return }
    showInMonitor()
  }

  func showInMonitor() {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
    NSWorkspace.shared.openApplication(at: url, configuration: .init()) { app, _ in
      guard let app, AXIsProcessTrusted() else { return }
      DispatchQueue.global(qos: .userInitiated).async {
        MonitorSearch.find(self, in: app)
      }
    }
  }

  func confirmQuit() {
    guard let app = regularApp, app != .current, app.bundleIdentifier != "com.apple.finder" else { return }
    NSApp.activate()
    let alert = NSAlert()
    alert.messageText = L("Завершить «%@»?", app.localizedName ?? name)
    alert.informativeText = L("Все окна приложения будут закрыты.")
    alert.icon = app.icon
    alert.addButton(withTitle: L("Отмена"))
    alert.addButton(withTitle: L("Завершить")).hasDestructiveAction = true
    guard alert.runModal() == .alertSecondButtonReturn, isCurrent, !app.isTerminated else { return }
    if !app.terminate() { showInMonitor() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { SystemLoad.shared.refreshTop() }
  }
}

private enum MonitorSearch {
  static func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    AXUIElementCopyAttributeValue(element, key as CFString, &result)
    return result
  }

  // Only inspect the monitor's own toolbar and process table, never send global keystrokes.
  static func find(_ process: LoadProcess, in app: NSRunningApplication) {
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    for _ in 0..<18 {
      Thread.sleep(forTimeInterval: 0.12)
      guard !app.isTerminated else { return }
      guard app.isActive, let window = (value(root, kAXWindowsAttribute) as? [AXUIElement])?.first else { continue }
      var queue = [window]
      var search: AXUIElement?
      var table: AXUIElement?
      for _ in 0..<80 {
        guard !queue.isEmpty else { break }
        let item = queue.removeFirst()
        let role = value(item, kAXRoleAttribute) as? String
        if role == kAXTableRole || role == kAXOutlineRole { table = item; continue }
        if role == kAXTextFieldRole, value(item, kAXSubroleAttribute) as? String == kAXSearchFieldSubrole {
          search = item
          continue
        }
        queue += value(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
      }
      guard let search, app.isActive else { continue }
      let query = process.regularApp?.localizedName ?? process.name
      guard AXUIElementSetAttributeValue(search, kAXValueAttribute as CFString, query as CFString) == .success else { continue }
      AXUIElementPerformAction(search, kAXConfirmAction as CFString)
      guard let table, process.isCurrent else { return }
      // Resolve identical helper names using the PID column when it is visible.
      for _ in 0..<5 {
        Thread.sleep(forTimeInterval: 0.22)
        guard app.isActive, value(search, kAXValueAttribute) as? String == query else { return }
        let columns = value(table, kAXColumnsAttribute) as? [AXUIElement] ?? []
        guard let column = columns.first(where: { col in
          if let header = value(col, kAXHeaderAttribute), CFGetTypeID(header) == AXUIElementGetTypeID() {
            let title = value(header as! AXUIElement, kAXTitleAttribute) as? String
            if title == "PID" { return true }
          }
          return (value(col, kAXIdentifierAttribute) as? String)?.lowercased() == "pid"
        }) else { return }
        let cells = value(column, kAXChildrenAttribute) as? [AXUIElement] ?? []
        let rows = value(table, kAXRowsAttribute) as? [AXUIElement] ?? []
        guard cells.count == rows.count, rows.count <= 120 else { continue }
        for (index, cell) in cells.enumerated() {
          let label = (value(cell, kAXChildrenAttribute) as? [AXUIElement])?.first ?? cell
          guard value(label, kAXValueAttribute) as? String == String(process.pid), process.isCurrent else { continue }
          AXUIElementSetAttributeValue(rows[index], kAXSelectedAttribute as CFString, kCFBooleanTrue)
          AXUIElementPerformAction(rows[index], "AXScrollToVisible" as CFString)
          return
        }
      }
      return
    }
  }
}

/// Read tab titles only while inspecting WebKit, with existing Safari access.
enum SafariProcesses {
  static func run(pid: Int32 = 0, title: String = "") async -> String {
    guard Prefs.shared.browserTabs, let url = Res.url("SafariProcesses.applescript") else { return "" }
    return await Task.detached(priority: .userInitiated) {
      guard Permissions.automation(MediaBrowser.safari.id, prompt: false) == .granted else { return "" }
      let task = Process(), pipe = Pipe()
      task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
      task.arguments = [url.path, String(pid), title]
      task.standardOutput = pipe
      task.standardError = FileHandle.nullDevice
      do { try task.run() } catch { return "" }
      DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if task.isRunning { task.terminate() } }
      let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
      task.waitUntilExit()
      return task.terminationStatus == 0 ? String(decoding: bytes, as: UTF8.self) : ""
    }.value
  }
}
