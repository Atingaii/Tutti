import KettuKit
import SwiftUI
import os

extension RelayUse {
  /// Builds relay usage summary from current app state.
  @MainActor init(app: AppModel) {
    self.init(
      isSignedIn: app.account.isSignedIn,
      kettuRelayOn: app.account.relayOn,
      hosts: app.hosts.map {
        RelayHostSnapshot(
          state: $0.state, reach: $0.reach, ownRelay: $0.ownRelayOrigin, usesKettuRelay: $0.usesKettuRelay)
      },
      main: app.account.services.relay)
  }
}

/// What the relay regions say for the screens: the regions of this device's list and its round
/// trip to each, kept current from the region service. Settings' Connection row and the Connection
/// page read it.
@Observable
final class RelayRegionStatus {
  private(set) var snapshot = RelayRegionService.Snapshot()
  @ObservationIgnored private var watching: Task<Void, Never>?

  init(_ service: RelayRegionService) {
    let changes = service.changes()
    watching = Task { [weak self] in
      let first = await service.snapshot
      self?.take(first)
      for await _ in changes {
        guard let self else { return }
        take(await service.snapshot)
      }
    }
  }

  private func take(_ snapshot: RelayRegionService.Snapshot) {
    #if DEBUG
      if gallery { return }
    #endif
    self.snapshot = snapshot
  }

  #if DEBUG
    @ObservationIgnored private var gallery = false

    /// A gallery's regions and round trips, in place of the service's.
    func showGallery(_ snapshot: RelayRegionService.Snapshot) {
      gallery = true
      self.snapshot = snapshot
    }
  #endif

  /// Active app language code used for resolving localized official relay region names.
  private func activeLanguage(_ override: String?) -> String? {
    override ?? ShownLanguage.code ?? Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first
  }

  /// Whether `text` is a safe human-readable region label rather than a raw URL, hostname, or IP:port.
  static func isSafeRegionLabel(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    if trimmed.contains("://") || trimmed.contains(":") || trimmed.hasPrefix("[") { return false }
    if trimmed.contains(".") && !trimmed.contains(" ") { return false }
    return true
  }

  /// Returns `"Main relay"` or the localized official region label from verified lists or safe
  /// `HostReach` fallback metadata; returns `nil` when a non-main official origin is still unnamed.
  func regionLabel(
    _ origin: String,
    main: String,
    fallbackRegion: String? = nil,
    fallbackNames: [String: String] = [:],
    language: String? = nil
  ) -> String? {
    let normalized = Relay.origin(of: origin) ?? origin
    let normalizedMain = Relay.origin(of: main) ?? main
    if normalized == normalizedMain { return String(localized: "Main relay") }
    let lang = activeLanguage(language)
    if let fallback = snapshot.names[normalized], Self.isSafeRegionLabel(fallback) {
      return RelayRegions.localizedName(
        fallback: fallback,
        names: snapshot.localizedNames[normalized] ?? [:],
        language: lang)
    }
    if let fallbackRegion, Self.isSafeRegionLabel(fallbackRegion) {
      let safeNames = fallbackNames.filter { Self.isSafeRegionLabel($0.value) }
      return RelayRegions.localizedName(fallback: fallbackRegion, names: safeNames, language: lang)
    }
    return Relay.region(of: normalized, main: normalizedMain).map { String(localized: "Region \($0.uppercased())") }
  }

  /// "Main relay", the localized official region name from verified lists or safe reach metadata,
  /// or a generic official label when unnamed; never exposes raw official hostnames or IP addresses.
  func name(
    _ origin: String,
    main: String,
    fallbackRegion: String? = nil,
    fallbackNames: [String: String] = [:],
    language: String? = nil
  ) -> String {
    regionLabel(
      origin,
      main: main,
      fallbackRegion: fallbackRegion,
      fallbackNames: fallbackNames,
      language: language
    ) ?? String(localized: "Official relay")
  }

