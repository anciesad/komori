import AppKit
import AVFoundation
import KomoriCore
import NaturalLanguage
import SwiftUI
import Translation

/// Translate tab in the right satellite (Figma, Flow 14, option A, Dec 18): two cards, From and To,
/// with a round swap button between them. Translates as you type (300 ms pause), offline through the system Translation framework.
/// The text lives as long as Komori is running.
@Observable
final class TabTranslator {
  static let shared = TabTranslator()

  enum State: Equatable { case idle, working, done, needsPack(Locale.Language), failed(String) }

  var input = "" { didSet { if input != oldValue { schedule() } } }
  var output = ""
  /// More meanings of a single word from macOS dictionaries: chips under the translation.
  var senses: [String] = []
  /// There's a dictionary for the pair but it's off or not first: a hint instead of chips.
  var dictHint: DictSetup.Hint?
  var state: State = .idle
  /// The selected source language; nil = Auto.
  var fromChoice: Locale.Language? { didSet { remember(fromChoice); if !swapping { run() } } }
  @ObservationIgnored private var swapping = false
  var detected: Locale.Language?
  var to: Locale.Language { didSet { if settling { return }; UserDefaults.standard.set(to.minimalIdentifier, forKey: "translator.to"); remember(to); run() } }
  /// Replacing a target the system doesn't have: not the user's choice, so it isn't saved.
  @ObservationIgnored private var settling = false
  /// Derive the visible target from the current pair, even with an empty input field.
  var actualTo: Locale.Language { source.map { target(for: $0) } ?? to }
  var all: [Locale.Language] = []
  /// Languages with an installed pack (for the download icon in the menu).
  var installed: Set<String> = []
  private(set) var recent: [String] = UserDefaults.standard.stringArray(forKey: "translator.recent") ?? []
  /// Swap button rotation: +180° on every click.
  var swapTurns = 0

  @ObservationIgnored private var debounce: Task<Void, Never>?
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private let speech = AVSpeechSynthesizer()

