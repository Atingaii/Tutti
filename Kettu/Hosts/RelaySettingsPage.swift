import KettuKit
import SwiftUI

/// The relays a computer is reached through when a device cannot reach it directly: in the order
/// it tries them, with the one in use, and the official regions it connects to. The computer keeps
/// its relays to itself; the regions, and how fast each is, are its owner's to choose from here.
struct RelaySettingsPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var ownForm: OwnRelayForm?
  @State private var confirm: Confirmation?
  @State private var failure: String?
  @State private var measuring = false

  private var admin: HostAdminModel { host.admin }
  private var editable: Bool { host.isMine && !admin.remoteIsLocal }
  private var model: String { UIDevice.current.model }
  private var main: String { app.account.services.relay }

  /// One relay, or one kind of Kettu's, as a row.
  private struct Row: Identifiable {
    let id: String
    let name: String
    let icon: ImageResource
    let note: String
    let end: Text
    var tone: Tone?
    var on = true
  }

  var body: some View {
    Form {
      if let settings = admin.settings, let status = admin.remote {
        Section {
          lead(settings, status)
            .font(Typography.scaled(16, relativeTo: .callout))
            .lineSpacing(3)
            .foregroundStyle(Palette.ink2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .formBareRow()
        }
        Section {
          let rows = rows(settings, status)
          ForEach(rows) { line($0) }
          if rows.isEmpty { Text("No relay").foregroundStyle(Palette.ink3) }
        } footer: {
          FormFootnoteMark {
            Text("A relay only passes sealed data; it can’t read your sessions.")
            if host.isMine, !editable {
              Text("Relays are added, ordered and turned off at \(host.displayName) itself.")
            }
          }
        }
        if editable { older(settings) }
        if settings.remote.kettuRelayEnabled { regions(settings, status) }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Relay"), computer: host)
    .toolbar {
      if admin.details?.relayMeasure == true, admin.settings?.remote.kettuRelayEnabled == true {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            measure()
          } label: {
            if measuring { DotMatrix(phase: .fetch, size: 15, tint: Palette.ink) } else { Image(icon: .refresh) }
          }
          .disabled(measuring || !host.state.isConnected)
          .accessibilityLabel("Measure again")
        }
      }
    }
    .sheet(item: $ownForm) { form in
      NavigationStack { OwnRelayPage(host: host, form: form) }
    }
    .confirmation($confirm)
    .failureAlert($failure)
  }

  private func lead(_ settings: HostSettings, _ status: RemoteAccessStatus) -> Text {
    let auto = (status.relayMode ?? settings.remote.effectiveRelayMode) == .auto
    return auto
      ? Text("Used when a device can’t reach this computer directly. Tutti picks the fastest that works.")
      : Text("Used when a device can’t reach this computer directly. Tutti tries them from the top.")
  }

  // MARK: The relays

  private func line(_ row: Row) -> some View {
    HStack(spacing: 12) {
      TwoLineLabel(title: Text(verbatim: row.name), note: Text(verbatim: row.note), icon: row.icon)
        .opacity(row.on ? 1 : 0.5)
      Spacer(minLength: 8)
      if let tone = row.tone {
        Pill(row.end, tone: tone)
      } else {
        row.end.font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
      }
    }
    .accessibilityElement(children: .combine)
  }

  private func rows(_ settings: HostSettings, _ status: RemoteAccessStatus) -> [Row] {
    if admin.details?.multiRelay == true {
      return RelayUIModel.buildHostChainEntries(
        settings: settings, status: status, hasOfficialEntitlement: app.account.hasOfficialRelayEntitlement
      ).map { entry in
        let used = isUsed(entry.kind, origin: entry.ownConfig?.url)
        return Row(
          id: entry.slot, name: name(entry), icon: icon(entry.kind), note: note(entry, status),
          end: end(entry, used: used), tone: used ? .blue : entry.state == .failed ? .bad : nil, on: entry.enabled)
      }
    }
    var rows: [Row] = []
    if settings.remote.kettuRelayEnabled {
      let used = isUsed(.official, origin: nil) || isUsed(.community, origin: nil)
      let failed = ["failed", "conflict"].contains(status.relay?.summary ?? "")
      rows.append(
        Row(
          id: "kettu", name: String(localized: "Official relay"), icon: .cloud,
          note: status.relay == .signedOut
            ? String(localized: "\(host.displayName) is signed out of Tutti") : fastest(connected(status)),
          end: used ? Text("In use") : failed ? Text("Can’t reach") : Text("Standing by"),
          tone: used ? .blue : failed ? .bad : nil))
    }
    if settings.remote.isOwnRelayEnabled, let own = status.ownRelay {
      let used = isUsed(.own, origin: own.url)
      let state = own.connection?.state
      let failed = state != nil && state != "connected" && state != "connecting"
      rows.append(
        Row(
          id: own.url, name: own.name.flatMap { $0.isEmpty ? nil : $0 } ?? OwnRelay.name(own.url), icon: .server,
          note: ownNote(rtt: own.rtt, key: own.keyEnd),
          end: used ? Text("In use") : failed ? Text("Can’t reach") : Text("Standing by"),
          tone: used ? .blue : failed ? .bad : nil))
    }
    return rows
  }

  private func icon(_ kind: RelayUIModel.SlotKind) -> ImageResource {
    switch kind {
    case .official: .cloud
    case .community: .globe
    case .own: .server
    }
  }

  private func name(_ entry: RelayUIModel.ChainEntry) -> String {
    switch entry.kind {
    case .official: String(localized: "Official relay")
    case .community: String(localized: "Community pool")
    case .own:
      [entry.ownConfig?.name, entry.ownReport?.name].compactMap(\.self).first { !$0.isEmpty }
        ?? entry.ownConfig.map { OwnRelay.name($0.url) } ?? String(localized: "Own relay")
    }
  }

  /// "Tokyo · 48 ms", "Your own · 61 ms", or why it cannot be used.
  private func note(_ entry: RelayUIModel.ChainEntry, _ status: RemoteAccessStatus) -> String {
    switch entry.lockedReason {
    case .localMode: return String(localized: "Cloud services are off on \(host.displayName)")
    case .signedOut: return String(localized: "\(host.displayName) is signed out of Tutti")
    case .proRequired: return String(localized: "Unlock it with points")
    case nil: break
    }
    if entry.state == .failed {
      switch entry.error {
      case "unauthorized", "forbidden": return String(localized: "It refused the key")
      case "conflict": return String(localized: "Another copy of Tutti signs in as this computer.")
      default: break
      }
    }
    switch entry.kind {
    case .official:
      return entry.enabled
        ? fastest(status.officialRelays ?? connected(status)) : String(localized: "Fast, and carries Screen")
    case .community:
      return entry.enabled ? fastest(status.communityRelays ?? []) : String(localized: "Free, shared by everyone")
    case .own: return ownNote(rtt: entry.bestRtt, key: entry.ownReport?.keyEnd)
    }
  }

  private func ownNote(rtt: Int?, key: String?) -> String {
    [
      String(localized: "Your own"), rtt.map { String(localized: "\(String($0)) ms") }, key.map { "krk_••••\($0)" },
    ].compactMap(\.self).joined(separator: " · ")
  }

  private func end(_ entry: RelayUIModel.ChainEntry, used: Bool) -> Text {
    if used { return Text("In use") }
    guard entry.enabled, entry.lockedReason == nil else { return Text("Off") }
    return switch entry.state {
    case .connected: Text("Standing by")
    case .connecting: Text("Connecting…")
    case .failed: Text("Can’t reach")
    case .off, .locked: Text("Off")
    }
  }

  /// This device's own connection goes through it now.
  private func isUsed(_ kind: RelayUIModel.SlotKind, origin: String?) -> Bool {
    switch (host.activeRouteInfo.kind, kind) {
    case (.officialRelay, .official), (.mainRelay, .official), (.communityRelay, .community): true
    case (.ownRelay(let current, _, _), .own):
      origin.map { (Relay.origin(of: $0) ?? $0) == (Relay.origin(of: current) ?? current) } ?? false
    default: false
    }
  }

  private func connected(_ status: RemoteAccessStatus) -> [KettuKit.RelayRegionStatus] {
    if case .on(let relays) = status.relay { relays } else { [] }
  }

  private func fastest(_ relays: [KettuKit.RelayRegionStatus]) -> String {
    let best = relays.filter { $0.connection.state == "connected" && $0.id != "main" }
      .min { ($0.rtt ?? .max) < ($1.rtt ?? .max) }
    guard let best else { return String(localized: "Run by Tutti") }
    return [
      app.account.regionStatus.name(for: best, main: main), best.rtt.map { String(localized: "\(String($0)) ms") },
    ].compactMap(\.self).joined(separator: " · ")
  }

  // MARK: The regions

  private struct Region: Identifiable {
    let id: String
    let name: String
    let time: Int?
    let connected: Bool
  }

  @ViewBuilder private func regions(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    let list = regionList(status)
    let chosen = settings.remote.relayRegions
    if !list.isEmpty {
      Section {
        ForEach(list) { region in
          let on = chosen?.contains(region.id) ?? region.connected
          Button {
            choose(region.id, chosen: chosen, on: on)
          } label: {
            HStack(spacing: 12) {
              Label {
                Text(verbatim: region.name).foregroundStyle(Palette.ink)
              } icon: {
                Image(icon: .location)
              }
              Spacer(minLength: 8)
              if let time = region.time {
                Text("\(String(time)) ms").foregroundStyle(Palette.ink2).monospacedDigit()
              }
              if on { Image(icon: .check).font(Typography.icon(17, .semibold)).foregroundStyle(Palette.control) }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(on ? .isSelected : [])
        }
        if host.isMine {
          Toggle(
            isOn: Binding(
              get: { chosen == nil },
              set: { auto in
                let kept = list.filter(\.connected).map(\.id)
                change {
                  try await admin.update(
                    HostSettingsPatch().relayRegions(auto ? nil : kept.isEmpty ? [list[0].id] : kept))
                }
              })
          ) {
            Label("Pick the fastest", image: .magic)
          }
        }
      } header: {
        Text("Official regions")
      }
      .disabled(!host.isMine || !host.state.isConnected)
    }
  }

  /// The computer's regions with its own times, and the others this device knows with this one's.
  private func regionList(_ status: RemoteAccessStatus) -> [Region] {
    let snapshot = app.account.regionStatus.snapshot
    var list = connected(status).filter { $0.id != "main" }.map {
      Region(
        id: $0.id, name: app.account.regionStatus.name(for: $0, main: main), time: $0.rtt,
        connected: $0.connection.state == "connected")
    }
    for region in snapshot.regions where !list.contains(where: { $0.id == region.id }) {
      guard Relay.origin(of: region.origin) != Relay.origin(of: main) else { continue }
      list.append(
        Region(
          id: region.id, name: app.account.regionStatus.name(region.origin, main: main),
          time: snapshot.roundTrips[region.origin], connected: false))
    }
    return list.sorted { ($0.time ?? .max) < ($1.time ?? .max) }
  }

  /// A region tapped while Kettu picks takes its place; later ones join it. The last one stays.
  private func choose(_ id: String, chosen: [String]?, on: Bool) {
    var next = chosen ?? []
    if chosen == nil {
      next = [id]
    } else if on {
      guard next.count > 1 else { return }
      next.removeAll { $0 == id }
    } else {
      next.append(id)
    }
    change { try await admin.update(HostSettingsPatch().relayRegions(next)) }
  }

  private func measure() {
    guard !measuring else { return }
    measuring = true
    Task {
      defer { measuring = false }
      do { try await host.client.measureRelays() } catch { failure = error.localizedDescription }
    }
  }

  // MARK: Older computers

  /// The switches of a computer that still lets its owner's devices change how it is reached.
  @ViewBuilder private func older(_ settings: HostSettings) -> some View {
    let both = admin.details?.dualRelay == true
    let choice = settings.remote.choice
    let kept = settings.remote.ownRelay
    Section {
      SettingRow(
        title: Text("Use the official relay"), on: settings.remote.kettuRelayEnabled, editable: true
      ) { on in
        let patch =
          both
          ? HostSettingsPatch().relay(on)
          : admin.details?.ownRelay == true
            ? HostSettingsPatch().relay(on ? .kettu : .off) : HostSettingsPatch().relay(on)
        turn(on, used: isUsed(.official, origin: nil) || isUsed(.community, origin: nil), patch)
      }
      if admin.details?.ownRelay == true || both {
        if kept != nil {
          SettingRow(
            title: Text("Use your own relay"), note: kept.map { Text(verbatim: OwnRelay.name($0.url)) },
            on: both ? settings.remote.isOwnRelayEnabled : choice == .own, editable: true
          ) { on in
            let patch = both ? HostSettingsPatch().ownRelayEnabled(on) : HostSettingsPatch().relay(on ? .own : .kettu)
            turn(on, used: isUsed(.own, origin: kept?.url), patch)
          }
        }
        Button {
          ownForm = OwnRelayForm(url: kept?.url ?? "", pin: kept?.pin, focus: .address)
        } label: {
          Label(kept == nil ? "Set up your own relay…" : "Change your own relay…", image: .server)
        }
        .labelStyle(TintedLabelStyle())
      }
    }
  }

  /// Asks first when this device's own connection goes through what is turned off.
  private func turn(_ on: Bool, used: Bool, _ patch: HostSettingsPatch) {
    guard !on, used else { return change { try await admin.update(patch) } }
    confirm = Confirmation(
      title: String(localized: "Turn off this relay?"),
      message: String(
        localized:
          "This \(model) is connected through it right now and will disconnect. It comes back by itself over another relay or the local network if there is one."
      ),
      action: String(localized: "Turn off")
    ) { change { try await admin.update(patch) } }
  }

  private func change(_ action: @escaping () async throws -> Void) {
    Task {
      do { try await action() } catch { failure = error.localizedDescription }
    }
  }
}
