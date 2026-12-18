import KettuKit
import SwiftUI

/// Multi-relay self-hosted discovery and management page: stores 0–8 self-hosted relay links
/// in Keychain (each access key isolated in its own Keychain item), queries each relay
/// independently, deduplicates discovered computers by relay ID, and supports single or batch
/// 6-digit code pairing without a Kettu account.
struct OwnRelayDiscoveryView: View {
  private enum EditorTarget: Identifiable {
    case add
    case edit(OwnRelayDiscoverySummary)

    var id: String {
      switch self {
      case .add: "add"
      case .edit(let summary): summary.id
      }
    }
  }

  @Environment(AppModel.self) private var app
  @State private var editor: EditorTarget?
  @State private var multiResult: MultiOwnRelayHosts?
  @State private var loading = false
  @State private var pairing: AccountHost?
  @State private var group: GroupPairingModel?
  @State private var notAdded: AccountPairingAlert?
  @State private var removingSummary: OwnRelayDiscoverySummary?

  private var savedRelays: [OwnRelayDiscoverySummary] {
    app.ownRelayDiscoveries
  }

  /// Maps deduplicated discovered hosts against local paired hosts (connectable first).
  private var computers: [AccountComputer] {
    guard let multiResult else { return [] }
    let activeKnown = app.knownHosts.hosts.filter { !$0.wasRemoved }
    let rows = multiResult.hosts.map { host -> AccountComputer in
      if let known = activeKnown.first(where: { $0.publicKey == host.publicKey }) {
        return AccountComputer(
          id: host.relayId, name: host.name, platform: host.platform, client: nil, state: .added(hostId: known.id))
      }
      return AccountComputer(
        id: host.relayId, name: host.name, platform: host.platform, client: nil, state: .connect(host))
    }
    return rows.enumerated().sorted { lhs, rhs in
      let lConnect = lhs.element.host != nil
      let rConnect = rhs.element.host != nil
      if lConnect != rConnect { return lConnect }
      return lhs.offset < rhs.offset
    }.map(\.element)
  }

  private var connectable: [AccountHost] {
    computers.compactMap(\.host)
  }

  private var refreshKey: String {
    "\(app.ownRelayDiscoveryRevision):\(app.hosts.count)"
  }