  var source: Locale.Language? { fromChoice ?? (isEmpty ? nil : detected) }
  var isEmpty: Bool { input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  private init() {
    let d = UserDefaults.standard
    // Up to 0.1.2 the hotkey kept a target of its own ("translate.to"); the tab's one wins.
    if d.string(forKey: "translator.to") == nil, let old = d.string(forKey: "translate.to") { d.set(old, forKey: "translator.to") }
    d.removeObject(forKey: "translate.to")
    to = d.string(forKey: "translator.to").map { Locale.Language(identifier: $0) } ?? Locale.Language(identifier: Lang.mac.first ?? "en")
    Task { @MainActor in
      let langs = await LanguageAvailability().supportedLanguages
      self.all = langs.sorted { Translator.name($0) < Translator.name($1) }
      let known = TranslationPair.listed(self.to.minimalIdentifier, mac: Lang.mac, supported: langs.map(\.minimalIdentifier))
      if known != self.to.minimalIdentifier {
        self.settling = true
        self.to = Locale.Language(identifier: known)
        self.settling = false
      }
      await self.refreshInstalled()
    }
  }

  /// A pack counts as downloaded if there's an installed pair with English (or with the first of the Mac's other languages for English itself).
  func refreshInstalled() async {
    let av = LanguageAvailability()
    var set = Set<String>()
    for l in all {
      let other = Locale.Language(identifier: TranslationPair.target(
        source: Self.code(l), to: "en", from: nil, recent: [], mac: Lang.mac, supported: all.map(\.minimalIdentifier)))
      if await av.status(from: l, to: other) == .installed { set.insert(Self.code(l)) }
    }
    installed = set
  }

  /// Name without the region: "Russian", not "Russian (Armenia)".
  static func name(_ l: Locale.Language) -> String {
    guard let c = l.languageCode?.identifier, l.script == nil || c != "zh" else { return Translator.name(l) }
    return Lang.locale.localizedString(forLanguageCode: c)?.capitalized ?? Translator.name(l)
  }

  static func code(_ l: Locale.Language) -> String { l.languageCode?.identifier ?? l.minimalIdentifier }

  private func remember(_ l: Locale.Language?) {
    guard let l else { return }
    let id = l.minimalIdentifier
    recent.removeAll { $0 == id }
    recent.insert(id, at: 0)
    recent = Array(recent.prefix(5))
    UserDefaults.standard.set(recent, forKey: "translator.recent")
  }

  /// Where a text in this language goes: the target, or the other side of the pair if it's already in the target.
  func target(for src: Locale.Language) -> Locale.Language {
    Locale.Language(identifier: TranslationPair.target(
      source: src.minimalIdentifier, to: to.minimalIdentifier, from: fromChoice?.minimalIdentifier,
      recent: recent, mac: Lang.mac, supported: all.map(\.minimalIdentifier)))
  }

  /// Which of the two languages has no pack yet.
  func missingPack(_ src: Locale.Language, _ target: Locale.Language) -> Locale.Language {
    installed.contains(Self.code(src)) ? target : src
  }

  // MARK: Translation

  private func schedule() {
    task?.cancel()
    timeout?.cancel()
    debounce?.cancel()
    debounce = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(300))
      if !Task.isCancelled { self.run() }
    }
  }

  /// Runs `f` once the translation belongs to the text in the field. Return pressed right after typing used to copy the previous one.
  func whenCurrent(_ f: @escaping () -> Void) {
    if state == .done && translated == input { f(); return }
    debounce?.cancel()
    run()
    let t = task, asked = input
    Task { @MainActor in
      await t?.value
      if self.state == .done && self.input == asked { f() }
    }
  }
  /// The text the shown translation was made from.
  @ObservationIgnored private var translated: String?

  @ObservationIgnored private var timeout: Task<Void, Never>?

  func run() {
    timeout?.cancel()
    task?.cancel()
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { output = ""; senses = []; dictHint = nil; state = .idle; detected = nil; return }
    if fromChoice == nil { detected = LangDetect.detect(text, supported: all) }
    guard let src = source else { state = .failed(L("Не понял язык")); return }
    let target = actualTo
    state = .working
    timeout = Task { @MainActor [weak self] in
      do { try await Task.sleep(for: .seconds(20)) } catch { return }
      guard let self, self.state == .working else { return }
      self.task?.cancel()
      self.state = .failed(L("Перевод занял слишком много времени"))
    }
    task = Task { @MainActor [timeout] in
      defer { timeout?.cancel() }
      guard !Task.isCancelled else { return }
      let status = await LanguageAvailability().status(from: src, to: target)
      if Task.isCancelled { return }
      switch status {
      case .installed:
        guard #available(macOS 26.0, *) else { self.state = .failed(L("Не получилось перевести")); return }
        do {
          let res = try await TranslationSession(installedSource: src, target: target).translate(text)
          if Task.isCancelled { return }
          self.output = res.targetText
          self.senses = WordSenses.lookup(text, target: target, main: res.targetText)
          self.updateHint(src: src, target: target)
          self.translated = self.input.trimmingCharacters(in: .whitespacesAndNewlines) == text ? self.input : nil
          self.state = .done
        } catch {
          if Task.isCancelled { return }
          komoriLog("translate tab: \(error.localizedDescription)")
          self.state = .failed(L("Не получилось перевести"))
        }
      case .supported:
        self.state = .needsPack(self.missingPack(src, target))
      default:
        self.state = .failed(L("Эту пару языков система не переводит"))
      }
    }
  }

  // MARK: Actions

  /// Swap languages: the translation moves into the input field and gets translated back.
  func swap() {
    guard let src = source else { return }
    let newFrom = actualTo
    let text = state == .done && translated == input ? output : ""
    swapTurns += 1
    if !text.isEmpty { input = text }
    debounce?.cancel()
    output = ""
    swapping = true
    fromChoice = newFrom
    swapping = false
    // The target observer saves the selection and starts the only translation.
    to = src
  }

  private var isWord: Bool {
    let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
    return !t.isEmpty && !t.contains(where: \.isWhitespace) && t.count <= 32
  }

  func updateHint(src: Locale.Language, target: Locale.Language) {
    dictHint = isWord && senses.isEmpty && !DictSetup.hidden ? DictSetup.hint(src: src, dst: target) : nil
  }

  /// Back on the tab (dictionaries may have been reordered): check the chips again.
  func recheckSenses() {
    guard state == .done, isWord, let src = source else { return }
    let t = actualTo
    let s = WordSenses.lookup(input.trimmingCharacters(in: .whitespacesAndNewlines), target: t, main: output)
    withAnimation(T.spring(T.contentIn)) {
      senses = s
      updateHint(src: src, target: t)
    }
  }

  func hideHint() {
    DictSetup.hidden = true
    withAnimation(T.spring(T.contentIn)) { dictHint = nil }
  }

  func paste() {
    if let s = NSPasteboard.general.string(forType: .string) { input = s }
  }

  func clear() {
    input = ""
    output = ""
    senses = []
    dictHint = nil
    state = .idle
    detected = nil
    speech.stopSpeaking(at: .immediate)
  }

  func copy(_ text: String? = nil) {
    let t = text ?? output
    guard !t.isEmpty else { return }
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(t, forType: .string)
    ShelfStore.shared.ignoreClipboard(for: 1.2)
  }

  func speak() {
    guard !output.isEmpty else { return }
    if speech.isSpeaking { speech.stopSpeaking(at: .immediate); return }
    let u = AVSpeechUtterance(string: output)
    u.voice = AVSpeechSynthesisVoice(language: actualTo.minimalIdentifier)
    speech.speak(u)
  }

  func download(close: @escaping () -> Void) {
    guard case .needsPack = state, let src = source else { return }
    close()
    PackWindow.shared.show(TranslationSession.Configuration(source: src, target: actualTo)) { [weak self] ok in
      komoriLog("translate tab: pack \(ok ? "downloaded" : "not downloaded")")
      guard ok, let self else { return }
      Task { @MainActor in await self.refreshInstalled(); self.run() }
    }
  }

  // MARK: Language menu (system NSMenu)

  func menu(forSource: Bool) -> NSMenu {
    let menu = NSMenu()
    let current = forSource ? fromChoice : actualTo
    if forSource {
      let auto = item(L("Авто"), id: "auto", on: fromChoice == nil, forSource: true)
      menu.addItem(auto)
      menu.addItem(.separator())
    }
    let rec = recent.map { Locale.Language(identifier: $0) }.filter { l in all.contains { Self.code($0) == Self.code(l) } }
    if !rec.isEmpty {
      menu.addItem(.sectionHeader(title: L("Недавние")))
      for l in rec { menu.addItem(item(Translator.name(l), lang: l, on: current.map(Self.code) == Self.code(l), forSource: forSource)) }
      menu.addItem(.separator())
    }
    let allItem = NSMenuItem(title: L("Все языки"), action: nil, keyEquivalent: "")
    let sub = NSMenu()
    for l in all { sub.addItem(item(Translator.name(l), lang: l, on: current.map(Self.code) == Self.code(l), forSource: forSource)) }
    allItem.submenu = sub
    menu.addItem(allItem)
    menu.addItem(.separator())
    let manage = NSMenuItem(title: L("Управлять языками…"), action: #selector(LangMenuAction.manage), keyEquivalent: "")
    manage.target = LangMenuAction.shared
    menu.addItem(manage)
    return menu
  }

  private func item(_ title: String, lang: Locale.Language? = nil, id: String? = nil, on: Bool, forSource: Bool) -> NSMenuItem {
    let it = NSMenuItem(title: title, action: #selector(LangMenuAction.pick(_:)), keyEquivalent: "")
    it.target = LangMenuAction.shared
    it.state = on ? .on : .off
    it.representedObject = [forSource ? "from" : "to", id ?? lang?.minimalIdentifier ?? ""]
    if let lang, !installed.contains(Self.code(lang)) {
      // Pack not downloaded: a download icon on the right.
      it.badge = NSMenuItemBadge(string: "⤓")
    }
    return it
  }
}

private final class LangMenuAction: NSObject {
  static let shared = LangMenuAction()
  @objc func pick(_ sender: NSMenuItem) {
    guard let v = sender.representedObject as? [String], v.count == 2 else { return }
    let t = TabTranslator.shared
    if v[0] == "from" {
      t.fromChoice = v[1] == "auto" ? nil : Locale.Language(identifier: v[1])
    } else {
      t.to = Locale.Language(identifier: v[1])
    }
  }
  @objc func manage() {
    if let u = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") { NSWorkspace.shared.open(u) }
  }
}

// MARK: - Tab

struct TranslatorTab: View {
  @Bindable var model: IslandModel
  @Bindable var tr = TabTranslator.shared
  @FocusState private var focused: Bool
  @State private var swapHover = false
  @State private var fromH: CGFloat = 100
  @State private var everTranslated = false

  /// 6 lines of 17 Medium (~22 pt), then scrolling inside the card.
  static let maxText: CGFloat = 132

  var body: some View {
    VStack(spacing: 0) {
      Color.clear.frame(height: 32)
      VStack(spacing: 8) {
        fromCard
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fromH = $0 }
        toCard
      }
      .overlay(alignment: .top) { swapButton.offset(y: fromH + 4 - 16) }
      .padding(EdgeInsets(top: 8, leading: 12, bottom: 0, trailing: 12))
    }
    .padding(.bottom, 12)
    .frame(width: T.expandedWidth)
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.translatorHeight($0) }
    .frame(maxHeight: .infinity, alignment: .top)
    .foregroundStyle(.white)
    .onAppear {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { focused = true }
      tr.recheckSenses()
    }
    .onChange(of: tr.state) { _, s in if s == .done { everTranslated = true } }
  }

  // MARK: From

  private var fromCard: some View {
    TrCard(fill: 0.06, bottom: 12) {
      HStack {
        Text(L("Язык оригинала")).font(DS.Typo.label).foregroundStyle(DS.Ink.tertiary)
        Spacer()
        LangChip(lang: tr.fromChoice, auto: tr.fromChoice == nil) { tr.menu(forSource: true) }
      }
      TextField("", text: $tr.input, prompt: Text(L("Введите или вставьте текст")).foregroundStyle(.white.opacity(0.3)), axis: .vertical)
        .textFieldStyle(.plain)
        .font(DS.Typo.large)
        .foregroundStyle(.white.opacity(0.9))
        .tint(.white)
        .lineLimit(1...6)
        .focused($focused)
        .onKeyPress(.return, phases: .down) { press in
          if press.modifiers.contains(.shift) { tr.input += "\n"; return .handled }
          copyAndClose()
          return .handled
        }
      HStack(spacing: 2) {
        // No need for an auto-detect label: "Auto" on the right already says it (Alex, Dec 18).
        Spacer()
        TrIcon(icon: "clipboard-linear", tip: L("Вставить")) { tr.paste(); focused = true }
        if !tr.isEmpty {
          TrIcon(icon: "close-circle-linear", tip: L("Очистить")) { tr.clear(); everTranslated = false; focused = true }
            .transition(.opacity.combined(with: .scale(scale: 0.7)))
        }
      }
      .frame(height: 24)
      .animation(T.spring(T.press), value: tr.isEmpty)
    }
  }

  // MARK: To

  private var toCard: some View {
    TrCard(fill: 0.09, bottom: T.rInner) {
      HStack {
        Text(L("Язык перевода")).font(DS.Typo.label).foregroundStyle(DS.Ink.tertiary)
        Spacer()
        LangChip(lang: tr.actualTo, auto: false) { tr.menu(forSource: false) }
      }
      switch tr.state {
      case .needsPack(let l):
        VStack(alignment: .leading, spacing: 10) {
          Text(L("Для %@ нужен языковой пакет. Скачивается один раз, дальше перевод работает без интернета.", Translator.genitive(l)))
            .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
          Button { tr.download { model.collapse() } } label: {
            HStack(spacing: 6) {
              Solar("download-minimalistic-linear", size: 14)
              Text(L("Скачать")).font(DS.Typo.labelStrong)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
              .fill(Color.white.opacity(0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1))))
            .contentShape(Rectangle())
          }
          .buttonStyle(PressStyle(scale: 0.95))
        }
        .padding(.bottom, 2)
      case .failed(let msg) where !tr.isEmpty:
        HStack {
          Text(msg).font(DS.Typo.body).foregroundStyle(DS.Ink.secondary)
          Button(L("Повторить попытку")) { tr.run() }.buttonStyle(.plain)
        }
      default:
        if tr.isEmpty {
          Text(L("Перевод появится здесь")).font(DS.Typo.large).foregroundStyle(.white.opacity(0.25))
        } else {
          output
          if !tr.senses.isEmpty && tr.state == .done {
            SenseChips(senses: tr.senses) { s in tr.copy(s); model.translatedCopied() }
              .transition(.opacity)
          } else if let h = tr.dictHint, tr.state == .done {
            DictHintView(hint: h) { tr.hideHint() }
              .transition(.opacity)
          }
          HStack(spacing: 2) {
            Spacer()
            TrIcon(icon: "volume-loud-linear", tip: L("Озвучить")) { tr.speak() }
            TrIcon(icon: "copy-linear", tip: L("Скопировать")) { copyAndClose() }
          }
          .frame(height: 24)
          .disabled(tr.output.isEmpty)
        }
      }
    }
  }

  @ViewBuilder private var output: some View {
    // A single word (Figma 188:18323): the main translation is bigger, 20 Semibold.
    let word = !tr.output.isEmpty && !tr.input.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isWhitespace)
    let text = Text(tr.output.isEmpty ? L("Перевожу…") : tr.output)
      .font(.system(size: word ? 20 : 17, weight: word ? .semibold : .medium))
      .foregroundStyle(.white.opacity(tr.output.isEmpty ? 0.3 : 1))
      .frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
      .textSelection(.enabled)
    ViewThatFits(in: .vertical) {
      text
      ScrollView { text }.scrollIndicators(.automatic)
    }
    .frame(maxHeight: Self.maxText)
    // Translating: the old text fades to 40% until the new one arrives. No spinners.
    .opacity(tr.state == .working && !tr.output.isEmpty ? 0.4 : 1)
    .animation(DS.Motion.state, value: tr.state)
    .contentTransition(.opacity)
  }

  private var swapButton: some View {
    Button {
      tr.swap()
      focused = true
    } label: {
      Solar("transfer-vertical-linear", size: 16).opacity(swapHover ? 1 : 0.9)
        .rotationEffect(.degrees(Double(tr.swapTurns) * 180))
        .animation(T.spring(T.page), value: tr.swapTurns)
        .frame(width: 32, height: 32)
        // Hover like the other buttons: background lighter by white 8%.
        .background(Circle().fill((swapHover ? DS.Solid.high : DS.Solid.mid).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1))))
        // A 4 pt stroke in the island colour "cuts" a slit between the cards.
        .background(Circle().fill(Color.black).frame(width: 40, height: 40))
        .contentShape(Circle())
    }
    .buttonStyle(PressStyle(scale: 0.9))
    .onHover { h in withAnimation(DS.Motion.hover) { swapHover = h } }
    .islandTip(L("Поменять языки"))
    .disabled(tr.source == nil)
  }

  private func copyAndClose() {
    tr.whenCurrent {
      guard !tr.output.isEmpty else { return }
      tr.copy()
      model.translatedCopied()
    }
  }
}

