import AppKit
import NaturalLanguage
import SwiftUI
import Translation

/// Translate the selection (Flow 14, option A). Select text in any app, press ⌃⌥T and the island expands
/// into the Translate page: the original on top, the translation below, Copy and Replace.
/// Offline translation through the system Translation framework; we detect the source language ourselves, the target defaults to the system language.
@Observable
final class Translator {
  static let shared = Translator()

  enum State: Equatable {
    case idle, working, done
    /// No language pack: which language is needed.
    case needsPack(Locale.Language)
    case failed(String)
  }

  var source = ""
  var result = ""
  var senses: [String] = []
  var state: State = .idle
  var from: Locale.Language?
  /// The actual target language: if the original is already in the chosen language, translate into English (or Russian).
  var actual: Locale.Language?
  var to: Locale.Language {
    didSet { UserDefaults.standard.set(to.minimalIdentifier, forKey: "translate.to"); if !source.isEmpty { run() } }
  }
  /// Languages available as targets (for the header menu).
  var targets: [Locale.Language] = []
  /// For "Download": a SwiftUI configuration under which the system shows the pack download.
  var download: TranslationSession.Configuration?

  /// The field where the selection was: Replace puts the translation there.
  @ObservationIgnored private var field: AXUIElement?
  @ObservationIgnored private var app: NSRunningApplication?
  @ObservationIgnored private var task: Task<Void, Never>?

  var isWord: Bool { !source.contains(where: \.isWhitespace) && source.count <= 32 }

  private init() {
    let saved = UserDefaults.standard.string(forKey: "translate.to")
    to = saved.map { Locale.Language(identifier: $0) } ?? Locale.current.language
    Task { @MainActor in
      let langs = await LanguageAvailability().supportedLanguages
      self.targets = langs.sorted { Self.name($0) < Self.name($1) }
    }
  }

  // MARK: Selection

