import KettuKit
import SwiftUI

/// What one computer keeps in step with the user's others: whether it does, what waits for an
/// answer there, what always goes and what may, and the key that seals it. The computer itself
/// settles two versions, new commands and key requests, so this page shows them and says where.
struct HostSyncPage: View {
  let host: HostModel
  @State private var busy = false
  @State private var opened: Opened?
  @State private var error: String?

  private enum Opened: Identifiable {
    case versions(HostSyncConflict)
    case commands([HostSyncPendingApproval])

    var id: String {
      switch self {
      case .versions(let conflict): conflict.id
      case .commands: "commands"
      }
    }
  }

  private var admin: HostAdminModel { host.admin }

  private static let optional: [(key: String, title: LocalizedStringResource, icon: ImageResource)] = [
    ("botPersonas", "Bots", .bot), ("routines", "Routines", .routines),
    ("modelProviders", "Model providers", .plug), ("sshBookmarks", "SSH servers", .server),
  ]

  var body: some View {
    Form {
      if let state = admin.syncState {
        if state.keyInitialized {
          power(state)
          waiting(state)
          always(state)
          also(state)
          key(state)
        } else {
          noKey(state)
        }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Cloud sync"), computer: host)
    .toolbar {
      if let state = admin.syncState, state.keyInitialized, state.enabled {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            run { try await admin.syncNow() }
          } label: {
            if busy || state.status == "syncing" {
              ProgressView().controlSize(.small)
            } else {
              Image(icon: .refresh)
            }
          }
          .disabled(busy || state.status == "syncing" || !host.state.isConnected)
          .accessibilityLabel("Sync now")
        }
      }
    }
    .refreshable { await admin.refreshSync() }
    .task { await admin.refreshSync() }
    .drawer(item: $opened) { opened in
      switch opened {
      case .versions(let conflict): SyncVersionsDrawer(host: host, conflict: conflict)
      case .commands(let items): SyncCommandsDrawer(host: host, items: items)
      }
    }
    .failureAlert($error)
  }

  private func power(_ state: HostConfigSyncState) -> some View {
    Section {
      SettingRow(
        title: Text("Sync this computer"), note: Text(verbatim: summary(state)), on: state.enabled,
        editable: host.isMine && !busy
      ) { on in
        run { try await admin.setSyncEnabled(on) }
      }
    }
  }

  // MARK: Waiting

  @ViewBuilder private func waiting(_ state: HostConfigSyncState) -> some View {
    if !state.conflicts.isEmpty {
      Section {
        ForEach(state.conflicts) { conflict in
          Button {
            opened = .versions(conflict)
          } label: {
            ChevronRow {
              TwoLineLabel(
                title: Text(verbatim: conflict.title), note: Text("Changed on both computers"),
                icon: SyncDomain.icon(conflict.domain))
            }
          }
          .buttonStyle(.plain)
        }
      } header: {
        waitingHeader(Text("Two versions"), state.conflicts.count)
      }
    }
    let commands = state.activePendingApprovals
    if !commands.isEmpty || state.activeHandoff != nil {
      Section {
        if !commands.isEmpty {
          Button {
            opened = .commands(commands)
          } label: {
            ChevronRow {
              TwoLineLabel(
                title: Text("^[\(commands.count) new command](inflect: true) from another computer"),
                note: Text("Off until you allow them on \(host.displayName)"), icon: .shield)
            }
          }
          .buttonStyle(.plain)
        }
        if let handoff = state.activeHandoff {
          LabeledContent {
            Text(verbatim: handoff.sasCode).font(Typography.mono(17, relativeTo: .body, weight: .medium))
              .foregroundStyle(Palette.ink)
          } label: {
            TwoLineLabel(
              title: Text("\(handoff.peerDeviceName) asks for the key"),
              note: Text("Compare the code on \(host.displayName)"), icon: .key)
          }
        }
      } header: {
        waitingHeader(Text("Waiting on this computer"), commands.count + (state.activeHandoff == nil ? 0 : 1))
      }
    }
  }

  private func waitingHeader(_ title: Text, _ count: Int) -> some View {
    CountedHeader(title: title.foregroundStyle(Palette.att), count: count)
  }

  // MARK: What goes

  private func always(_ state: HostConfigSyncState) -> some View {
    Section {
      NavigationLink {
        SyncedKindsPage(host: host)
      } label: {
        Label {
          Text("Settings, themes, memory, workflows, extensions and \(SyncDomain.core.count - 5) more")
        } icon: {
          Image(icon: .layers)
        }
      }
    } header: {
      Text("Always synced")
    }
  }

  private func also(_ state: HostConfigSyncState) -> some View {
    Section {
      ForEach(Self.optional, id: \.key) { item in
        SettingRow(
          title: Text(item.title), note: note(item.key), icon: item.icon, on: state.optionalDomains[item.key] == true,
          editable: host.isMine && state.enabled && !busy
        ) { on in
          run { try await admin.setSyncDomain(item.key, enabled: on) }
        }
      }
    } header: {
      Text("Also sync")
    }
  }