  /// Extracts safe fallback region metadata from any connected official host using `origin`.
  @MainActor
  static func reachFallback(for origin: String, in hosts: [HostModel]) -> (region: String?, names: [String: String]) {
    let normalized = Relay.origin(of: origin) ?? origin
    for host in hosts {
      if case .relay(let rawOrigin, let region, let regionNames, false)? = host.reach,
        (Relay.origin(of: rawOrigin) ?? rawOrigin) == normalized
      {
        return (region, regionNames)
      }
    }
    return (nil, [:])
  }

  /// Localized display name for a host-reported official relay status (`"Main relay"` or the
  /// localized region name from the host or verified lists), never exposing raw official domains or IPs.
  func name(for status: KettuKit.RelayRegionStatus, main: String, language: String? = nil) -> String {
    if status.id == "main" { return String(localized: "Main relay") }
    if let hostLocalized = status.localizedName(for: activeLanguage(language)) {
      return hostLocalized
    }
    if let origin = Relay.origin(of: status.url), snapshot.names[origin] != nil {
      return name(origin, main: main, language: language)
    }
    if let origin = snapshot.regions.first(where: { $0.id == status.id })?.origin
      ?? snapshot.originsById[status.id]
    {
      return name(origin, main: main, language: language)
    }
    return String(localized: "Region \(status.id.uppercased())")
  }

  /// "38 ms", this device's round trip to the region, once timed.
  func roundTrip(_ origin: String) -> String? {
    snapshot.roundTrips[origin].map { "\($0) ms" }
  }

  /// Measured round-trip milliseconds for an official region origin, if available.
  func roundTripMs(_ origin: String) -> Int? {
    snapshot.roundTrips[origin]
  }

  /// "18 ms", this device's round trip to an owner-hosted relay, once timed.
  func ownRoundTrip(_ origin: String) -> String? {
    snapshot.ownRoundTrips[origin].map { "\($0) ms" }
  }

  /// Resolves the canonical region identifier for an official relay origin (`"main"` for the main
  /// relay), or `nil` when a non-main official origin is not yet present in verified region lists.
  func regionId(for origin: String, main: String) -> String? {
    let normalized = Relay.origin(of: origin) ?? origin
    let normalizedMain = Relay.origin(of: main) ?? main
    if normalized == normalizedMain { return "main" }
    return snapshot.regions.first { $0.origin == normalized }?.id
      ?? snapshot.idsByOrigin[normalized]
      ?? Relay.region(of: normalized, main: normalizedMain)
  }

  /// Resolves an official region identifier (`"main"` or region id) to its origin when known.
  func origin(forOfficialId id: String, main: String) -> String? {
    if id == "main" { return main }
    if let listed = snapshot.regions.first(where: { $0.id == id })?.origin { return listed }
    if let known = snapshot.originsById[id] { return known }
    return snapshot.names.keys.first { Relay.region(of: $0, main: main) == id }
  }

  /// Human-readable label for a user's selected official relay preference.
  func preferenceLabel(_ preference: RelayPreference, main: String) -> String {
    switch preference {
    case .automatic, .own:
      return String(localized: "Automatic")
    case .official(let id):
      if id == "main" { return String(localized: "Main relay") }
      if let origin = origin(forOfficialId: id, main: main) {
        return name(origin, main: main)
      }
      return String(localized: "Region \(id.uppercased())")
    }
  }
}

/// Settings › Connection: official Kettu relay toggle with isolation note when off, collapsed
/// official relay region selector opening a pure-official picker sheet, connected computer route
/// summary, and end-to-end encryption details.
struct ConnectionView: View {
  @Environment(AppModel.self) private var app
  @State private var showingRegionPicker = false
  @State private var confirmingClearOwnRelay = false

  private var main: String { app.account.services.relay }
  private var regions: RelayRegionStatus { app.account.regionStatus }

  /// Global preference is strictly official-only (`automatic` or a fixed official region).
  private var officialPreference: RelayPreference {
    switch app.account.preferredRelay {
    case .automatic: .automatic
    case .official: app.account.preferredRelay
    case .own: .automatic
    }
  }

