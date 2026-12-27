import AppKit
import SwiftUI
import KomoriCore

struct PlayerSwitcher: View {
  let model: IslandModel
  private var np: NowPlaying { model.np }

  private func name(_ id: String) -> String {
    if let name = BrowserPlayer.label(id) { return name }
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
      return url.deletingPathExtension().lastPathComponent
    }
    return id
  }

  var body: some View {
    let width = max(0, (T.expandedWidth - model.notch.width) / 2 - T.pad)
    let slots = PlayerSources.slots(width: width)
    let ids = np.sources.ids
    let overflow = ids.count > slots || ids.count >= 3
    let visible = Array(ids.prefix(overflow ? max(0, slots - 1) : slots))
    HStack(spacing: 2) {
      ForEach(visible, id: \.self) { id in
        let title = np.sourceFrame(id)?["title"] as? String ?? ""
        PlayerSourceButton(id: id, selected: np.sources.selected == id, title: title, thumbnail: np.thumbnail(for: id)) {
          np.selectSource(id)
        }
      }
      if overflow && slots > 0 {
        Menu {
          ForEach(ids, id: \.self) { id in
            Button {
              np.selectSource(id)
            } label: {
              let title = np.sourceFrame(id)?["title"] as? String ?? ""
              Text((np.sources.selected == id ? "✓ " : "") + name(id) + " · " + title)
            }
          }
        } label: {
          Text("+\(ids.count - visible.count)").font(DS.Typo.labelStrong)
            .frame(width: 24, height: 24)
            .background(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
              .fill(visible.contains(np.sources.selected ?? "") ? DS.Fill.card : DS.Fill.tonal))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .frame(width: 24, height: 24)
        .accessibilityLabel(L("Источники звука"))
      }
    }
    .foregroundStyle(.white)
    .frame(width: width, height: 32, alignment: .leading).clipped()
  }
}

/// Keep the workspace image stable for the lifetime of this source. Hover only
/// changes the plate, so SwiftUI never interpolates between icon representations.
private struct PlayerSourceButton: View {
  let id: String
  let selected: Bool
  let title: String
  let thumbnail: NSImage?
  let select: () -> Void
  @State private var hovering = false
  @State private var icon: NSImage?
  @State private var appName = ""

  private var description: String {
    [appName, title].filter { !$0.isEmpty }.joined(separator: " · ")
  }

  var body: some View {
    Button(action: select) {
      Group {
        if let thumbnail {
          Image(nsImage: thumbnail).resizable().scaledToFill().frame(width: 18, height: 18)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else if let icon {
          Image(nsImage: icon).resizable().interpolation(.high)
        } else {
          Solar("music-note-bold", size: 15)
        }
      }
      .frame(width: 18, height: 18)
      .transaction { $0.animation = nil }
      .frame(width: 24, height: 24)
      .background {
        RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
          .fill(selected ? DS.Fill.tonal : DS.Fill.plateHover)
          .opacity(selected || hovering ? 1 : 0)
          .animation(DS.Motion.hover(entering: hovering), value: hovering)
      }
      .overlay {
        if selected {
          RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
            .strokeBorder(.white.opacity(0.6), lineWidth: 1)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle())
    .onHover { hovering = $0 }
    .islandTip(description)
    .accessibilityLabel(description)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .onAppear {
      if let name = BrowserPlayer.label(id) { appName = name; icon = BrowserPlayer.icon(id); return }
      guard icon == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
      appName = url.deletingPathExtension().lastPathComponent
      icon = NSWorkspace.shared.icon(forFile: url.path)
    }
  }
}
