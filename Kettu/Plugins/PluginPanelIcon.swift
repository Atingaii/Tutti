import KettuKit
import SwiftUI

// Plugin panel icon rendering, format-1 icon name mapping, and opened-panel persistence.

/// Renders a plugin's own mark/logo at `size` (data URL, remote URL, known brand mark, or monogram
/// tile) — matching the desktop rule to draw the plugin's own tile instead of a generic puzzle icon.
struct PluginPanelMark: View {
  let plugin: InstalledKettuPlugin
  var size: CGFloat = 30
  var cornerRadius: CGFloat?
  @State private var remoteImage: UIImage?

  private var title: String { plugin.contents.shownTitle(locale: WorkflowLocale.code) }
  private var radius: CGFloat { cornerRadius ?? (size * 0.27) }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    Group {
      if let image = PluginIcon.image(from: plugin.contents.icon) ?? remoteImage {
        Image(uiImage: image)
          .resizable()
          .scaledToFill()
          .frame(width: size, height: size)
          .clipShape(shape)
      } else if let brand = BrandMark.named(plugin.contents.name.lowercased()) ?? BrandMark.named(title.lowercased()) {
        ZStack {
          shape.fill(brand.tile ?? Palette.card)
          ZStack {
            ForEach(Array(brand.parts.enumerated()), id: \.offset) { _, part in
              VectorShape(path: part.path, viewBox: brand.viewBox).fill(part.fill ?? brand.ink ?? Palette.ink)
            }
          }
          .frame(width: size * 0.58 * brand.scale, height: size * 0.58 * brand.scale)
        }
        .frame(width: size, height: size)
      } else {
        let hue = MarketHue.of(plugin.contents.name)
        let letter = MarketTileArt.monogram(from: title) ?? String(title.prefix(1)).uppercased()
        ZStack {
          shape.fill(hue.ground)
          Text(verbatim: letter)
            .font(.system(size: size * 0.48, weight: .semibold, design: .rounded))
            .foregroundStyle(hue.ink)
        }
        .frame(width: size, height: size)
        .overlay(shape.strokeBorder(hue.ring, lineWidth: 0.5))
      }
    }
    .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
    .task(id: plugin.contents.icon) {
      guard let icon = plugin.contents.icon, MarketRemoteIconStore.isRemoteURL(icon) else { return }
      if let cached = MarketRemoteIconStore.shared.cached(for: icon) {
        remoteImage = cached
      } else {
        remoteImage = await MarketRemoteIconStore.shared.load(icon)
      }
    }
    .accessibilityHidden(true)
  }
}

/// Maps format-1 `PLUGIN_VIEW_ICONS` string names from `src/shared/plugin-views.ts` to Kettu's icons.
enum PluginViewIconMapper {
  static func icon(for name: String?) -> ImageResource? {
    guard let name else { return nil }
    switch name {
    case "alert": return .alert
    case "bell": return .bell
    case "branch": return .branch
    case "bug": return .bug
    case "calendar": return .calendar
    case "chart": return .chart
    case "check": return .check
    case "clock": return .clock
    case "code": return .code
    case "comment": return .comment
    case "database": return .database
    case "file": return .file
    case "flag": return .flag
    case "folder": return .folder
    case "globe": return .globe
    case "info": return .info
    case "link": return .link
    case "list": return .list
    case "lock": return .lock
    case "mail": return .mail
    case "play": return .play
    case "plus": return .plus
    case "pull-request": return .pr
    case "reload": return .refresh
    case "rocket": return .rocket
    case "search": return .search
    case "settings": return .settings
    case "sparkles": return .sparkles
    case "star": return .star
    case "tag": return .tag
    case "tool": return .wrench
    case "trash": return .trash
    case "user": return .user
    default: return nil
    }
  }

  static func tone(for tone: PluginViewTone) -> Tone {
    switch tone {
    case .neutral: .neutral
    case .info: .blue
    case .success: .ok
    case .warning: .warn
    case .danger: .bad
    }
  }
}

/// One installed plugin view that declares `pane: true` and can appear in the Workbench.
struct PluginPanelEntry: Identifiable, Hashable {
  let plugin: InstalledKettuPlugin
  let view: PluginViewDecl

  var panelId: PluginPanelID { PluginPanelID(pluginId: plugin.id, viewId: view.id) }
  var id: String { panelId.rawValue }

  var viewTitle: String { view.shownTitle(locale: WorkflowLocale.code) }
  var viewDescription: String? { view.shownDescription(locale: WorkflowLocale.code) }
  var pluginTitle: String { plugin.contents.shownTitle(locale: WorkflowLocale.code) }
  var needsSetup: Bool { plugin.state == .needsSetup }
}

/// Persists which plugin panel views are pinned/opened in the session Workbench per host.
@MainActor
enum OpenedPluginPanels {
  private static func key(for hostId: String) -> String { "workbench.pluginPanels.\(hostId)" }

  /// All plugin views marked as panels (`pane == true`) across enabled installed plugins on `host`.
  static func available(on host: HostModel) -> [PluginPanelEntry] {
    let plugins = HostPlugins.of(host).installed.filter(\.enabled)
    return plugins.flatMap { plugin in
      plugin.contents.views
        .filter { $0.pane == true }
        .map { PluginPanelEntry(plugin: plugin, view: $0) }
    }
  }

  /// Panel IDs explicitly opened by the user on `hostId`; defaults to all ready panels when never customized.
  static func openedIDs(on host: HostModel) -> Set<String> {
    if let stored = UserDefaults.standard.stringArray(forKey: key(for: host.id)) {
      return Set(stored)
    }
    return Set(available(on: host).filter { !$0.needsSetup }.map(\.id))
  }

  static func openedEntries(on host: HostModel) -> [PluginPanelEntry] {
    let all = available(on: host)
    guard !all.isEmpty else { return [] }
    if let stored = UserDefaults.standard.stringArray(forKey: key(for: host.id)) {
      let ids = Set(stored)
      return all.filter { ids.contains($0.id) }
    }
    return all.filter { !$0.needsSetup }
  }

  static func markOpened(_ panelId: String, on host: HostModel) {
    var ids = openedIDs(on: host)
    ids.insert(panelId)
    UserDefaults.standard.set(Array(ids).sorted(), forKey: key(for: host.id))
  }

  static func remove(_ panelId: String, on host: HostModel) {
    var ids = openedIDs(on: host)
    ids.remove(panelId)
    UserDefaults.standard.set(Array(ids).sorted(), forKey: key(for: host.id))
  }
}