  var body: some View {
    let use = RelayUse(app: app)
    let device = UIDevice.current.model
    let signedIn = app.account.isSignedIn
    let showOfficialNodes = signedIn && app.account.relayOn
    let ownRelayHostNames = app.hosts.filter { $0.ownRelayEndpoint != nil }.map(\.displayName)

    Form {
      Section {
        if signedIn {
          Toggle(isOn: Binding(get: { app.account.relayOn }, set: { app.setRelay($0) })) {
            TwoLineLabel(
              title: Text("Use official Tutti relay"),
              note: officialToggleNote(use: use),
              icon: .relay)
          }
          Button {
            showingRegionPicker = true
          } label: {
            HStack(spacing: 10) {
              TwoLineLabel(
                title: Text("Official relay region"),
                note: Text(verbatim: officialPreferenceSummary(use: use)),
                icon: .globe
              )
              .foregroundStyle(Palette.ink)
              Spacer(minLength: 8)
              HStack(spacing: 4) {
                Text("Choose")
                Image(icon: .chevronRight).font(Typography.icon(13, .semibold))
              }
              .font(Typography.scaled(14, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
              .fixedSize()
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .opacity(showOfficialNodes ? 1 : 0.45)
          .disabled(!showOfficialNodes)
        } else {
          LabeledContent {
            Text("Needs an account")
          } label: {
            TwoLineLabel(
              title: Text("Official Tutti relay"),
              note: Text("Reach computers without your own relay and enable one-tap discovery"),
              icon: .relay)
          }
        }
      } header: {
        Text("Official relay")
      } footer: {
        if !signedIn {
          FormFootnoteMark {
            if use.hasOwnRelay {
              Text(
                "The official Tutti relay needs a Tutti account. Computers on your own relay still connect without one."
              )
            } else {
              Text(
                "The official Kettu relay needs a Kettu account. Without one this \(device) reaches your computers on your local network or VPN only."
              )
            }
          }
        } else if showOfficialNodes && use.kettuUnreachable && use.kettuOrigins.isEmpty {
          FormFootnoteMark {
            Text("Tutti keeps trying. On your local network, computers are still reached directly.")
          }
        }
      }

      if signedIn && !app.account.relayOn {
        Section {
          Banner(tone: .blue, icon: .shieldCheck) {
            if !ownRelayHostNames.isEmpty {
              let names = ownRelayHostNames.formatted(.list(type: .and))
              Text(
                "Official relay is off. Official regional connections are disconnected, while your own relay connections for \(names) remain active and unaffected."
              )
            } else {
              Text(
                "Official relay is off. Official regional connections are disconnected; local network, VPN, and any owner-hosted relay connections remain unaffected."
              )
            }
          }
          .formBareRow()
        }
      }

      SelfHostedRelayDiscoverySection {
        confirmingClearOwnRelay = true
      }

      if !app.hosts.isEmpty {
        Section {
          ForEach(app.hosts) { computerRouteRow($0) }
        } header: {
          Text("Each computer now")
        } footer: {
          FormFootnoteMark {
            Text(
              "Owner-hosted relays are configured per computer. Open any computer's page to adjust its relay route preference."
            )
          }
        }
      }

      Section {
        HStack(alignment: .top, spacing: 0) {
          sees(
            Text("The relay sees"), .eye,
            [Text("Your account"), Text("Which computer"), Text("When you connect"), Text("How much data")])
          Rectangle().fill(Palette.line).frame(width: 0.5)
          sees(
            Text("It never sees"), .eyeOff,
            [
              Text("Sessions and prompts"), Text("Code and files"), Text("Sign-ins and keys"),
              Text("Anything you send"),
            ])
        }
        .formRowInsets(EdgeInsets())
      } footer: {
        FormFootnoteMark {
          Text("Those are end-to-end encrypted between this \(device) and each computer.")
        }
      }
    }
    .formPage(Text("Connection"))
    .refreshable {
      await app.refreshRelaySpeeds()
    }
    .task {
      // Normalize any legacy global own-relay preference so global selection stays strictly official-only.
      if case .own = app.account.preferredRelay {
        app.setPreferredRelay(.automatic)
      }
    }
    .sheet(isPresented: $showingRegionPicker) {
      OfficialRelayRegionSheet(use: use)
    }
    .confirmationDialog(
      Text("Remove saved relay?"),
      isPresented: $confirmingClearOwnRelay,
      titleVisibility: .visible
    ) {
      Button("Remove saved relay", role: .destructive) {
        app.clearOwnRelayDiscovery()
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The access key will be removed from this device's Keychain. Paired computers stay on this device.")
    }
  }

  private func officialToggleNote(use: RelayUse) -> Text {
    if app.account.relayOn {
      return Text("Reach computers without your own relay and enable one-tap discovery")
    }
    if use.hasOwnRelay {
      return Text("Off: only local network, VPN, or your own relay")
    }
    return Text("Off: only local network or VPN")
  }

  /// Compact one-line summary for the collapsed official region preference row.
  private func officialPreferenceSummary(use: RelayUse) -> String {
    switch officialPreference {
    case .automatic, .own:
      if let currentOrigin = activeOrFastestOfficialOrigin(use: use) {
        let fallback = RelayRegionStatus.reachFallback(for: currentOrigin, in: app.hosts)
        let label = regions.name(
          currentOrigin, main: main, fallbackRegion: fallback.region, fallbackNames: fallback.names)
        if let rtt = regions.roundTrip(currentOrigin) {
          return String(localized: "Automatic · Current: \(label) · \(rtt)")
        }
        return String(localized: "Automatic · Current: \(label)")
      }
      return String(localized: "Automatic · Picks the fastest official region")
    case .official(let id):
      let label = regions.preferenceLabel(.official(id: id), main: main)
      if let origin = regions.origin(forOfficialId: id, main: main), let rtt = regions.roundTrip(origin) {
        return String(localized: "Fixed: \(label) · \(rtt)")
      }
      return String(localized: "Fixed: \(label)")
    }
  }

  /// Active official region if any host uses one, otherwise the fastest measured official region.
  private func activeOrFastestOfficialOrigin(use: RelayUse) -> String? {
    let times = regions.snapshot.roundTrips
    let active = use.kettuOrigins.sorted { lhs, rhs in
      switch (times[lhs], times[rhs]) {
      case let (x?, y?) where x != y: return x < y
      case (_?, nil): return true
      case (nil, _?): return false
      default: return lhs < rhs
      }
    }
    if let firstActive = active.first { return firstActive }
    let listed = regions.snapshot.regions.map(\.origin)
    return listed.min { lhs, rhs in
      switch (times[lhs], times[rhs]) {
      case let (x?, y?): return x < y
      case (_?, nil): return true
      default: return false
      }
    }
  }

  /// One computer's live route summary row, linking to its detail page for per-host preferences.
  private func computerRouteRow(_ host: HostModel) -> some View {
    let summary = hostRouteSummary(host)
    return NavigationLink(value: AppRoute.host(host.id)) {
      HStack(spacing: 12) {
        MarkTile(size: .small) { HostIcon(host.info, size: 16, relativeTo: .callout) }
          .opacity(host.signal == .offline ? 0.5 : 1)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: host.displayName)
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .truncationMode(.middle)
          Text(verbatim: summary.detail)
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        Pill(summary.pillText, tone: summary.pillTone)
      }
      .padding(.vertical, 1)
    }
    .accessibilityElement(children: .combine)
  }

  private func hostRouteSummary(_ host: HostModel) -> (detail: String, pillText: Text, pillTone: Tone) {
    let officialPaused =
      app.account.isSignedIn && !app.account.relayOn && host.usesKettuRelay && host.ownRelayEndpoints.isEmpty
    switch host.state {
    case .connected:
      let active = host.activeRouteInfo
      switch active.kind {
      case .direct:
        return (String(localized: "Local network"), Text("Local network"), .ok)
      case .ownRelay(let origin, let label, _):
        let detail =
          active.isFailover
          ? String(localized: "Backup · \(label)")
          : String(localized: "Own relay · \(label)")
        if let rtt = regions.ownRoundTrip(origin) {
          return (detail, Text(verbatim: rtt), active.isFailover ? .warn : .blue)
        }
        return (detail, Text("Own relay"), active.isFailover ? .warn : .blue)
      case .officialRelay(let origin, let region, let regionNames):
        let label = regions.regionLabel(origin, main: main, fallbackRegion: region, fallbackNames: regionNames)
        let base = label.map { String(localized: "Official relay · \($0)") } ?? String(localized: "Official relay")
        let detail = active.isFailover ? String(localized: "Backup · \(base)") : base
        if let rtt = regions.roundTrip(origin) {
          let tone: Tone = active.isFailover ? .warn : ((regions.roundTripMs(origin) ?? Int.max) < 80 ? .ok : .fox)
          return (detail, Text(verbatim: rtt), tone)
        }
        return (detail, Text("Pro"), active.isFailover ? .warn : .fox)
      case .communityRelay(let origin, let region, let regionNames):
        let label = regions.regionLabel(origin, main: main, fallbackRegion: region, fallbackNames: regionNames)
        let base = label.map { String(localized: "Community pool · \($0)") } ?? String(localized: "Community pool")
        let detail = active.isFailover ? String(localized: "Backup · \(base)") : base
        if let rtt = regions.roundTrip(origin) {
          let tone: Tone = active.isFailover ? .warn : ((regions.roundTripMs(origin) ?? Int.max) < 80 ? .ok : .neutral)
          return (detail, Text(verbatim: rtt), tone)
        }
        return (detail, Text("Community"), active.isFailover ? .warn : .neutral)
      case .mainRelay(let origin):
        let base = String(localized: "Main relay")
        let detail = active.isFailover ? String(localized: "Backup · \(base)") : base
        if let rtt = regions.roundTrip(origin) {
          return (detail, Text(verbatim: rtt), active.isFailover ? .warn : .neutral)
        }
        return (detail, Text("Main"), active.isFailover ? .warn : .neutral)
      case .disconnected:
        return (String(localized: "Online"), Text("Online"), .ok)
      }
    case .connecting, .reconnecting:
      return (host.statusLabel, Text("Connecting"), .blue)
    default:
      if officialPaused {
        return (String(localized: "Official relay off (direct only)"), Text("Paused"), .neutral)
      }
      return (host.notice ?? String(localized: "Offline"), Text("Offline"), .neutral)
    }
  }

  /// One column of what the relay sees (`.sees`).
  private func sees(_ title: Text, _ icon: ImageResource, _ items: [Text]) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Image(icon: icon).font(Typography.icon(15)).foregroundStyle(Palette.iconInk)
        title.fontWeight(.semibold).foregroundStyle(Palette.ink)
      }
      .padding(.bottom, 3)
      ForEach(Array(items.enumerated()), id: \.offset) { _, item in
        item.foregroundStyle(Palette.ink2)
      }
    }
    .font(Typography.scaled(13.5, relativeTo: .footnote))
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, 12)
    .padding(.horizontal, 14)
    .padding(.bottom, 13)
    .accessibilityElement(children: .combine)
  }
}