  /// Grab the selected text: through Accessibility first, otherwise by copying with ⌘C and restoring the clipboard.
  func grabSelection(_ done: @escaping (String?) -> Void) {
    app = NSWorkspace.shared.frontmostApplication
    field = nil
    let sys = AXUIElementCreateSystemWide()
    var focused: CFTypeRef?
    if AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let f = focused {
      let el = f as! AXUIElement
      field = el
      var sel: CFTypeRef?
      if AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &sel) == .success,
         let s = sel as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        done(s); return
      }
    }
    // Browsers and Electron often don't expose the selection: copy it ourselves and restore the clipboard.
    let pb = NSPasteboard.general
    let saved = Self.snapshot(pb)
    let before = pb.changeCount
    ShelfStore.shared.ignoreClipboard(for: 1.2)
    Self.key(8, .maskCommand) // C
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
      let text = pb.changeCount != before ? pb.string(forType: .string) : nil
      Self.restore(pb, saved)
      done(text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? text : nil)
    }
  }

  // MARK: Translation

  func start(_ text: String) {
    source = text.trimmingCharacters(in: .whitespacesAndNewlines)
    result = ""
    run()
  }

  func run() {
    task?.cancel()
    let text = source
    let detected = LangDetect.detect(text, supported: targets)
    from = detected
    senses = []
    // The text is already in the target language: translate into English (or Russian, if the target is English).
    var target = to
    if let d = detected, d.languageCode == to.languageCode {
      target = Locale.Language(identifier: to.languageCode?.identifier == "en" ? "ru" : "en")
    }
    actual = target
    state = .working
    task = Task { @MainActor in
      guard let src = detected else { self.state = .failed(L("Не понял язык")); return }
      let status = await LanguageAvailability().status(from: src, to: target)
      if Task.isCancelled { return }
      switch status {
      case .installed:
        do {
          guard #available(macOS 26.0, *) else { self.state = .failed(L("Не получилось перевести")); return }
          let session = TranslationSession(installedSource: src, target: target)
          let res = try await session.translate(text)
          if Task.isCancelled { return }
          self.result = res.targetText
          self.senses = WordSenses.lookup(text, target: target, main: res.targetText)
          self.state = .done
        } catch {
          komoriLog("translate: \(error.localizedDescription)")
          self.state = .failed(L("Не получилось перевести"))
        }
      case .supported:
        self.download = nil
        self.state = .needsPack(src)
      default:
        self.state = .failed(L("Эту пару языков система не переводит"))
      }
    }
  }

  /// "Download": the system language pack download window. It can't be attached to the island's transparent panel
  /// (there was a grey square under it and the window closed empty), so we open our own regular window and the sheet lands on it.
  func requestDownload(_ close: @escaping () -> Void) {
    guard case .needsPack(let src) = state else { return }
    close()
    PackWindow.shared.show(TranslationSession.Configuration(source: src, target: to)) { [weak self] ok in
      komoriLog("translate: pack \(ok ? "downloaded" : "not downloaded")")
      if ok { self?.run() }
    }
  }

  // MARK: Actions

  func copy(_ text: String? = nil) {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text ?? result, forType: .string)
    ShelfStore.shared.ignoreClipboard(for: 1.2)
  }

  /// Put the translation in place of the selection: through Accessibility, otherwise by pasting with ⌘V and restoring the clipboard.
  func replace(after: @escaping () -> Void) {
    let text = result
    if let f = field, AXUIElementSetAttributeValue(f, kAXSelectedTextAttribute as CFString, text as CFString) == .success {
      komoriLog("translate: replaced through Accessibility")
      after(); return
    }
    app?.activate()
    let pb = NSPasteboard.general
    let saved = Self.snapshot(pb)
    pb.clearContents()
    pb.setString(text, forType: .string)
    ShelfStore.shared.ignoreClipboard(for: 1.5)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
      Self.key(9, .maskCommand) // V
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { Self.restore(pb, saved) }
      komoriLog("translate: replaced by pasting")
      after()
    }
  }

  // MARK: Helpers

  static func name(_ l: Locale.Language) -> String {
    Lang.locale.localizedString(forIdentifier: l.minimalIdentifier)?.capitalized ?? l.minimalIdentifier
  }
  static func code(_ l: Locale.Language?) -> String {
    (l?.languageCode?.identifier ?? "?").uppercased()
  }
  /// The language name in the Russian genitive case, for «Нужен языковой пакет японского».
  static func genitive(_ l: Locale.Language) -> String {
    guard Lang.ru else { return name(l) }
    let n = name(l).lowercased()
    if n.hasSuffix("ий") { return String(n.dropLast(2)) + "ого" }
    if n.hasSuffix("ый") { return String(n.dropLast(2)) + "ого" }
    return n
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

// MARK: - Translate page

struct TranslatePage: View {
  @Bindable var model: IslandModel
  var tr = Translator.shared

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Spacer()
        LangButton()
      }
      .padding(.trailing, T.pad)
      .padding(.top, 4)
      .frame(height: 32, alignment: .top)

      VStack(spacing: 8) {
        content
      }
      .padding(EdgeInsets(top: 8, leading: 12, bottom: 0, trailing: 12))
    }
    .padding(.bottom, 12)
    .frame(width: T.expandedWidth)
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.translateHeight($0) }
    .frame(maxHeight: .infinity, alignment: .top)
    .foregroundStyle(.white)
  }

  @ViewBuilder private var content: some View {
    switch tr.state {
    case .needsPack(let l):
      VStack(spacing: 6) {
        Solar("download-minimalistic-linear", size: 24).opacity(0.6)
        Text(L("Нужен языковой пакет %@", Translator.genitive(l))).font(.system(size: 13, weight: .medium))
        Text(L("скачивается один раз, дальше перевод работает офлайн")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 16)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
      TrButton(icon: "download-minimalistic-linear", title: L("Скачать"), primary: true, corner: .both) { tr.requestDownload { model.collapse() } }
    case .failed(let msg):
      Text(msg).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.55))
        .frame(maxWidth: .infinity, minHeight: 60)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
    default:
      if tr.isWord && tr.state == .done {
        VStack(alignment: .leading, spacing: 4) {
          Text(tr.source).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
          Text(tr.result).font(.system(size: 20, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
          if !tr.senses.isEmpty {
            SenseChips(senses: tr.senses) { s in tr.copy(s); model.translatedCopied() }
              .padding(.top, 6)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
      } else {
        VStack(alignment: .leading, spacing: 10) {
          Text(tr.source).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            .lineLimit(2).truncationMode(.tail)
          Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
          Group {
            if tr.state == .working {
              Text(L("Перевожу…")).foregroundStyle(.white.opacity(0.4))
            } else {
              Text(tr.result).textSelection(.enabled)
            }
          }
          .font(.system(size: 15, weight: .medium))
          .fixedSize(horizontal: false, vertical: true)
          .transition(.opacity)
        }
        .animation(T.spring(T.contentIn), value: tr.state)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
      }
      HStack(spacing: 8) {
        TrButton(icon: "copy-linear", title: L("Скопировать"), primary: true, corner: .leading) {
          tr.copy()
          model.translatedCopied()
        }
        TrButton(icon: "pen-2-linear", title: L("Заменить"), primary: false, corner: .trailing) {
          tr.replace { model.collapse() }
          model.collapse()
        }
      }
      .disabled(tr.state != .done)
      .opacity(tr.state == .done ? 1 : 0.5)
    }
  }
}

/// Button under the translation: h36, icon 16 + label 13 Semibold. Outer bottom corners 20, the rest 12.
private struct TrButton: View {
  let icon: String
  let title: String
  let primary: Bool
  let corner: CallCorner
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Solar(icon, size: 16)
        Text(title).font(.system(size: 13, weight: .semibold))
      }
      .frame(maxWidth: .infinity)
      .frame(height: 36)
      .background(callShape(corner)
        // One button, one look: Copy and Replace are identical (Alex, Dec 18).
        .fill(Color.white.opacity(hover ? 0.12 : 0.08)))
      .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.96))
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
  }
}