  private func note(_ key: String) -> Text? {
    switch key {
    case "modelProviders": Text("Addresses and models, never keys")
    case "sshBookmarks": Text("Addresses only, never passwords")
    default: nil
    }
  }

  // MARK: The key

  private func key(_ state: HostConfigSyncState) -> some View {
    Section {
      NavigationLink {
        SyncKeyPage(host: host)
      } label: {
        LabeledContent {
          Text("Saved")
        } label: {
          TwoLineLabel(title: Text("Sync key"), note: Text("Only your computers hold it"), icon: .key)
        }
      }
      if let versions = state.snapshots, !versions.isEmpty {
        NavigationLink {
          SyncSnapshotsPage(host: host)
        } label: {
          LabeledContent {
            Text(versions.count, format: .number)
          } label: {
            Label("Earlier versions", image: .clock)
          }
        }
      }
    } header: {
      Text("Your key")
    } footer: {
      FormFootnoteMark { Text("Sealed on your computer before it leaves. Tutti can’t read it.") }
    }
  }

  /// A computer that holds no key yet: one of the others can hand it over, else it starts there.
  private func noKey(_ state: HostConfigSyncState) -> some View {
    Section {
      LabeledContent {
        EmptyView()
      } label: {
        TwoLineLabel(
          title: Text("No sync key yet"),
          note: state.onlinePeers.isEmpty
            ? Text("Turn on Cloud sync on \(host.displayName) first.")
            : Text("One of your computers can hand it over."),
          icon: .key)
      }
      if host.isMine {
        ForEach(state.onlinePeers) { peer in
          Button {
            run { try await admin.requestSyncKeyHandoff(targetHostId: peer.hostId) }
          } label: {
            Label("Get it from \(peer.name)", image: .download)
          }
          .disabled(busy)
        }
      }
    } footer: {
      FormFootnoteMark { Text("Sealed on your computer before it leaves. Tutti can’t read it.") }
    }
  }

  private func summary(_ state: HostConfigSyncState) -> String {
    if let error = state.error, !error.isEmpty { return error }
    if !state.enabled { return String(localized: "Paused") }
    if state.status == "syncing" { return String(localized: "Syncing…") }
    guard let last = state.lastSyncAt else { return String(localized: "Up to date") }
    return [String(localized: "Up to date"), HostModel.seen(Date(timeIntervalSince1970: last / 1000))]
      .joined(separator: " · ")
  }

  private func run(_ action: @escaping () async throws -> Void) {
    busy = true
    Task {
      defer { busy = false }
      do { try await action() } catch { self.error = error.localizedDescription }
    }
  }
}

/// The kinds of things that go between computers, by the host's names for them.
private enum SyncDomain {
  static let core: [(key: String, title: LocalizedStringResource)] = [
    ("settings", "Settings"), ("themes", "Themes"), ("memory", "Memory"), ("workflows", "Workflows"),
    ("plugins", "Extensions"), ("skills", "Skills"), ("mcp", "MCP servers"), ("commands-roles", "Commands and roles"),
    ("tasks-board", "Projects and their scripts"), ("hosts-network", "Computers and relays"),
    ("client-prefs", "How Tutti looks"), ("secrets", "Passwords and keys, sealed"),
  ]

  static func icon(_ key: String) -> ImageResource {
    switch key {
    case "settings": .settings
    case "themes": .appearance
    case "memory": .brain
    case "workflows": .workflow
    case "plugins": .marketplace
    case "skills": .book
    case "mcp": .mcp
    case "commands-roles": .command
    case "tasks-board": .folder
    case "hosts-network": .network
    case "client-prefs": .sliders
    case "secrets": .lock
    default: .layers
    }
  }
}

/// Everything that always goes, and whether what can run waits for an answer first.
private struct SyncedKindsPage: View {
  let host: HostModel
  @State private var error: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if let state = admin.syncState {
        Section {
          ForEach(SyncDomain.core, id: \.key) { item in
            LabeledContent {
              if state.coreDomains[item.key] == false { Text("Off") }
            } label: {
              Label {
                Text(item.title)
              } icon: {
                Image(icon: SyncDomain.icon(item.key))
              }
            }
          }
        } footer: {
          FormFootnoteMark { Text(verbatim: space(state)) }
        }
        Section {
          SettingRow(
            title: Text("Ask before new commands run"),
            note: Text("Servers, plugins and workflows from another computer stay off until you allow them there"),
            on: state.effectiveRequireExecutableGate, editable: host.isMine
          ) { on in
            Task {
              do { try await admin.setSyncRequireExecutableGate(on) } catch { self.error = error.localizedDescription }
            }
          }
        }
        if state.availableBackends.count > 1 { place(state) }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Always synced"), computer: host)
    .failureAlert($error)
  }

