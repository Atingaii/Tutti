import KettuKit
import SwiftUI

/// Unified multi-relay combination & failover settings sections for hosts with `multiRelay == true`.
/// Covers Official Relay (Pro), Community Sponsored Pool (Free · Unlimited), and 0–8 self-hosted
/// relays (up to 5 enabled simultaneously), routing mode (`priority` vs `auto`), live Normal &
/// Remote Desktop route previews, priority ordering, and add/edit/remove actions.
struct HostMultiRelaySections: View {
  let host: HostModel
  let settings: HostSettings
  let status: RemoteAccessStatus
  let isOwner: Bool
  let measuringRelays: Bool
  let activeOfficialOrigin: String?
  let onChange: (@escaping () async throws -> Void) -> Void
  let onMeasure: () -> Void
  let onOpenOwnRelayForm: (OwnRelayForm) -> Void
  let onConfirm: (Confirmation) -> Void

  @Environment(AppModel.self) private var app
  @Environment(\.openURL) private var openURL

  private var admin: HostAdminModel { host.admin }
  private var model: String { UIDevice.current.model }

  private var entries: [RelayUIModel.ChainEntry] {
    RelayUIModel.buildHostChainEntries(
      settings: settings,
      status: status,
      hasOfficialEntitlement: app.account.hasOfficialRelayEntitlement)
  }

  private var mode: RelayRoutingMode {
    status.relayMode ?? settings.remote.effectiveRelayMode
  }

  private var preview: RelayUIModel.RoutePreview {
    RelayUIModel.buildRoutePreview(entries: entries, mode: mode)
  }

  private var savedOwnCount: Int {
    settings.remote.effectiveOwnRelays.count
  }

  private var enabledOwnCount: Int {
    settings.remote.effectiveOwnRelays.count(where: \.enabled)
  }

  private var enabledTotalCount: Int {
    entries.count(where: \.enabled)
  }

  var body: some View {
    modeAndPreviewSection
    relayChainSection
    offlineWarningSection
    connectedRegionsSection
  }

  // MARK: 1. Routing Mode & Live Route Preview

