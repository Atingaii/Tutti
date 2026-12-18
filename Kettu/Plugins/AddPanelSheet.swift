import KettuKit
import SwiftUI

/// `Add a panel` sheet listing installed plugins declaring session panel views (`pane: true`),
/// showing `Opened`, amber `Needs setup`, and a footer link to Marketplace (`g6-live/plugin-add.html`).
struct AddPanelSheet: View {
  let host: HostModel
  var showBack = false
  var onBack: (() -> Void)?
  let onSelectPanel: (PluginPanelEntry) -> Void
  var onOpenMarketplace: (() -> Void)?

  @State private var plugins: HostPlugins
  @State private var openedIDs: Set<String>
  @State private var showingMarketplace = false
  @Environment(\.dismiss) private var dismiss

  init(
    host: HostModel,
    showBack: Bool = false,
    onBack: (() -> Void)? = nil,
    onSelectPanel: @escaping (PluginPanelEntry) -> Void,
    onOpenMarketplace: (() -> Void)? = nil
  ) {
    self.host = host
    self.showBack = showBack
    self.onBack = onBack
    self.onSelectPanel = onSelectPanel
    self.onOpenMarketplace = onOpenMarketplace
    _plugins = State(initialValue: HostPlugins.of(host))
    _openedIDs = State(initialValue: OpenedPluginPanels.openedIDs(on: host))
  }

  private var entries: [PluginPanelEntry] { OpenedPluginPanels.available(on: host) }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          header
          if !plugins.loaded {
            ProgressView()
              .frame(maxWidth: .infinity)
              .padding(.vertical, 36)
          } else if entries.isEmpty {
            VStack(spacing: 8) {
              Tile(icon: .puzzle, size: .large, white: true)
              Text("No plugin panels installed")
                .font(Typography.scaled(16, .semibold, relativeTo: .headline))
                .foregroundStyle(Palette.ink)
                .padding(.top, 4)
              Text("Install a plugin with a session panel from Marketplace to add it to your Workbench.")
                .font(Typography.scaled(13.5, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink3)
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
          } else {
            VStack(spacing: 0) {
              ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                  Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 58)
                }
                panelRow(entry)
              }
            }
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
            .padding(.horizontal, 16)
          }

          Text(
            "Only the views a plugin marks as panels are listed. A plugin’s own status and tests stay on its page in Marketplace."
          )
          .font(Typography.scaled(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 22)
          .padding(.top, 10)

          // Find plugins in Marketplace
          Button {
            if let onOpenMarketplace {
              onOpenMarketplace()
            } else {
              showingMarketplace = true
            }
          } label: {
            HStack(spacing: 12) {
              Image(icon: .marketplace).font(Typography.icon(20)).foregroundStyle(Palette.iconInk)
              Text("Find plugins in Marketplace")
                .font(Typography.body)
                .foregroundStyle(Palette.ink)
              Spacer(minLength: 8)
              Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.faint)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .padding(.horizontal, 16)
          .padding(.top, 18)
          .padding(.bottom, 24)
        }
      }
      .background(Palette.desk)
      .navigationDestination(isPresented: $showingMarketplace) {
        MarketplaceView(hostId: host.id)
      }
      .task { await plugins.follow() }
    }
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }

  private var header: some View {
    HStack(spacing: 10) {
      if showBack, let onBack {
        Button(action: onBack) {
          Image(icon: .chevronLeft)
            .font(Typography.icon(17))
            .foregroundStyle(Palette.ink)
            .frame(width: 32, height: 32)
            .background(Palette.subtle, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back")
      }
      VStack(alignment: .leading, spacing: 2) {
        Text("Add a panel")
          .font(Typography.scaled(19, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
        Text("From your plugins on \(host.displayName)")
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
      }
      Spacer(minLength: 8)
      Button {
        dismiss()
      } label: {
        Image(icon: .close)
          .font(Typography.icon(14))
          .foregroundStyle(Palette.ink2)
          .frame(width: 30, height: 30)
          .background(Palette.subtle, in: Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Close")
    }
    .padding(.horizontal, 18)
    .padding(.top, 18)
    .padding(.bottom, 14)
  }

  private func panelRow(_ entry: PluginPanelEntry) -> some View {
    let isOpened = openedIDs.contains(entry.id)
    return Button {
      if !entry.needsSetup {
        OpenedPluginPanels.markOpened(entry.id, on: host)
        openedIDs.insert(entry.id)
      }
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
