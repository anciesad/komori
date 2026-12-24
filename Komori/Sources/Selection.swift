import AppKit

/// The text selected in the app in front: take it for translation and put the result back in its place.
final class Selection {
  /// The field where the selection was: Replace puts the translation there.
  private var field: AXUIElement?
  /// The selection as Accessibility gave it; nil when it had to be copied with ⌘C.
  private var fieldSelection: String?
  private var app: NSRunningApplication?

  /// Grab the selected text: through Accessibility first, otherwise by copying with ⌘C and restoring the clipboard.
  func grab(_ done: @escaping (String?) -> Void) {
    app = NSWorkspace.shared.frontmostApplication
    field = nil
    fieldSelection = nil
    let sys = AXUIElementCreateSystemWide()
    var focused: CFTypeRef?
    if AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let f = focused {
      let el = f as! AXUIElement
      field = el
      var sel: CFTypeRef?
      if AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &sel) == .success,
         let s = sel as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        fieldSelection = s
        done(s); return
      }
    }
    // Browsers and Electron often don't expose the selection: copy it ourselves and restore the clipboard.
    let pb = NSPasteboard.general
    let saved = Self.snapshot(pb)
    let before = pb.changeCount
    ShelfStore.shared.ignoreClipboard(for: 1.2)
    Self.key(8, .maskCommand) // C
    // Browsers and Electron can take a few tenths of a second to copy.
    Self.wait(tries: 12, every: 0.04) { pb.changeCount != before } done: { copied in
      let text = copied ? pb.string(forType: .string) : nil
      // Nothing was selected: the clipboard is as it was, so leave it alone.
      if copied { Self.restore(pb, saved) }
      done(text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? text : nil)
    }
  }

  /// Put the translation in place of the selection: through Accessibility, otherwise by pasting with ⌘V and restoring the clipboard.
  /// The island must have given the keyboard back by now, or ⌘V lands in the island itself.
  /// `failed`: the app didn't come forward, the translation stays on the clipboard.
  func replace(with text: String, failed: @escaping () -> Void) {
    guard let f = field, let selection = fieldSelection else { pasteOver(text, failed); return }
    let before = Self.string(f, kAXValueAttribute)
    guard AXUIElementSetAttributeValue(f, kAXSelectedTextAttribute as CFString, text as CFString) == .success else { pasteOver(text, failed); return }
    // Chromium and Electron (browsers, Slack, Discord, Claude) answer "success" and change nothing, so look at the field itself.
    Self.wait(tries: 6, every: 0.04) {
      if let before, !before.isEmpty, let now = Self.string(f, kAXValueAttribute) { return now != before }
      return Self.string(f, kAXSelectedTextAttribute).map { $0 != selection } ?? false
    } done: { changed in
      if changed || text == selection {
        komoriLog("selection: replaced through Accessibility")
      } else {
        self.pasteOver(text, failed)
      }
    }
  }

  private func pasteOver(_ text: String, _ failed: @escaping () -> Void) {
    guard let app, !app.isTerminated else { keep(text); failed(); return }
    if !app.isActive { app.activate() }
    // Paste only into the app the text came from, never into whatever happens to be in front.
    Self.wait(tries: 20, every: 0.05) {
      NSApp.keyWindow == nil && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    } done: { ready in
      guard ready else {
        komoriLog("selection: \(app.bundleIdentifier ?? "the app") didn't come forward, left on the clipboard")
        self.keep(text); failed(); return
      }
      let pb = NSPasteboard.general
      let saved = Self.snapshot(pb)
      let item = NSPasteboardItem()
      item.setString(text, forType: .string)
      // Clipboard managers skip what's marked as passing through (nspasteboard.org).
      item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
      pb.clearContents()
      pb.writeObjects([item])
      let ours = pb.changeCount
      ShelfStore.shared.ignoreClipboard(for: 1.5)
      Self.key(9, .maskCommand) // V
      komoriLog("selection: replaced by pasting into \(app.bundleIdentifier ?? "?")")
      // Electron reads the clipboard late; something copied meanwhile stays.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if pb.changeCount == ours { Self.restore(pb, saved) } }
    }
  }

  private func keep(_ text: String) {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
    ShelfStore.shared.ignoreClipboard(for: 1.2)
  }

  // MARK: Helpers

  private static func string(_ el: AXUIElement, _ attribute: String) -> String? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, attribute as CFString, &v) == .success ? v as? String : nil
  }

  /// Check now, then again every `every` seconds, up to `tries` more times.
  private static func wait(tries: Int, every: TimeInterval, until ok: @escaping () -> Bool, done: @escaping (Bool) -> Void) {
    if ok() { done(true); return }
    guard tries > 0 else { done(false); return }
    DispatchQueue.main.asyncAfter(deadline: .now() + every) { wait(tries: tries - 1, every: every, until: ok, done: done) }
  }

  private static func key(_ code: CGKeyCode, _ flags: CGEventFlags) {
    let src = CGEventSource(stateID: .combinedSessionState)
    for down in [true, false] {
      let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
      e?.flags = flags
      e?.post(tap: .cghidEventTap)
    }
  }

  private static func snapshot(_ pb: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
    (pb.pasteboardItems ?? []).map { it in it.types.compactMap { t in it.data(forType: t).map { (t, $0) } } }
  }

  private static func restore(_ pb: NSPasteboard, _ items: [[(NSPasteboard.PasteboardType, Data)]]) {
    pb.clearContents()
    let objs: [NSPasteboardItem] = items.map { pairs in
      let it = NSPasteboardItem()
      for (t, d) in pairs { it.setData(d, forType: t) }
      return it
    }
    if !objs.isEmpty { pb.writeObjects(objs) }
    ShelfStore.shared.ignoreClipboard(for: 1)
  }
}