/// Pure-official relay region picker sheet: strictly lists "Automatic" and localized official
/// Kettu relay regions with round-trip latencies and speed testing; never mixes in own relays or
/// displays raw official hostnames/IPs.
private struct OfficialRelayRegionSheet: View {
  let use: RelayUse
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var measuring = false

  private var main: String { app.account.services.relay }
  private var regions: RelayRegionStatus { app.account.regionStatus }

  private var currentSelection: RelayPreference {
    switch app.account.preferredRelay {
    case .automatic, .own: .automatic
    case .official: app.account.preferredRelay
    }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          automaticRow(isSelected: currentSelection == .automatic)
        } footer: {
          FormFootnoteMark {
            Text(
              "Only localized Tutti cloud regions are shown here. Self-hosted relays are configured per computer or under self-hosted discovery."
            )
          }
        }

        let grouped = groupedRegionOrigins()
        if !grouped.official.isEmpty {
          Section {
            ForEach(grouped.official, id: \.self) { origin in
              let regionId = regions.regionId(for: origin, main: main)
              officialRegionRow(
                origin: origin,
                regionId: regionId,
                inUse: use.kettuOrigins.contains(origin),
                isSelected: regionId.map { currentSelection == .official(id: $0) } ?? false,
                locked: !app.account.hasOfficialRelayEntitlement)
            }
          } header: {
            HStack(spacing: 6) {
              Text("Official Relay")
              Pill("Pro", tone: .fox)
            }
          } footer: {
            FormFootnoteMark {
              if !app.account.hasOfficialRelayEntitlement {
                Text("Requires Tutti Pro. Supports Remote Desktop video streaming.")
              } else {
                Text("Dedicated low-latency nodes that also support Remote Desktop.")
              }
            }
          }
        }

