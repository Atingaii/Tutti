import KettuKit
import SwiftUI

/// The panels the installed plugins bring, each one tap from the session, and the way to more in
/// the Marketplace.
struct AddPanelSheet: View {
  let host: HostModel
  let onSelectPanel: (PluginPanelEntry) -> Void
  let onOpenMarketplace: () -> Void

  @State private var plugins: HostPlugins
  @State private var openedIDs: Set<String>
  @Environment(\.putAway) private var putAway

  init(
    host: HostModel, onSelectPanel: @escaping (PluginPanelEntry) -> Void, onOpenMarketplace: @escaping () -> Void
  ) {
    self.host = host
    self.onSelectPanel = onSelectPanel
    self.onOpenMarketplace = onOpenMarketplace
    _plugins = State(initialValue: HostPlugins.of(host))
    _openedIDs = State(initialValue: OpenedPluginPanels.openedIDs(on: host))
  }

  private var entries: [PluginPanelEntry] { OpenedPluginPanels.available(on: host) }

  var body: some View {
    VStack(spacing: 0) {
      DrawerHead(title: Text("Add a panel"), note: Text("From your plugins on \(host.displayName)"))
      if !plugins.loaded {
        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 36)
      } else if entries.isEmpty {
        Text("No installed plugin has a panel.")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 28)
      } else {
        DrawerCard {
          ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            if index > 0 { DrawerLine(inset: 58) }
            panelRow(entry)
          }
        }
        .padding(.bottom, 16)
      }
      DrawerCard {
        DrawerRow(icon: .marketplace, title: Text("Find plugins in Marketplace")) {
          putAway()
          onOpenMarketplace()
        } trail: {
          EmptyView()
        }
      }
      .padding(.bottom, 16)
    }
    .drawerHeight(.fit)
    .task { await plugins.follow() }
  }

  private func panelRow(_ entry: PluginPanelEntry) -> some View {
    let isOpened = openedIDs.contains(entry.id)
    return Button {
      if !entry.needsSetup {
        OpenedPluginPanels.markOpened(entry.id, on: host)
        openedIDs.insert(entry.id)
      }
      putAway()
      onSelectPanel(entry)
    } label: {
      HStack(spacing: 12) {
        PluginPanelMark(plugin: entry.plugin, size: 32)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: entry.viewTitle)
            .font(Typography.body.weight(.medium))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          let subtitle =
            if let desc = entry.viewDescription, !desc.isEmpty {
              "\(entry.pluginTitle) \u{00B7} \(desc)"
            } else {
              entry.pluginTitle
            }
          Text(verbatim: subtitle)
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        if entry.needsSetup {
          Pill("Needs setup", tone: .warn)
        } else if isOpened {
          Text("Opened")
            .font(Typography.scaled(13.5, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
        } else {
          Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.faint)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 58)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
  }
}