  private func place(_ state: HostConfigSyncState) -> some View {
    Section {
      PopButton(items: {
        state.availableBackends.map { backend -> PopItem in
          .row(backend.name, on: backend.id == state.backendId) {
            Task {
              do { try await admin.setSyncBackend(backend.id) } catch { self.error = error.localizedDescription }
            }
          }
        }
      }) {
        LabeledContent("Kept in") {
          MenuValue(text: Text(verbatim: state.availableBackends.first { $0.id == state.backendId }?.name ?? ""))
        }
      }
      .disabled(!host.isMine)
    }
  }

  private func space(_ state: HostConfigSyncState) -> String {
    let used = FilePreview.bytes(state.usedBytes)
    guard let quota = state.quotaBytes, quota > 0 else { return String(localized: "\(used) used") }
    return String(localized: "\(used) of \(FilePreview.bytes(quota)) used")
  }
}

/// The key that seals what goes: how to know it, and who gets it.
private struct SyncKeyPage: View {
  let host: HostModel
  @State private var error: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if let state = admin.syncState {
        Section {
          if let print = state.keyFingerprint {
            LabeledContent("Key ID") {
              Text(verbatim: String(print.prefix(12))).font(Typography.mono(14, relativeTo: .callout))
                .textSelection(.enabled)
            }
          }
          SettingRow(
            title: Text("Give it to my other computers"), note: Text("Paired computers get it without asking"),
            on: state.effectiveAutoTrustHandoff, editable: host.isMine
          ) { on in
            Task {
              do { try await admin.setSyncAutoTrustHandoff(on) } catch { self.error = error.localizedDescription }
            }
          }
        } footer: {
          FormFootnoteMark {
            Text(
              "The recovery code is in Settings › Cloud sync on \(host.displayName). Without it or a computer that holds the key, nobody can open what was synced."
            )
          }
        }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Sync key"), computer: host)
    .failureAlert($error)
  }
}

/// The copies the computer kept before a sync changed it; it goes back to one itself.
private struct SyncSnapshotsPage: View {
  let host: HostModel

  var body: some View {
    Form {
      Section {
        ForEach(host.admin.syncState?.snapshots ?? []) { copy in
          LabeledContent {
            Text(verbatim: FilePreview.bytes(copy.sizeBytes))
          } label: {
            VStack(alignment: .leading, spacing: 1) {
              Text(verbatim: HostModel.seen(Date(timeIntervalSince1970: copy.createdAt / 1000)))
              Text("^[\(copy.itemCount) item](inflect: true)").font(Typography.facts)
                .foregroundStyle(Palette.ink3)
            }
          }
        }
      } footer: {
        FormFootnoteMark { Text("Go back to one in Settings › Cloud sync on \(host.displayName).") }
      }
    }
    .formPage(Text("Earlier versions"), computer: host)
  }
}

/// Both versions of what changed in two places, one over the other.
private struct SyncVersionsDrawer: View {
  let host: HostModel
  let conflict: HostSyncConflict

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      DrawerBar(title: Text(verbatim: conflict.title))
      version(conflict.localDeviceName, conflict.localUpdatedAt, conflict.localPreview)
      version(conflict.remoteDeviceName, conflict.remoteUpdatedAt, conflict.remotePreview)
      Text("Pick the one to keep in Settings › Cloud sync on \(host.displayName). Both stay until then.")
        .font(Typography.facts).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
    }
    .padding(.bottom, 20)
    .drawerHeight(.fit)
  }

  private func version(_ name: String, _ at: Double, _ text: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(verbatim: name).font(Typography.scaled(15, .medium, relativeTo: .callout)).foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        if at > 0 {
          Text(verbatim: HostModel.seen(Date(timeIntervalSince1970: at / 1000))).font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
      }
      Text(verbatim: text.isEmpty ? "–" : text).font(Typography.scaled(14, relativeTo: .callout))
        .foregroundStyle(Palette.ink2).lineLimit(6).frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(14)
    .hairlineCard(radius: 16)
    .padding(.horizontal, 16)
    .accessibilityElement(children: .combine)
  }
}

/// The commands another computer sent, as they would run.
private struct SyncCommandsDrawer: View {
  let host: HostModel
  let items: [HostSyncPendingApproval]

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      DrawerBar(title: Text("New commands"))
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          ForEach(items) { item in
            VStack(alignment: .leading, spacing: 4) {
              Text(verbatim: item.summary).font(Typography.scaled(15, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              if let line = item.fullCommandLine {
                Text(verbatim: line).font(Typography.mono(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink2)
                  .textSelection(.enabled)
              }
              if let source = item.sourceDevice, !source.isEmpty {
                Text("From \(source)").font(Typography.facts).foregroundStyle(Palette.ink3)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .hairlineCard(radius: 16)
          }
          Text("Allow or refuse them in Settings › Cloud sync on \(host.displayName).")
            .font(Typography.facts).foregroundStyle(Palette.ink3).padding(.horizontal, 4)
        }
        .padding(.horizontal, 16).padding(.bottom, 20)
      }
    }
    .drawerHeight(.half(460, tall: 700))
  }
}