/// "EN → RU ⌄" in the right ear: the system menu for picking the target language.
private struct LangButton: View {
  var tr = Translator.shared
  @State private var hover = false
  var body: some View {
    Button {
      let menu = NSMenu()
      for l in tr.targets {
        let item = NSMenuItem(title: Translator.name(l), action: nil, keyEquivalent: "")
        item.state = l.languageCode == tr.to.languageCode ? .on : .off
        item.target = MenuAction.shared
        item.action = #selector(MenuAction.pick(_:))
        item.representedObject = l.minimalIdentifier
        menu.addItem(item)
      }
      // A regular pop-up menu, not a context menu: AppKit added "iPhone" and "Take Photo" to the context menu (Alex, Dec 18).
      if let e = NSApp.currentEvent, let v = e.window?.contentView {
        menu.popUp(positioning: nil, at: v.convert(e.locationInWindow, from: nil), in: v)
      }
    } label: {
      HStack(spacing: 4) {
        Text("\(Translator.code(tr.from)) → \(Translator.code(tr.actual ?? tr.to))").font(.system(size: 12, weight: .semibold))
        Solar("alt-arrow-down-linear", size: 14)
      }
      .foregroundStyle(.white.opacity(hover ? 0.8 : 0.55))
      .padding(.horizontal, 8)
      .frame(height: 24)
      .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(hover ? 0.07 : 0)))
      .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.92))
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
  }
}

private final class MenuAction: NSObject {
  static let shared = MenuAction()
  @objc func pick(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    Translator.shared.to = Locale.Language(identifier: id)
  }
}


/// A regular window for the system language pack download: .translationTask shows a sheet on it.
final class PackWindow: NSObject, NSWindowDelegate {
  static let shared = PackWindow()
  private var window: NSWindow?
  private var done: ((Bool) -> Void)?

  func show(_ config: TranslationSession.Configuration, done: @escaping (Bool) -> Void) {
    self.done = done
    window?.close()
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 180), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    w.title = L("Языковой пакет")
    w.isReleasedWhenClosed = false
    w.delegate = self
    w.contentView = NSHostingView(rootView: PackView(config: config) { [weak self] ok in self?.finish(ok) })
    w.center()
    window = w
    NSApp.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
  }

  private func finish(_ ok: Bool) {
    let d = done
    done = nil
    window?.close()
    window = nil
    d?(ok)
  }

  func windowWillClose(_ notification: Notification) {
    if let d = done { done = nil; window = nil; d(false) }
  }
}

private struct PackView: View {
  let config: TranslationSession.Configuration
  let done: (Bool) -> Void
  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: "arrow.down.circle").font(.system(size: 28)).foregroundStyle(.secondary)
      Text(L("Скачиваем языковой пакет")).font(.headline)
      Text(L("скачивается один раз, дальше перевод работает офлайн")).font(.caption).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .translationTask(config) { session in
      do { try await session.prepareTranslation(); await MainActor.run { done(true) } }
      catch { komoriLog("translate: download \(error.localizedDescription)"); await MainActor.run { done(false) } }
    }
  }
}