/// Tab card: VERTICAL, gap 8, pad 10/12/10/12, r12; the bottom one has 20 bottom corners.
private struct TrCard<Content: View>: View {
  let fill: Double
  let bottom: CGFloat
  @ViewBuilder let content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 8) { content }
      .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: 12),
                                         style: .continuous).fill(Color.white.opacity(fill)))
  }
}

/// Language chip h28 r8 white 8%: a 20 circle with the code (8 Bold), name 12 Semibold, chevron 10. "Auto" has no circle.
private struct LangChip: View {
  let lang: Locale.Language?
  let auto: Bool
  let menu: () -> NSMenu
  @State private var hover = false
  var body: some View {
    Button {
      if let e = NSApp.currentEvent, let v = e.window?.contentView {
        menu().popUp(positioning: nil, at: v.convert(e.locationInWindow, from: nil), in: v)
      }
    } label: {
      HStack(spacing: 6) {
        if !auto, let lang {
          Text(Translator.code(lang)).font(DS.Typo.micro).foregroundStyle(.white.opacity(0.9))
            .frame(width: 20, height: 20)
            .background(Circle().fill(DS.Fill.tonal))
        }
        Text(auto ? L("Авто") : lang.map(TabTranslator.name) ?? "").font(DS.Typo.labelStrong).foregroundStyle(.white.opacity(0.9))
          .lineLimit(1)
          .contentTransition(.identity)
          .clipped()
        Solar("alt-arrow-down-linear", size: 14).opacity(0.55).fixedSize()
      }
      .padding(.leading, auto ? 10 : 4)
      .padding(.trailing, 8)
      .frame(height: 28)
      .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hover ? 0.12 : 0.08)))
      .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.95))
    // Change the label and its width together, even when the parent card animates.
    .animation(nil, value: lang)
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
  }
}

/// Button 26×24 r7, icon 14 @70%, hover background white 8%. The label is only a tooltip.
private struct TrIcon: View {
  let icon: String
  let tip: String
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Solar(icon, size: 14).opacity(hover ? 1 : 0.7)
        .frame(width: 26, height: 24)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(hover ? 0.08 : 0)))
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.88))
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    .islandTip(tip)
  }
}