  @ViewBuilder private var modeAndPreviewSection: some View {
    Section {
      VStack(alignment: .leading, spacing: 10) {
        if isOwner {
          Segmented(
            selection: Binding(
              get: { mode },
              set: { next in
                guard next != mode else { return }
                onChange { try await admin.setRelayMode(next) }
              }
            ),
            options: RelayRoutingMode.allCases,
            large: true
          ) { option in
            switch option {
            case .priority: Text("Priority")
            case .auto: Text("Auto")
            }
          }
          .accessibilityLabel(Text("Relay routing mode"))
        } else {
          LabeledContent {
            Text(mode == .priority ? "Priority" : "Auto").foregroundStyle(Palette.ink2)
          } label: {
            Text("Routing mode")
          }
        }

        Group {
          if mode == .priority {
            Text("Tries enabled relays from top to bottom. Fails over automatically and returns after 60s.")
          } else {
            Text("Automatically picks the fastest healthy relay across all enabled tiers.")
          }
        }
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)

        routePreviewBox
      }
      .padding(.vertical, 2)
    } header: {
      HStack {
        Text("Relay combination")
        Spacer(minLength: 8)
        Pill(Text("\(enabledTotalCount) active"), tone: enabledTotalCount > 0 ? .ok : .neutral)
      }
    }
  }

  private var routePreviewBox: some View {
    VStack(alignment: .leading, spacing: 8) {
      previewRow(
        label: Text("Normal"),
        prefix: [String(localized: "Direct / LAN")],
        chips: preview.normalChain,
        emptyNote: String(localized: "Direct / VPN only"))

      Divider()

      VStack(alignment: .leading, spacing: 4) {
        previewRow(
          label: Text("Remote Desktop"),
          prefix: [String(localized: "Direct / LAN"), String(localized: "P2P")],
          chips: preview.rdChain,
          emptyNote: String(localized: "Direct / P2P only"))
        if preview.communitySkippedForRd {
          Text("Community Sponsored Pool does not carry Remote Desktop video.")
            .font(Typography.scaled(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .padding(11)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  private func previewRow(
    label: Text,
    prefix: [String],
    chips: [RelayUIModel.PreviewChip],
    emptyNote: String
  ) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      label
        .font(Typography.scaled(11.5, .semibold, relativeTo: .caption2))
        .foregroundStyle(Palette.ink3)
        .textCase(.uppercase)

      let steps: [String] =
        if chips.isEmpty {
          [emptyNote]
        } else {
          prefix + chips.map(chipTitle)
        }
      Text(verbatim: steps.joined(separator: " → "))
        .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func chipTitle(_ chip: RelayUIModel.PreviewChip) -> String {
    switch chip.kind {
    case .official: String(localized: "Official Relay")
    case .community: String(localized: "Community Pool")
    case .own: chip.ownLabel ?? String(localized: "Self-hosted")
    }
  }

  // MARK: 2. Unified Sortable Relay Combination List

  @ViewBuilder private var relayChainSection: some View {
    Section {
      ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
        entryRow(entry, index: index, total: entries.count)
      }

      if isOwner {
        Button {
          onOpenOwnRelayForm(OwnRelayForm(mode: .multiAdd, name: "", url: "", pin: nil, focus: .address))
        } label: {
          HStack(spacing: 8) {
            Label("Add self-hosted relay…", image: .plus)
              .foregroundStyle(savedOwnCount < Relay.maxSavedOwnRelays ? Palette.primaryInk : Palette.ink3)
              .fontWeight(.medium)
            Spacer()
            Text(verbatim: "\(savedOwnCount)/\(Relay.maxSavedOwnRelays)")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
              .monospacedDigit()
          }
        }
        .labelStyle(TintedLabelStyle())
        .disabled(savedOwnCount >= Relay.maxSavedOwnRelays)
      }
    } header: {
      HStack {
        Text(mode == .priority ? "Routing order" : "Relay tiers")
        Spacer(minLength: 8)
        if admin.details?.relayMeasure != false
          && (settings.remote.isOfficialRelayEnabled || settings.remote.isCommunityRelayEnabled)
        {
          Button(action: onMeasure) {
            HStack(spacing: 5) {
              if measuringRelays {
                DotMatrix(phase: .fetch, size: 12, tint: Palette.primaryInk)
                Text("Testing…")
              } else {
                Image(icon: .refresh).font(Typography.icon(13))
                Text("Test")
              }
            }
            .font(Typography.facts)
            .foregroundStyle(Palette.primaryInk)
          }
          .buttonStyle(.plain)
          .disabled(measuringRelays)
        }
      }
    } footer: {
      FormFootnoteMark {
        Text("Save up to 8 self-hosted relays (up to 5 enabled at once). Reorder rows to set failover priority.")
      }
    }
  }

  @ViewBuilder
  private func entryRow(_ entry: RelayUIModel.ChainEntry, index: Int, total: Int) -> some View {
    HStack(alignment: .center, spacing: 10) {
      rankBadge(for: entry)

      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(verbatim: entryTitle(entry))
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(entry.lockedReason != nil ? Palette.ink3 : Palette.ink)
            .lineLimit(1)
          entryBadge(entry)
        }

        if entry.kind == .own, let cfg = entry.ownConfig {
          let hostText = OwnRelay.name(cfg.url)
          let keySuffix = entry.ownReport?.keyEnd.map { "krk_••••\($0)" }
          let meta = [hostText, keySuffix].compactMap { $0 }.joined(separator: " · ")
          HStack(spacing: 5) {
            Text(verbatim: meta)
              .font(Typography.mono(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
              .truncationMode(.middle)
            if cfg.pin != nil {
              Pill("Cert pinned", tone: .neutral)
            }
          }
        }

        HStack(spacing: 5) {
          Circle().fill(stateColor(entry.state)).frame(width: 7, height: 7)
          Text(verbatim: entryStatusLine(entry))
            .lineLimit(2)
        }
        .font(Typography.facts)
        .foregroundStyle(entry.state == .failed ? Palette.dangerStrong : Palette.ink3)
      }

      Spacer(minLength: 4)

      if isOwner {
        HStack(spacing: 6) {
          if mode == .priority && total > 1 {
            VStack(spacing: 2) {
              Button {
                moveSlot(from: index, to: index - 1)
              } label: {
                Image(icon: .chevronUp)
                  .font(Typography.icon(12, .semibold))
                  .foregroundStyle(index > 0 ? Palette.ink2 : Palette.ink3.opacity(0.3))
                  .frame(width: 24, height: 18)
              }
              .buttonStyle(.plain)
              .disabled(index == 0)
              .accessibilityLabel(Text("Move up"))

              Button {
                moveSlot(from: index, to: index + 1)
              } label: {
                Image(icon: .chevronDown)
                  .font(Typography.icon(12, .semibold))
                  .foregroundStyle(index < total - 1 ? Palette.ink2 : Palette.ink3.opacity(0.3))
                  .frame(width: 24, height: 18)
              }
              .buttonStyle(.plain)
              .disabled(index >= total - 1)
              .accessibilityLabel(Text("Move down"))
            }
          }

          if entry.lockedReason == .proRequired {
            Button("Upgrade") {
              openURL(app.account.manageURL)
            }
            .buttonStyle(.secondary(.small))
          } else {
            Toggle(
              "",
              isOn: Binding(
                get: { entry.enabled },
                set: { next in toggleEntry(entry, to: next) }
              )
            )
            .labelsHidden()
            .disabled(!entry.canToggle)
          }

          if entry.kind == .own, let cfg = entry.ownConfig {
            Menu {
              if mode == .priority && index > 0 {
                Button {
                  moveSlot(from: index, to: 0)
                } label: {
                  Label("Move to top", image: .arrowUp)
                }
              }
              Button {
                onOpenOwnRelayForm(
                  OwnRelayForm(
                    mode: .multiEdit(id: cfg.id),
                    name: cfg.name ?? "",
                    url: cfg.url,
                    pin: cfg.pin,
                    focus: .address))
              } label: {
                Label("Edit relay…", image: .edit)
              }
              Button {
                onOpenOwnRelayForm(
                  OwnRelayForm(
                    mode: .multiEdit(id: cfg.id),
                    name: cfg.name ?? "",
                    url: cfg.url,
                    pin: cfg.pin,
                    focus: .key))
              } label: {
                Label("Replace access key…", image: .key)
              }
              Divider()
              Button(role: .destructive) {
                askRemoveOwnRelay(cfg)
              } label: {
                Label("Remove relay", image: .trash)
              }
            } label: {
              Image(icon: .more)
                .font(Typography.icon(16))
                .foregroundStyle(Palette.ink3)
                .frame(width: 26, height: 28)
            }
            .accessibilityLabel(Text("More options"))
          }
        }
      } else {
        Text(entry.enabled ? "On" : "Off")
          .font(Typography.facts)
          .foregroundStyle(entry.enabled ? Palette.ink2 : Palette.ink3)
      }
    }
    .padding(.vertical, 2)
  }

  @ViewBuilder private func rankBadge(for entry: RelayUIModel.ChainEntry) -> some View {
    if let rank = entry.rank {
      Text(verbatim: "#\(rank)")
        .font(Typography.mono(12, relativeTo: .caption).weight(.semibold))
        .foregroundStyle(rank == 1 ? Palette.primaryInk : Palette.ink2)
        .frame(width: 28, height: 24)
        .background(
          (rank == 1 ? Palette.primaryInk.opacity(0.12) : Palette.subtle),
          in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    } else {
      let icon: ImageResource =
        switch entry.kind {
        case .official: entry.lockedReason != nil ? .lock : .sparkles
        case .community: .globe
        case .own: .server
        }
      Image(icon: icon)
        .font(Typography.icon(15))
        .foregroundStyle(Palette.ink3)
        .frame(width: 28, height: 24)
    }
  }

  private func entryTitle(_ entry: RelayUIModel.ChainEntry) -> String {
    switch entry.kind {
    case .official:
      String(localized: "Official Relay")
    case .community:
      String(localized: "Community Sponsored Pool")
    case .own:
      entry.ownConfig?.name.flatMap { $0.isEmpty ? nil : $0 }
        ?? entry.ownReport?.name.flatMap { $0.isEmpty ? nil : $0 }
        ?? entry.ownConfig.map { OwnRelay.name($0.url) }
        ?? String(localized: "Self-hosted relay")
    }
  }

  @ViewBuilder private func entryBadge(_ entry: RelayUIModel.ChainEntry) -> some View {
    switch entry.kind {
    case .official:
      Pill("Pro", tone: .fox)
    case .community:
      Pill("Free · Unlimited", tone: .ok)
    case .own:
      Pill("Self-hosted", tone: .blue)
    }
  }

  private func stateColor(_ state: RelayUIModel.EntryState) -> Color {
    switch state {
    case .connected: Palette.ok
    case .connecting: TaskInk.amberText
    case .failed: Palette.dangerStrong
    case .off, .locked: Palette.ink3.opacity(0.45)
    }
  }

  private func entryStatusLine(_ entry: RelayUIModel.ChainEntry) -> String {
    if let locked = entry.lockedReason {
      switch locked {
      case .localMode:
        return String(localized: "Cloud services are off on \(host.displayName)")
      case .signedOut:
        return String(localized: "\(host.displayName) is signed out of Kettu")
      case .proRequired:
        return String(localized: "Tutti Pro required · supports Remote Desktop")
      }
    }
    switch entry.state {
    case .connected:
      var parts = [String(localized: "Connected")]
      if let rtt = entry.bestRtt { parts.append(String(localized: "\(String(rtt)) ms")) }
      if entry.kind != .own && entry.regionCount > 0 {
        parts.append(Inflected.text("^[\(entry.regionCount) region](inflect: true)"))
      } else if entry.kind == .own, let version = entry.ownReport?.version {
        parts.append(String(localized: "relay \(version)"))
      }
      return parts.joined(separator: " · ")
    case .connecting:
      return String(localized: "Connecting…")
    case .failed:
      switch entry.error {
      case "unauthorized", "forbidden":
        return entry.kind == .own
          ? String(localized: "Access key refused")
          : String(localized: "Account authorization refused")
      case "conflict":
        return String(localized: "Another copy of Tutti signs in as this computer.")
      default:
        return String(localized: "Cannot reach relay")
      }
    case .off, .locked:
      switch entry.kind {
      case .official:
        return String(localized: "Off · supports Remote Desktop video")
      case .community:
        return String(localized: "Off · normal sessions & files")
      case .own:
        return String(localized: "Disabled")
      }
    }
  }

  // MARK: 3. Offline Device Warning

  @ViewBuilder private var offlineWarningSection: some View {
    let offline = status.offlinePairedDevices(excluding: app.deviceId)
    if enabledTotalCount >= 2 && !offline.isEmpty {
      let count = offline.count
      let names = offline.prefix(3).map(\.name).formatted(.list(type: .and))
      Section {
        Banner(tone: .warn, icon: .alert) {
          Text(
            "^[\(count) paired device](inflect: true) (\(names)) is currently offline. Before disabling an active relay, let offline devices reconnect to sync the updated routing chain."
          )
        }
        .formBareRow()
      }
    }
  }

  // MARK: 4. Connected Cloud Regions Split by Tier

  @ViewBuilder private var connectedRegionsSection: some View {
    let officialList = status.officialRelays ?? []
    let communityList = status.communityRelays ?? []
    let hasSplit = !officialList.isEmpty || !communityList.isEmpty

    if !officialList.isEmpty {
      Section {
        ForEach(officialList) { relay in
          MultiRelayRegionRow(relay: relay, isActiveForThisDevice: isActiveRegion(relay))
        }
      } header: {
        Text("Official Relay regions")
      }
    }

    if !communityList.isEmpty {
      Section {
        ForEach(communityList) { relay in
          MultiRelayRegionRow(relay: relay, isActiveForThisDevice: isActiveRegion(relay))
        }
      } header: {
        Text("Community Sponsored Pool regions")
      }
    }

    if !hasSplit, case .on(let relays) = status.relay, !relays.isEmpty {
      Section {
        ForEach(relays) { relay in
          MultiRelayRegionRow(relay: relay, isActiveForThisDevice: isActiveRegion(relay))
        }
      } header: {
        Text("Connected regions")
      }
    }
  }

  private func isActiveRegion(_ relay: KettuKit.RelayRegionStatus) -> Bool {
    guard let active = activeOfficialOrigin else { return false }
    if let origin = Relay.origin(of: relay.url), origin == active { return true }
    let main = app.account.services.relay
    if let mapped = app.account.regionStatus.origin(forOfficialId: relay.id, main: main), mapped == active {
      return true
    }
    return false
  }

  // MARK: Mutations & Safety Prompts

  private func moveSlot(from source: Int, to destination: Int) {
    var order = entries.map(\.slot)
    guard order.indices.contains(source), order.indices.contains(destination), source != destination else { return }
    let item = order.remove(at: source)
    order.insert(item, at: destination)
    onChange { try await admin.reorderRelays(order: order) }
  }

  private func toggleEntry(_ entry: RelayUIModel.ChainEntry, to next: Bool) {
    if entry.kind == .own, let cfg = entry.ownConfig {
      if next && enabledOwnCount >= Relay.maxEnabledOwnRelays {
        onConfirm(
          Confirmation(
            title: String(localized: "Self-hosted relay limit reached"),
            message: String(
              localized: "Up to 5 self-hosted relays can be enabled at once. Turn off another self-hosted relay first."
            ),
            action: String(localized: "OK")
          ) {}
        )
        return
      }
      let isActive = isCurrentDeviceOn(ownOrigin: cfg.url)
      if !next && isActive {
        let hasBackup = enabledTotalCount > 1
        onConfirm(
          Confirmation(
            title: String(localized: "Disable \(entryTitle(entry))?"),
            message: hasBackup
              ? String(
                localized:
                  "This \(model) is connected through \(entryTitle(entry)) right now. Disabling it will briefly disconnect while switching to the next relay or local network."
              )
              : String(
                localized:
                  "This \(model) is connected through \(entryTitle(entry)) right now and no other relay is enabled. Disabling it will disconnect immediately."
              ),
            action: String(localized: "Disable")
          ) {
            onChange { _ = try await admin.updateOwnRelay(id: cfg.id, enabled: false) }
          })
        return
      }
      onChange { _ = try await admin.updateOwnRelay(id: cfg.id, enabled: next) }
      return
    }

    if entry.kind == .official {
      if !next, case .officialRelay = host.activeRouteInfo.kind {
        askDisableCloudTier(
          title: String(localized: "Turn off Official Relay?"),
          tierName: String(localized: "Official Relay"),
          hasBackup: enabledTotalCount > 1
        ) {
          onChange { try await admin.update(HostSettingsPatch().officialRelay(false)) }
        }
        return
      }
      onChange { try await admin.update(HostSettingsPatch().officialRelay(next)) }
      return
    }

    if entry.kind == .community {
      let onCommunityOrMain: Bool = {
        switch host.activeRouteInfo.kind {
        case .communityRelay, .mainRelay: true
        default: false
        }
      }()
      if !next && onCommunityOrMain {
        askDisableCloudTier(
          title: String(localized: "Turn off Community Sponsored Pool?"),
          tierName: String(localized: "Community Sponsored Pool"),
          hasBackup: enabledTotalCount > 1
        ) {
          onChange { try await admin.update(HostSettingsPatch().communityRelay(false)) }
        }
        return
      }
      onChange { try await admin.update(HostSettingsPatch().communityRelay(next)) }
    }
  }

  private func askDisableCloudTier(
    title: String,
    tierName: String,
    hasBackup: Bool,
    perform: @escaping () -> Void
  ) {
    let message: String =
      hasBackup
      ? String(
        localized:
          "This \(model) is connected through \(tierName) right now. Turning it off will briefly disconnect while switching to another enabled relay or local network."
      )
      : String(
        localized:
          "This \(model) is connected through \(tierName) right now and no other relay is enabled. Turning it off will disconnect immediately."
      )
    onConfirm(
      Confirmation(
        title: title,
        message: message,
        action: String(localized: "Turn off"),
        run: perform))
  }

  private func askRemoveOwnRelay(_ cfg: HostSettings.OwnRelayConfig) {
    let label = cfg.name.flatMap { $0.isEmpty ? nil : $0 } ?? OwnRelay.name(cfg.url)
    let isActive = isCurrentDeviceOn(ownOrigin: cfg.url)
    let message: String =
      isActive
      ? String(
        localized:
          "This \(model) is connected through \(label) right now. Removing it deletes its saved access key on \(host.displayName) and drops the current connection."
      )
      : String(
        localized:
          "Removes \(label) and its stored access key from \(host.displayName). Paired devices remain paired."
      )
    onConfirm(
      Confirmation(
        title: String(localized: "Remove \(label)?"),
        message: message,
        action: String(localized: "Remove")
      ) {
        onChange { try await admin.removeOwnRelay(id: cfg.id) }
      })
  }

  private func isCurrentDeviceOn(ownOrigin: String) -> Bool {
    guard case .relay(let origin, _, _, true)? = host.reach else { return false }
    return (Relay.origin(of: origin) ?? origin) == (Relay.origin(of: ownOrigin) ?? ownOrigin)
  }
}

/// One cloud relay region row inside the multi-relay connected regions section.
private struct MultiRelayRegionRow: View {
  let relay: KettuKit.RelayRegionStatus
  var isActiveForThisDevice = false
  @Environment(AppModel.self) private var app

  var body: some View {
    let (state, color) = look
    let title = app.account.regionStatus.name(for: relay, main: app.account.services.relay)
    HStack(spacing: 10) {
      Circle().fill(color).frame(width: 7, height: 7).frame(width: 20)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: title).lineLimit(1)
        if isActiveForThisDevice {
          Text("Used by this \(UIDevice.current.model)")
            .font(Typography.facts)
            .foregroundStyle(Palette.primaryInk)
        }
      }
      Spacer(minLength: 8)
      if let rtt = relay.rtt, relay.connection.state == "connected" {
        Pill(Text(verbatim: "\(rtt) ms"), tone: rtt < 80 ? .ok : .neutral)
      }
      state
        .font(Typography.scaled(14, relativeTo: .subheadline))
        .foregroundStyle(color == Palette.ok ? AnyShapeStyle(Palette.ink3) : AnyShapeStyle(color))
    }
    .accessibilityElement(children: .combine)
  }

  private var look: (Text, Color) {
    switch relay.connection.state {
    case "connected": (Text("Connected"), Palette.ok)
    case "connecting": (Text("Connecting"), TaskInk.amberText)
    case "conflict": (Text("Identity in use"), TaskInk.amberText)
    default:
      switch relay.connection.error {
      case "unauthorized", "forbidden": (Text("Refused"), Palette.dangerStrong)
      case "too_many": (Text("Too many connections"), TaskInk.amberText)
      default: (Text("Cannot reach"), Palette.dangerStrong)
      }
    }
  }
}