        if !grouped.community.isEmpty {
          Section {
            ForEach(grouped.community, id: \.self) { origin in
              let regionId = regions.regionId(for: origin, main: main)
              officialRegionRow(
                origin: origin,
                regionId: regionId,
                inUse: use.kettuOrigins.contains(origin),
                isSelected: regionId.map { currentSelection == .official(id: $0) } ?? false,
                locked: false)
            }
          } header: {
            HStack(spacing: 6) {
              Text("Community Sponsored Pool")
              Pill("Free", tone: .ok)
            }
          }
        }
      }
      .formPage(Text("Cloud relay regions"), density: .compact)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            guard !measuring else { return }
            measuring = true
            Task {
              await app.refreshRelaySpeeds()
              measuring = false
            }
          } label: {
            HStack(spacing: 6) {
              if measuring {
                DotMatrix(phase: .fetch, size: 13, tint: Palette.primaryInk)
                Text("Testing…")
              } else {
                Image(icon: .refresh).font(Typography.icon(15))
                Text("Test speeds")
              }
            }
            .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.primaryInk)
          }
          .disabled(measuring)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
    .kettuSheet(desk: true)
  }

  private func automaticRow(isSelected: Bool) -> some View {
    Button {
      app.setPreferredRelay(.automatic)
    } label: {
      HStack(spacing: 12) {
        radioIcon(selected: isSelected)
        VStack(alignment: .leading, spacing: 1) {
          Text("Automatic").foregroundStyle(Palette.ink)
          Text("Picks the fastest official region")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        Spacer(minLength: 8)
        Pill("Recommended", tone: .blue)
      }
      .contentShape(Rectangle())
    }
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private func officialRegionRow(
    origin: String, regionId: String?, inUse: Bool, isSelected: Bool, locked: Bool
  ) -> some View {
    let rttText = regions.roundTrip(origin)
    let rttMs = regions.roundTripMs(origin)
    let fallback = RelayRegionStatus.reachFallback(for: origin, in: app.hosts)
    let label = regions.name(origin, main: main, fallbackRegion: fallback.region, fallbackNames: fallback.names)
    return Button {
      guard let regionId, !locked else { return }
      app.setPreferredRelay(.official(id: regionId))
    } label: {
      HStack(spacing: 12) {
        if locked {
          Image(icon: .lock)
            .font(Typography.icon(15))
            .foregroundStyle(Palette.ink3)
            .frame(width: 22)
        } else {
          radioIcon(selected: isSelected)
        }
        HStack(spacing: 7) {
          Text(verbatim: label)
            .foregroundStyle(locked ? Palette.ink3 : Palette.ink)
            .lineLimit(1)
          if inUse {
            ConnectionMark(signal: .online, size: 7)
          }
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        Spacer(minLength: 8)
        if let rttText {
          Pill(Text(verbatim: rttText), tone: (rttMs ?? Int.max) < 80 ? .ok : .neutral)
        } else if inUse {
          Pill("In use", tone: .ok)
        }
      }
      .contentShape(Rectangle())
    }
    .disabled(regionId == nil || locked)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private func radioIcon(selected: Bool) -> some View {
    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
      .font(Typography.icon(18, selected ? .semibold : .regular))
      .foregroundStyle(selected ? Palette.control : Palette.ink3)
      .frame(width: 22)
  }

  /// Active cloud regions split into Official Relay (Pro) and Community Sponsored Pool, ordered by latency.
  private func groupedRegionOrigins() -> (official: [String], community: [String]) {
    let listed = regions.snapshot.regions.map(\.origin)
    let all = (listed.isEmpty ? [main] : listed) + use.kettuOrigins.filter { !listed.contains($0) }.sorted()
    let times = regions.snapshot.roundTrips
    let sorted = all.enumerated().sorted { a, b in
      let used = (use.kettuOrigins.contains(a.element), use.kettuOrigins.contains(b.element))
      if used.0 != used.1 { return used.0 }
      switch (times[a.element], times[b.element]) {
      case let (x?, y?) where x != y: return x < y
      case (.some, nil): return true
      case (nil, .some): return false
      default: return a.offset < b.offset
      }
    }.map(\.element)

    let groupsByOrigin = regions.snapshot.groupsByOrigin
    let official = sorted.filter { groupsByOrigin[$0] == .official }
    let community = sorted.filter { groupsByOrigin[$0] != .official }
    return (official, community)
  }
}

extension RelayUse {
  var title: String {
    switch summary {
    case .signedOut: String(localized: "Needs an account")
    case .off: String(localized: "Off")
    case .kettu, .own, .both: String(localized: "Connected")
    case .unreachable: String(localized: "Can't reach the relay")
    case .standby: String(localized: "Not in use")
    }
  }
}

/// 连接设置页的自建中继免账号发现配置与管理区块（拆分为独立子视图以保持视图层级扁平）。
private struct SelfHostedRelayDiscoverySection: View {
  @Environment(AppModel.self) private var app
  let onRemove: () -> Void

  var body: some View {
    let saved = app.ownRelayDiscoveries
    Section {
      if !saved.isEmpty {
        ForEach(saved) { summary in
          NavigationLink(value: AppRoute.ownRelayDiscovery) {
            TwoLineLabel(
              title: Text(verbatim: summary.displayName),
              note: Text(verbatim: detailLine(for: summary)),
              icon: .relay
            )
          }
        }
        NavigationLink(value: AppRoute.ownRelayDiscovery) {
          Label("Manage self-hosted relays", image: .settings)
            .foregroundStyle(Palette.primaryInk)
        }
        .labelStyle(TintedLabelStyle())
        Button(role: .destructive, action: onRemove) {
          Label(
            saved.count > 1 ? "Remove all saved relays" : "Remove saved relay",
            image: .trash
          )
          .foregroundStyle(Palette.dangerStrong)
        }
      } else {
        NavigationLink(value: AppRoute.ownRelayDiscovery) {
          HStack(spacing: 10) {
            TwoLineLabel(
              title: Text("Self-hosted relay discovery"),
              note: Text("Find computers on your own relays without a Tutti account"),
              icon: .relay
            )
            Spacer(minLength: 8)
            Text("Configure")
              .font(Typography.scaled(14, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
              .fixedSize()
          }
        }
      }
    } header: {
      if saved.isEmpty {
        Text("Self-hosted relay discovery")
      } else {
        CountedHeader(title: Text("Self-hosted relay discovery"), count: saved.count)
      }
    } footer: {
      FormFootnoteMark {
        Text(
          "Save up to 8 self-hosted relays in this device's Keychain. Each access key is stored separately and never sent to Tutti's servers."
        )
      }
    }
  }

  /// Combines hostname (when aliased), masked key suffix, and certificate pin status.
  private func detailLine(for summary: OwnRelayDiscoverySummary) -> String {
    var parts: [String] = []
    if let alias = summary.alias, !alias.isEmpty {
      parts.append(summary.name)
    }
    parts.append(summary.maskedKey)
    if summary.isPinned {
      parts.append(String(localized: "Pinned certificate"))
    }
    return parts.joined(separator: " · ")
  }
}