  var body: some View {
    Form {
      if savedRelays.isEmpty {
        OwnRelayDiscoveryConfigForm(
          existing: nil,
          onSaved: {
            Task { await loadHosts() }
          },
          onCancel: nil
        )
      } else {
        savedRelaysSection
        OwnRelayDiscoveryHostListSection(
          summaries: savedRelays,
          result: multiResult?.summary,
          computers: computers,
          connectable: connectable,
          loading: loading,
          waits: waits,
          onRefresh: { Task { await loadHosts() } },
          onUpdateKey: {
            if let bad = savedRelays.first(where: { multiResult?.perRelay[$0.url] == .keyRefused })
              ?? savedRelays.first
            {
              editor = .edit(bad)
            }
          },
          onConnect: { pairing = $0 },
          onConnectAll: { group = GroupPairingModel(hosts: $0, app: app) },
          onAnswer: { app.pairingRequests.bringForward($0) }
        )
      }
    }
    .formPage(Text("Find on your own relay"), density: .compact)
    .refreshable {
      if !savedRelays.isEmpty {
        await loadHosts()
      }
    }
    .task(id: refreshKey) {
      if !savedRelays.isEmpty {
        await loadHosts()
      } else {
        multiResult = nil
      }
    }
    .sheet(item: $editor) { target in
      NavigationStack {
        Form {
          OwnRelayDiscoveryConfigForm(
            existing: {
              if case .edit(let summary) = target { return summary }
              return nil
            }(),
            onSaved: {
              editor = nil
              Task { await loadHosts() }
            },
            onCancel: { editor = nil }
          )
        }
        .formPage(
          target.id == "add" ? Text("Add self-hosted relay") : Text("Edit self-hosted relay"),
          density: .compact
        )
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button(role: .cancel) {
              editor = nil
            } label: {
              Image(icon: .close)
            }
            .accessibilityLabel(Text("Cancel"))
          }
        }
      }
    }
    .sheet(item: $pairing, onDismiss: { Task { await loadHosts() } }) { host in
      AccountPairSheet(host: host) { failure in
        if let failure {
          notAdded = AccountPairingAlert(name: host.name, failure: failure, ownRelayOrigin: host.ownRelayOrigin)
        }
      }
      .presentationDetents([.height(420), .large])
      .presentationDragIndicator(.visible)
      .presentationBackground(Palette.card)
    }
    .sheet(item: $group, onDismiss: { Task { await loadHosts() } }) { model in
      GroupPairSheet(model: model)
    }
    .accountPairingAlert($notAdded) { alert in
      Task {
        await loadHosts()
        pairing = connectable.first { $0.name == alert.name }
      }
    }
    .confirmationDialog(
      Text("Remove \(removingSummary?.displayName ?? String(localized: "saved relay"))?"),
      isPresented: Binding(
        get: { removingSummary != nil },
        set: { if !$0 { removingSummary = nil } }
      ),
      titleVisibility: .visible
    ) {
      if let target = removingSummary {
        Button("Remove saved relay", role: .destructive) {
          app.removeOwnRelayDiscovery(id: target.id)
          removingSummary = nil
          Task { await loadHosts() }
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The access key will be removed from this device's Keychain. Paired computers stay on this device.")
    }
  }

  @ViewBuilder private var savedRelaysSection: some View {
    Section {
      ForEach(savedRelays) { summary in
        savedRelayRow(summary)
      }
      Button {
        editor = .add
      } label: {
        HStack {
          Label("Add self-hosted relay…", image: .plus)
            .foregroundStyle(savedRelays.count < OwnRelayDiscoveryStore.maxEntries ? Palette.primaryInk : Palette.ink3)
            .fontWeight(.medium)
          Spacer()
          Text(verbatim: "\(savedRelays.count)/\(OwnRelayDiscoveryStore.maxEntries)")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
      }
      .labelStyle(TintedLabelStyle())
      .disabled(savedRelays.count >= OwnRelayDiscoveryStore.maxEntries)
    } header: {
      CountedHeader(title: Text("Saved self-hosted relays"), count: savedRelays.count)
    } footer: {
      FormFootnoteMark {
        Text("Each access key is isolated in this device's Keychain and sent only to its own relay.")
      }
    }
  }

  private func savedRelayRow(_ summary: OwnRelayDiscoverySummary) -> some View {
    HStack(spacing: 12) {
      MarkTile(size: .small) { Image(icon: .relay).font(Typography.icon(17)).foregroundStyle(Palette.iconInk) }
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(verbatim: summary.displayName)
            .font(Typography.scaled(16, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          if let badge = perRelayStatusBadge(for: summary.url) {
            Pill(badge.text, tone: badge.tone)
          }
        }
        HStack(spacing: 6) {
          if let alias = summary.alias, !alias.isEmpty {
            Text(verbatim: summary.name)
              .font(Typography.mono(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
          Text(verbatim: summary.maskedKey)
            .font(Typography.mono(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
          if summary.isPinned {
            Pill("Cert pinned", tone: .blue)
          }
        }
      }
      Spacer(minLength: 4)
      Menu {
        Button {
          editor = .edit(summary)
        } label: {
          Label("Edit relay or key…", image: .key)
        }
        Divider()
        Button(role: .destructive) {
          removingSummary = summary
        } label: {
          Label("Remove saved relay", image: .trash)
        }
      } label: {
        Image(icon: .more)
          .font(Typography.icon(16))
          .foregroundStyle(Palette.ink3)
          .frame(width: 28, height: 28)
      }
      .accessibilityLabel(Text("More options"))
    }
    .padding(.vertical, 2)
  }

  private func perRelayStatusBadge(for url: String) -> (text: Text, tone: Tone)? {
    guard let outcome = multiResult?.perRelay[url] else { return nil }
    switch outcome {
    case .listed(let hosts):
      return (Text("\(hosts.count) online"), hosts.isEmpty ? .neutral : .ok)
    case .keyRefused:
      return (Text("Key refused"), .bad)
    case .unsupported:
      return (Text("Update relay"), .warn)
    case .unreachable:
      return (Text("Unreachable"), .warn)
    }
  }

  private func waits(_ computer: AccountComputer) -> Bool {
    if case .added(let id) = computer.state { app.pairingRequests.waits(on: id) } else { false }
  }

  private func loadHosts() async {
    guard !savedRelays.isEmpty else {
      multiResult = nil
      return
    }
    loading = true
    defer { loading = false }
    multiResult = await app.multiOwnRelayHosts(includePaired: true)
  }
}

/// Aggregated online computers discovered across all saved self-hosted relays (deduplicated by relay ID).
private struct OwnRelayDiscoveryHostListSection: View {
  let summaries: [OwnRelayDiscoverySummary]
  let result: OwnRelayHosts?
  let computers: [AccountComputer]
  let connectable: [AccountHost]
  let loading: Bool
  let waits: (AccountComputer) -> Bool
  let onRefresh: () -> Void
  let onUpdateKey: () -> Void
  let onConnect: (AccountHost) -> Void
  let onConnectAll: ([AccountHost]) -> Void
  let onAnswer: (String) -> Void

  private var relayTargetName: String {
    if summaries.count == 1, let only = summaries.first {
      return only.displayName
    }
    return String(localized: "your saved relays")
  }

  var body: some View {
    Section {
      switch result {
      case .listed:
        ForEach(computers) { computer in
          AccountComputerRow(
            computer: computer,
            waiting: waits(computer),
            connect: { if let host = computer.host { onConnect(host) } },
            answer: { if case .added(let id) = computer.state { onAnswer(id) } }
          )
        }
        if computers.isEmpty {
          Text("No discoverable computers are online on \(relayTargetName) right now.")
            .foregroundStyle(Palette.ink3)
        }
        if connectable.count >= 2 {
          Button {
            onConnectAll(connectable)
          } label: {
            Label("Connect all \(connectable.count) with one code", image: .link)
          }
          .labelStyle(TintedLabelStyle())
          .fontWeight(.medium)
        }

      case .keyRefused:
        VStack(alignment: .leading, spacing: 10) {
          Banner(tone: .bad, icon: .alert) {
            Text("The relay refused this access key. It may be wrong or reset on the relay server.")
          }
          Button("Update key", action: onUpdateKey)
            .buttonStyle(.secondary(.regular, fill: true))
        }
        .formBareRow()

      case .unsupported:
        Banner(tone: .warn, icon: .alert) {
          Text("This self-hosted relay doesn't support discovery yet. Update kettu-relay to the latest version.")
        }
        .formBareRow()

      case .unreachable:
        VStack(alignment: .leading, spacing: 10) {
          Banner(tone: .warn, icon: .alert) {
            Text("Couldn't reach \(relayTargetName). Check the relay address, certificate, and network connection.")
          }
          Button("Try again", action: onRefresh)
            .buttonStyle(.secondary(.regular, fill: true))
        }
        .formBareRow()

      case nil:
        HStack(spacing: 10) {
          DotMatrix(phase: .fetch, size: 14, tint: Palette.ink3)
          Text("Looking for computers…").foregroundStyle(Palette.ink3)
        }
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
      }
    } header: {
      HStack {
        CountedHeader(
          title: Text(summaries.count > 1 ? "Computers on your relays" : "Computers on this relay"),
          count: computers.count)
        Spacer()
        Button(action: onRefresh) {
          HStack(spacing: 5) {
            if loading {
              DotMatrix(phase: .fetch, size: 12, tint: Palette.ink3)
            } else {
              Image(icon: .refresh).font(Typography.icon(14))
            }
            Text("Refresh")
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
        }
        .buttonStyle(.plain)
        .disabled(loading)
        .accessibilityLabel("Refresh")
      }
    } footer: {
      FormFootnoteMark {
        Text(
          "Connecting shows a 6-digit code on both devices. Confirm it on that computer or on another paired device."
        )
      }
    }
  }
}

/// Self-hosted relay discovery add/edit form supporting optional alias, paste auto-split,
/// certificate SPKI pin badge, local validation, and isolated Keychain storage.
private struct OwnRelayDiscoveryConfigForm: View {
  private enum Field: Hashable { case alias, address, key }

  let existing: OwnRelayDiscoverySummary?
  let onSaved: () -> Void
  let onCancel: (() -> Void)?

  @Environment(AppModel.self) private var app
  @State private var alias = ""
  @State private var address = ""
  @State private var key = ""
  @State private var pin: String?
  @State private var pinFor = ""
  @State private var showsKey = false
  @State private var errorMessage: String?
  @State private var initialized = false
  @FocusState private var focused: Field?

  private var ready: Bool {
    guard let link = OwnRelay.parse(address), OwnRelay.problem(link.url) == nil else { return false }
    let trimmedAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedAlias.isEmpty && Relay.normalizedOwnRelayName(trimmedAlias) == nil { return false }
    let resolvedKey = key.isEmpty ? link.key : key
    if existing != nil && resolvedKey == nil { return true }
    return resolvedKey.map(OwnRelay.isAccessKey) ?? false
  }

  private var activePin: String? {
    guard let origin = Relay.origin(of: address) else { return nil }
    return pinFor == origin ? pin : nil
  }

  var body: some View {
    Section {
      TextField(text: $alias, prompt: Text("e.g. Home NAS, Office VPS")) {
        Text("Display name")
      }
      .focused($focused, equals: .alias)
      .onChange(of: alias) { _, _ in errorMessage = nil }
    } header: {
      Text("Display name (optional)")
    }

    Section {
      TextField(text: $address, prompt: Text(verbatim: "https://relay.example.com#key=krk_…")) {
        Text("Address, or the link the relay printed")
      }
      .font(Typography.mono(15))
      .keyboardType(.URL)
      .textContentType(.URL)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .focused($focused, equals: .address)
      .onChange(of: address) { old, text in
        errorMessage = nil
        if text.contains("#") || text.count > old.count + 1 { split(text) }
      }

      Button {
        pasteFromClipboard()
      } label: {
        Label("Paste relay link", image: .link)
      }
      .labelStyle(TintedLabelStyle())

      if activePin != nil {
        LabeledContent {
          Pill("Cert pinned", tone: .blue)
        } label: {
          Text("Certificate")
        }
      }
    } header: {
      Text("Address, or the link the relay printed")
    } footer: {
      FormFootnoteMark {
        Text(
          "Paste the full link printed by kettu-relay to fill the address, access key, and certificate pin automatically."
        )
      }
    }

    Section {
      HStack {
        Group {
          if showsKey {
            TextField(text: $key, prompt: keyPrompt) { Text("Access key") }
          } else {
            SecureField(text: $key, prompt: keyPrompt) { Text("Access key") }
          }
        }
        .font(Typography.mono(15))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .focused($focused, equals: .key)
        .onChange(of: key) { _, _ in errorMessage = nil }

        Button {
          showsKey.toggle()
        } label: {
          Image(icon: showsKey ? .eyeOff : .eye).foregroundStyle(Palette.ink3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsKey ? Text("Hide the key") : Text("Show the key"))
      }
    } header: {
      Text("Access key")
    } footer: {
      FormFootnoteMark {
        if let errorMessage {
          HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(icon: .alert).font(Typography.icon(13)).foregroundStyle(Palette.dangerStrong)
            Text(verbatim: errorMessage).foregroundStyle(Palette.dangerStrong)
          }
          .font(Typography.facts)
        }
        Text(
          "Saved securely in this device's Keychain so you can find computers on your relay without a Tutti account."
        )
      }
    }

    Section {
      VStack(spacing: 10) {
        Button {
          save()
        } label: {
          Text(existing == nil ? "Save & find computers" : "Save changes").frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(!ready)

        if let onCancel {
          Button("Cancel", action: onCancel)
            .buttonStyle(.secondary(.large, fill: true))
        }
      }
      .onAppear {
        guard !initialized else { return }
        initialized = true
        if let existing {
          alias = existing.alias ?? ""
          address = existing.url
          pin = existing.pin
          pinFor = existing.url
          focused = .key
        } else {
          focused = .address
        }
      }
      .formBareRow()
    }
  }

  private var keyPrompt: Text {
    existing != nil ? Text("Leave blank to keep saved key") : Text(verbatim: "krk_…")
  }

  private func split(_ text: String) {
    guard let link = OwnRelay.parse(text), link.key != nil || link.pin != nil else { return }
    address = link.url
    if let parsedKey = link.key { key = parsedKey }
    pin = link.pin
    pinFor = link.url
  }

  private func pasteFromClipboard() {
    errorMessage = nil
    guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
      errorMessage = String(localized: "Nothing to paste from the clipboard.")
      return
    }
    guard let link = OwnRelay.parse(text) else {
      errorMessage = String(localized: "Not a relay address. Use https:// and the relay's name or IP address.")
      return
    }
    address = link.url
    if let parsedKey = link.key { key = parsedKey }
    pin = link.pin
    pinFor = link.url
  }

  private func save() {
    errorMessage = nil
    guard let parsed = OwnRelay.parse(address) else {
      errorMessage = String(localized: "Not a relay address. Use https:// and the relay's name or IP address.")
      return
    }
    if let problem = OwnRelay.problem(parsed.url) {
      errorMessage = Self.addressProblemMessage(problem)
      return
    }
    let trimmedAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedAlias: String? = trimmedAlias.isEmpty ? nil : Relay.normalizedOwnRelayName(trimmedAlias)
    if !trimmedAlias.isEmpty && normalizedAlias == nil {
      errorMessage = String(localized: "Display name must be 1–64 characters with no control characters.")
      return
    }
    let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedKey: String? = trimmedKey.isEmpty ? parsed.key : trimmedKey
    if existing == nil {
      guard let resolvedKey, OwnRelay.isAccessKey(resolvedKey) else {
        errorMessage = String(localized: "Enter the access key the relay printed.")
        return
      }
    } else if let resolvedKey, !OwnRelay.isAccessKey(resolvedKey) {
      errorMessage = String(localized: "Enter the access key the relay printed.")
      return
    }
    let resolvedPin = parsed.pin ?? (pinFor == parsed.url ? pin : nil)
    let link = OwnRelay.Link(url: parsed.url, key: resolvedKey, pin: resolvedPin)
    do {
      if let existing {
        try app.updateOwnRelayDiscovery(id: existing.id, link: link, alias: .some(normalizedAlias))
      } else {
        try app.addOwnRelayDiscovery(link, alias: normalizedAlias)
      }
      key = ""
      onSaved()
    } catch let error as OwnRelayDiscoveryStore.SaveError {
      errorMessage = Self.saveErrorMessage(error)
    } catch {
      errorMessage = String(localized: "Couldn't save the access key in this device's Keychain.")
    }
  }

  private static func addressProblemMessage(_ problem: OwnRelay.AddressProblem) -> String {
    switch problem {
    case .address:
      String(localized: "Not a relay address. Use https:// and the relay's name or IP address.")
    case .kettu:
      String(localized: "That's the Tutti relay. Sign in to use official Tutti relay discovery instead.")
    case .http:
      String(localized: "Use https. Plain http works only for a loopback relay address.")
    }
  }

  private static func saveErrorMessage(_ error: OwnRelayDiscoveryStore.SaveError) -> String {
    switch error {
    case .invalidAddress(let problem): addressProblemMessage(problem)
    case .invalidKey: String(localized: "Enter the access key the relay printed.")
    case .invalidPin: String(localized: "Invalid certificate pin. Paste the full link the relay printed.")
    case .duplicate: String(localized: "This self-hosted relay is already saved on this device.")
    case .limitReached: String(localized: "You can save up to 8 self-hosted relays on this device.")
    case .notFound: String(localized: "This saved relay no longer exists.")
    case .invalidName: String(localized: "Display name must be 1–64 characters with no control characters.")
    }
  }
}

/// Home (`HostsView`) discovery section aggregating online unpaired computers across all saved
/// self-hosted relays without requiring a Kettu account.
struct OwnRelayHomeDiscoverySection: View {
  let summaries: [OwnRelayDiscoverySummary]
  let result: OwnRelayHosts?
  let loading: Bool
  let onRefresh: () -> Void
  let onManage: () -> Void
  let onConnect: (AccountHost) -> Void
  let onConnectAll: ([AccountHost]) -> Void

  private var hosts: [AccountHost] {
    if case .listed(let listed) = result { listed } else { [] }
  }

  private var headerTitle: Text {
    if summaries.count == 1, let only = summaries.first {
      return Text("On \(only.displayName)")
    }
    return Text("On your self-hosted relays")
  }

  private var targetName: String {
    if summaries.count == 1, let only = summaries.first {
      return only.displayName
    }
    return String(localized: "your saved relays")
  }

  var body: some View {
    Section {
      switch result {
      case .listed:
        ForEach(hosts) { host in
          AccountComputerRow(
            computer: AccountComputer(
              id: host.relayId, name: host.name, platform: host.platform, client: nil, state: .connect(host)),
            waiting: false,
            connect: { onConnect(host) },
            answer: {}
          )
        }
        if hosts.isEmpty {
          Text("No unpaired computers online on \(targetName) right now.")
            .foregroundStyle(Palette.ink3)
        }
        if hosts.count >= 2 {
          Button {
            onConnectAll(hosts)
          } label: {
            Label("Connect all \(hosts.count) with one code", image: .link)
          }
          .labelStyle(TintedLabelStyle())
          .fontWeight(.medium)
        }

      case .keyRefused:
        HStack(spacing: 10) {
          Text("The relay refused this access key.").foregroundStyle(Palette.dangerStrong)
          Spacer()
          Button("Update key", action: onManage)
            .buttonStyle(.secondary(.small))
        }

      case .unsupported:
        Text("This self-hosted relay doesn't support discovery yet. Update kettu-relay.")
          .foregroundStyle(Palette.ink3)

      case .unreachable:
        HStack(spacing: 10) {
          Text("Couldn't reach \(targetName).").foregroundStyle(Palette.ink3)
          Spacer()
          Button("Try again", action: onRefresh).buttonStyle(.secondary(.small))
        }

      case nil:
        HStack(spacing: 10) {
          DotMatrix(phase: .fetch, size: 14, tint: Palette.ink3)
          Text("Looking for computers…").foregroundStyle(Palette.ink3)
        }
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
      }
    } header: {
      HStack {
        CountedHeader(title: headerTitle, count: hosts.count)
        Spacer()
        Button(action: onRefresh) {
          HStack(spacing: 5) {
            if loading {
              DotMatrix(phase: .fetch, size: 12, tint: Palette.ink3)
            } else {
              Image(icon: .refresh).font(Typography.icon(14))
            }
            Text("Refresh")
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
        }
        .buttonStyle(.plain)
        .disabled(loading)
        .accessibilityLabel("Refresh")
      }
    } footer: {
      FormFootnoteMark {
        Text(
          "Connecting shows a 6-digit code on both devices. Confirm it on that computer or on another paired device."
        )
      }
    }
  }
}
