import KettuKit
import SwiftUI

/// Subtle clickable provider source pill shown on external memory layers and entry headers.
/// Tapping navigates to the backing plugin's home page (or Settings › Memory when unavailable).
struct MemoryProviderSourcePill: View {
  let host: HostModel
  let backendId: String
  let name: String
  var state: String = "ready"
  /// When true, falls back to Settings › Memory if the plugin ID cannot be resolved.
  var fallbackToMemorySettings = false

  private var pluginId: String? {
    MemoryProvidersConfig.parsePluginBackendId(backendId)?.pluginId
  }

  private var stateText: String? {
    MemoryText.stateLabel(state)
  }

  var body: some View {
    if let pluginId, state != "missing" {
      NavigationLink {
        PluginRouteView(host: host, pluginId: pluginId)
      } label: {
        pillLabel
      }
      .buttonStyle(.plain)
      .textCase(nil)
    } else if fallbackToMemorySettings {
      NavigationLink {
        HostMemoryPage(host: host)
      } label: {
        pillLabel
      }
      .buttonStyle(.plain)
      .textCase(nil)
    } else {
      NavigationLink {
        MarketplaceView(hostId: host.id, tab: .plugins)
      } label: {
        pillLabel
      }
      .buttonStyle(.plain)
      .textCase(nil)
    }
  }

  private var pillLabel: some View {
    HStack(spacing: 5) {
      Circle()
        .fill(dotColor)
        .frame(width: 6, height: 6)
      Text(verbatim: name)
        .lineLimit(1)
      if let stateText {
        Text(verbatim: "·")
          .foregroundStyle(Palette.faint)
        Text(verbatim: stateText)
          .foregroundStyle(stateInk)
          .lineLimit(1)
      }
      Image(icon: .chevronRight)
        .font(Typography.icon(10.5, .semibold))
        .foregroundStyle(Palette.faint)
    }
    .font(Typography.scaled(12, .medium, relativeTo: .caption))
    .foregroundStyle(Palette.ink2)
    .padding(.horizontal, 8)
    .frame(minHeight: 22)
    .background(Palette.subtle, in: Capsule())
    .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.5))
    .fixedSize(horizontal: false, vertical: true)
  }

  private var dotColor: Color {
    switch state {
    case "ready": Palette.success
    case "needs_setup": Palette.warning
    case "error", "missing": Palette.danger
    default: Palette.faint
    }
  }

  private var stateInk: Color {
    switch state {
    case "needs_setup": Palette.warning
    case "error", "missing": Palette.danger
    default: Palette.ink3
    }
  }
}

/// Centered recovery guide card rendered inside a memory layer whose external provider is degraded
/// (`needs_setup`, `disabled`, `error`, or `missing`). Never silently reverts to built-in storage.
struct MemoryDegradedCard: View {
  let host: HostModel
  let layer: MemoryLayer
  let status: MemoryLayerBackendStatus
  var onSwitchedBuiltin: (() -> Void)? = nil

  @State private var switching = false
  @State private var failure: String?
  @Environment(AppModel.self) private var app: AppModel?

  private var memory: HostMemory { HostMemory.of(host) }
  private var connected: Bool { host.state.isConnected }
  private var providerName: String { memory.backendDisplayName(status.backendId) }
  private var pluginId: String? { memory.pluginId(for: status.backendId) }

  private var iconTint: Color {
    switch status.state {
    case "needs_setup": Palette.warning
    case "error", "missing": Palette.danger
    default: Palette.ink3
    }
  }

  private var iconBg: Color {
    switch status.state {
    case "needs_setup": Palette.warningTint
    case "error", "missing": Palette.dangerTint
    default: Palette.subtle
    }
  }

  var body: some View {
    VStack(spacing: 12) {
      Image(icon: status.state == "disabled" ? .plug : .alert)
        .font(Typography.icon(20, .medium))
        .foregroundStyle(iconTint)
        .frame(width: 40, height: 40)
        .background(iconBg, in: Circle())
        .accessibilityHidden(true)

      VStack(spacing: 4) {
        Text(verbatim: MemoryText.degradedTitle(provider: providerName, state: status.state))
          .font(Typography.scaled(15.5, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)

        Text(verbatim: MemoryText.degradedBody(state: status.state))
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)

        if let detail = status.error?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
          Text(verbatim: detail)
            .font(Typography.mono(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .padding(.top, 2)
        }
      }

      VStack(spacing: 8) {
        if let pluginId, status.state != "missing" {
          NavigationLink {
            PluginRouteView(host: host, pluginId: pluginId)
          } label: {
            Text("Open plugin settings")
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.primary(.regular, fill: true))
        } else {
          NavigationLink {
            MarketplaceView(hostId: host.id, tab: .plugins)
          } label: {
            Text("Browse memory plugins")
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.primary(.regular, fill: true))
        }

        Button {
          switchToBuiltin()
        } label: {
          HStack(spacing: 6) {
            if switching {
              DotMatrix(phase: .chase, size: 13, tint: Palette.ink2)
            }
            Text("Switch back to Tutti built-in")
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.secondary(.regular, fill: true))
        .disabled(!connected || switching)
      }
      .padding(.top, 2)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 12)
    .padding(.horizontal, 4)
    .failureAlert($failure)
  }

  private func switchToBuiltin() {
    switching = true
    let next = memory.providers.resettingLayerToBuiltin(layer, backends: memory.availableBackends)
    Task {
      defer { switching = false }
      do {
        _ = try await memory.setProviders(next)
        let layerName = MemoryText.layerShortName(layer)
        app?.toast = Toast(
          message: String(localized: "Switched \(layerName) back to Tutti built-in"),
          action: String(localized: "OK"),
          seconds: 2.5
        ) {}
        onSwitchedBuiltin?()
      } catch {
        failure = MemoryText.failure(error)
      }
    }
  }
}

/// Shared paged search state for external memory layers (debounced `memory.query` + `Load more`).
struct MemorySearchPage {
  var items: [MemoryEntry] = []
  var hasMore: Bool = false
  var total: Int?
  var mode: String?
  var loading: Bool = false
  var loadingMore: Bool = false
  var error: String?
}
