import KettuKit
import SwiftUI

/// Cloud sync on one computer: E2EE sync status & Sync now, encrypted vault storage meter,
/// pending local approvals (executable configs, 6-digit key transfer verification, text conflicts),
/// and the read-only list of synced domains.
struct HostSyncPage: View {
  let host: HostModel
  @State private var busy = false
  @State private var showApproveSheet = false
  @State private var showKeyVerifySheet = false
  @State private var error: String?

  private var admin: HostAdminModel { host.admin }

  private static let coreDomainLabels: [(key: String, title: LocalizedStringKey)] = [
    ("settings", "Settings & preferences"),
    ("themes", "Themes"),
    ("skills", "Skills"),
    ("mcp", "MCP servers"),
    ("workflows", "Workflows"),
    ("commands-roles", "Slash commands & roles"),
    ("plugins", "Plugins"),
    ("memory", "Memory (global, project & bot)"),
    ("secrets", "Credentials vault (E2EE)"),
    ("hosts-network", "Hosts & relay preferences"),
    ("tasks-board", "Projects & scripts metadata"),
    ("client-prefs", "Cross-platform UI preferences"),
  ]

  private static let optionalDomainLabels: [(key: String, title: LocalizedStringResource)] = [
    ("botPersonas", "Bot personas"),
    ("routines", "Routines templates"),
    ("sshBookmarks", "SSH server bookmarks"),
    ("modelProviders", "Model providers"),
  ]

  var body: some View {
    Form {
      if let state = admin.syncState {
        statusSection(state)
        if state.pendingAttentionCount > 0 {
          pendingApprovalsSection(state)
        }
        storageSection(state)
        if state.keyInitialized {
          syncedDomainsSection(state)
        }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Cloud sync"), computer: host, density: .compact)
    .refreshable { await admin.refreshSync() }
    .task { await admin.refreshSync() }
    .sheet(isPresented: $showApproveSheet) {
      if let state = admin.syncState {
        SyncApproveExecutableSheet(host: host, items: state.activePendingApprovals) { approveIds, rejectIds in
          try await admin.resolveSyncGateItems(approveIds: approveIds, rejectIds: rejectIds)
        }
      }
    }
    .sheet(isPresented: $showKeyVerifySheet) {
      if let handoff = admin.syncState?.activeHandoff {
        SyncKeyHandoffSheet(
          host: host,
          handoff: handoff,
          onApprove: { try await admin.approveSyncKeyHandoff(requestId: handoff.requestId) },
          onReject: { try await admin.rejectSyncKeyHandoff(requestId: handoff.requestId) })
      }
    }
    .failureAlert($error)
  }

  // MARK: Status Section

  @ViewBuilder private func statusSection(_ state: HostConfigSyncState) -> some View {
    Section {
      if state.keyInitialized {
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .top, spacing: 10) {
            MarkTile(size: .small) { Image(icon: .cloud).font(Typography.icon(17)) }
            VStack(alignment: .leading, spacing: 3) {
              Text("End-to-end encrypted cloud sync")
                .font(Typography.scaled(16, .semibold, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              HStack(spacing: 6) {
                Circle().fill(statusColor(state)).frame(width: 7, height: 7)
                Text(verbatim: statusSummary(state))
                  .font(Typography.facts)
                  .foregroundStyle(state.status == "error" ? Palette.danger : Palette.ink2)
              }
            }
            Spacer(minLength: 4)
            Toggle(
              "",
              isOn: Binding(
                get: { state.enabled },
                set: { next in run { try await admin.setSyncEnabled(next) } })
            )
            .labelsHidden()
            .disabled(busy)
          }

          if state.enabled {
            Button {
              run { try await admin.syncNow() }
            } label: {
              HStack(spacing: 8) {
                if busy || state.status == "syncing" {
                  ProgressView().controlSize(.small)
                  Text("Syncing…")
                } else {
                  Image(icon: .refresh).font(Typography.icon(15))
                  Text("Sync now")
                }
              }
              .frame(maxWidth: .infinity)
            }
            .buttonStyle(.secondary(fill: true))
            .disabled(busy || state.status == "syncing")
          }
        }
        .padding(.vertical, 4)
      } else {
        VStack(alignment: .leading, spacing: 8) {
          Text("Master key not initialized on \(host.displayName)").font(.headline)
          Text(
            "Initialize end-to-end encrypted Cloud sync on \(host.displayName) in Settings › Cloud sync, or transfer the key from an online paired computer."
          )
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          if !state.onlinePeers.isEmpty {
            Button {
              run { try await admin.requestSyncKeyHandoff() }
            } label: {
              Label("Transfer key from paired computer", image: .key)
            }
            .buttonStyle(.primary())
            .disabled(busy)
            .padding(.top, 2)
          }
        }
        .padding(.vertical, 4)
      }
    } footer: {
      FormFootnoteMark {
        Text(
          "Encrypted before leaving \(host.displayName). Kettu's servers cannot read your settings, memory, or secrets."
        )
      }
    }
  }

  // MARK: Pending Approvals

  @ViewBuilder private func pendingApprovalsSection(_ state: HostConfigSyncState) -> some View {
    Section {
      if !state.activePendingApprovals.isEmpty {
        let count = state.activePendingApprovals.count
        Button {
          showApproveSheet = true
        } label: {
          HStack(alignment: .top, spacing: 10) {
            Image(icon: .shield).font(Typography.icon(18)).foregroundStyle(Palette.att).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
              Text("^[\(count) executable config](inflect: true) waiting")
                .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              Text("Synced MCP servers, plugins or workflows stay off until you review and approve them.")
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 6)
            Pill("Review", tone: .fox)
          }
          .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
      }

      if let handoff = state.activeHandoff {
        Button {
          showKeyVerifySheet = true
        } label: {
          HStack(alignment: .top, spacing: 10) {
            Image(icon: .key).font(Typography.icon(18)).foregroundStyle(Palette.primaryInk).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
              Text("Key transfer from \(handoff.peerDeviceName)")
                .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              Text("Security code \(handoff.sasCode) · \(handoff.viaLabel)")
                .font(Typography.mono(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink2)
            }
            Spacer(minLength: 6)
            Pill("Verify", tone: .blue)
          }
          .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
      }

      if !state.conflicts.isEmpty {
        let count = state.conflicts.count
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            Image(icon: .alert).font(Typography.icon(16)).foregroundStyle(Palette.warning)
            Text("^[\(count) text conflict](inflect: true)")
              .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Spacer()
            Pill("Both copies kept", tone: .warn)
          }
          Text("Compare and pick the copy to keep in Settings › Cloud sync on \(host.displayName).")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
        .padding(.vertical, 2)
      }
    } header: {
      CountedHeader(title: Text("Waiting for local approval"), count: state.pendingAttentionCount)
    }
  }

  // MARK: Encrypted Vault Storage

  @ViewBuilder private func storageSection(_ state: HostConfigSyncState) -> some View {
    Section {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("Encrypted vault storage")
            .font(Typography.scaled(15, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Spacer()
          Text(verbatim: quotaText(state))
            .font(Typography.facts)
            .foregroundStyle(Palette.ink2)
            .monospacedDigit()
        }
        if let quota = state.quotaBytes, quota > 0 {
          let ratio = min(1.0, max(0.0, Double(state.usedBytes) / Double(quota)))
          ProgressView(value: ratio)
            .tint(ratio > 0.9 ? Palette.dangerStrong : ratio > 0.7 ? Palette.warning : Palette.control)
        }
        Text(
          "^[\(state.objectCount) encrypted object](inflect: true) · ^[\(state.syncedDomainCount) domain](inflect: true)"
        )
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
      }
      .padding(.vertical, 4)

      if let current = state.availableBackends.first(where: { $0.id == state.backendId }) {
        LabeledContent("Storage backend", value: current.name)
      }

      if let fp = state.keyFingerprint {
        LabeledContent {
          Text(verbatim: "kt-\(fp.prefix(8))")
            .font(Typography.mono(13))
            .foregroundStyle(Palette.ink2)
            .textSelection(.enabled)
        } label: {
          Text("Key fingerprint")
        }
      }
    } header: {
      Text("Storage")
    }
  }

  // MARK: Read-Only Synced Domains (13 domains: 12 core + optional extensions)

  @ViewBuilder private func syncedDomainsSection(_ state: HostConfigSyncState) -> some View {
    let anyOptionalOn = Self.optionalDomainLabels.contains { state.optionalDomains[$0.key] == true }
    Section {
      ForEach(Self.coreDomainLabels, id: \.key) { item in
        let isOn = state.coreDomains[item.key] ?? true
        LabeledContent {
          Text(isOn ? "On" : "Off")
            .foregroundStyle(isOn ? Palette.ink2 : Palette.faint)
        } label: {
          Text(item.title)
        }
      }
      LabeledContent {
        Text(anyOptionalOn ? "On" : "Off")
          .foregroundStyle(anyOptionalOn ? Palette.ink2 : Palette.faint)
      } label: {
        VStack(alignment: .leading, spacing: 1) {
          Text("Optional extensions")
          let activeNames = Self.optionalDomainLabels
            .filter { state.optionalDomains[$0.key] == true }
            .map { String(localized: $0.title) }
          Text(
            activeNames.isEmpty
              ? String(localized: "Bot personas, routines, SSH bookmarks, model providers")
              : activeNames.joined(separator: ", ")
          )
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
        }
      }
    } header: {
      CountedHeader(title: Text("Synced domains"), count: 13)
    } footer: {
      FormFootnoteMark {
        Text("Change which domains sync in Settings › Cloud sync on \(host.displayName).")
      }
    }
  }

  // MARK: Helpers

  private func statusColor(_ state: HostConfigSyncState) -> Color {
    if state.status == "error" { return Palette.dangerStrong }
    if !state.enabled { return Palette.faint }
    if state.status == "syncing" { return Palette.primaryInk }
    return Palette.online
  }

  private func statusSummary(_ state: HostConfigSyncState) -> String {
    if let err = state.error, !err.isEmpty { return err }
    if !state.enabled { return String(localized: "Paused") }
    if state.status == "syncing" { return String(localized: "Syncing…") }
    var parts: [String] = []
    if let last = state.lastSyncAt {
      let rel = Date(timeIntervalSince1970: last / 1000).formatted(
        .relative(presentation: .named, unitsStyle: .abbreviated))
      parts.append(String(localized: "Synced \(rel)"))
    } else {
      parts.append(String(localized: "Synced"))
    }
    if state.relayPushEnabled {
      parts.append(String(localized: "Live push over relay"))
    }
    return parts.joined(separator: " · ")
  }

  private func quotaText(_ state: HostConfigSyncState) -> String {
    let used = FilePreview.bytes(state.usedBytes)
    if let quota = state.quotaBytes, quota > 0 {
      return "\(used) of \(FilePreview.bytes(quota))"
    }
    return used
  }

  private func run(_ action: @escaping () async throws -> Void) {
    busy = true
    Task {
      defer { busy = false }
      do {
        try await action()
      } catch {
        self.error = error.localizedDescription
      }
    }
  }
}

// MARK: Executable Config Approval Sheet

private struct SyncApproveExecutableSheet: View {
  let host: HostModel
  let items: [HostSyncPendingApproval]
  let onResolve: (_ approveIds: [String], _ rejectIds: [String]) async throws -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var selectedIds: Set<String>
  @State private var busy = false
  @State private var error: String?

  init(
    host: HostModel, items: [HostSyncPendingApproval],
    onResolve: @escaping (_ approveIds: [String], _ rejectIds: [String]) async throws -> Void
  ) {
    self.host = host
    self.items = items
    self.onResolve = onResolve
    _selectedIds = State(initialValue: Set(items.map(\.id)))
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Banner(tone: .warn, icon: .shield) {
            Text(
              "These items synced from another computer and can execute commands on \(host.displayName). Check each command before enabling."
            )
          }
          .formBareRow()
        }

        Section {
          ForEach(items) { item in
            Toggle(
              isOn: Binding(
                get: { selectedIds.contains(item.id) },
                set: { if $0 { selectedIds.insert(item.id) } else { selectedIds.remove(item.id) } })
            ) {
              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  Text(verbatim: item.summary)
                    .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
                    .foregroundStyle(Palette.ink)
                  Pill(Text(verbatim: kindLabel(item.kind)), tone: .neutral)
                }
                if let cmd = item.fullCommandLine {
                  Text(verbatim: cmd)
                    .font(Typography.mono(12, relativeTo: .caption))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(3)
                }
                if let source = item.sourceDevice, !source.isEmpty {
                  Text("From \(source)")
                    .font(Typography.facts)
                    .foregroundStyle(Palette.faint)
                }
              }
            }
          }
        } header: {
          CountedHeader(title: Text("Synced items"), count: items.count)
        }

        Section {
          VStack(spacing: 10) {
            Button {
              Task { await submit(approve: true) }
            } label: {
              if busy {
                ProgressView().controlSize(.small)
              } else {
                Text("Approve & enable (\(selectedIds.count))")
              }
            }
            .buttonStyle(.primary(.large, fill: true))
            .disabled(selectedIds.isEmpty || busy)

            Button("Reject selected") {
              Task { await submit(approve: false) }
            }
            .buttonStyle(.danger(.large, fill: true))
            .disabled(selectedIds.isEmpty || busy)
          }
          .formBareRow()
        }
      }
      .formPage(Text("Approve synced configs"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      }
      .failureAlert($error)
    }
  }

  private func kindLabel(_ kind: String) -> String {
    switch kind {
    case "mcp_server": String(localized: "MCP server")
    case "native_plugin": String(localized: "Plugin")
    case "workflow": String(localized: "Workflow")
    default: kind
    }
  }

  private func submit(approve: Bool) async {
    busy = true
    defer { busy = false }
    let ids = Array(selectedIds)
    do {
      if approve {
        try await onResolve(ids, [])
      } else {
        try await onResolve([], ids)
      }
      dismiss()
    } catch let err as HostRequestError where err.isUnsupportedMethod || err.code == "forbidden" {
      error = String(localized: "Confirm these synced items directly in Settings › Cloud sync on \(host.displayName).")
    } catch {
      self.error = error.localizedDescription
    }
  }
}

// MARK: Key Transfer 6-Digit Security Code Sheet

private struct SyncKeyHandoffSheet: View {
  let host: HostModel
  let handoff: HostSyncKeyHandoffRequest
  let onApprove: () async throws -> Void
  let onReject: () async throws -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var busy = false
  @State private var error: String?

  var body: some View {
    NavigationStack {
      Form {
        Section {
          VStack(spacing: 14) {
            Image(icon: .key).font(Typography.icon(30)).foregroundStyle(Palette.primaryInk)
            Text("Verify sync key transfer")
              .font(Typography.scaled(19, .semibold, relativeTo: .title3))
              .foregroundStyle(Palette.ink)
            Text(
              "Confirm that \(handoff.peerDeviceName) shows the exact same 6-digit security code before sharing your Cloud sync master key."
            )
            .font(Typography.facts)
            .foregroundStyle(Palette.ink2)
            .multilineTextAlignment(.center)

            Text(verbatim: handoff.sasCode)
              .font(Typography.mono(32, relativeTo: .largeTitle, weight: .semibold))
              .tracking(4)
              .foregroundStyle(Palette.ink)
              .padding(.horizontal, 20)
              .padding(.vertical, 12)
              .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Text(verbatim: handoff.viaLabel)
              .font(Typography.facts)
              .foregroundStyle(Palette.faint)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 10)
        }

        Section {
          HStack(spacing: 10) {
            Button("Decline") {
              Task { await decide(approve: false) }
            }
            .buttonStyle(.secondary(.large, fill: true))
            .disabled(busy)

            Button("Codes match") {
              Task { await decide(approve: true) }
            }
            .buttonStyle(.primary(.large, fill: true))
            .disabled(busy)
          }
          .formBareRow()
        }
      }
      .formPage(Text("Key transfer"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
      }
      .failureAlert($error)
    }
    .presentationDetents([.medium, .large])
  }

  private func decide(approve: Bool) async {
    busy = true
    defer { busy = false }
    do {
      if approve {
        try await onApprove()
      } else {
        try await onReject()
      }
      dismiss()
    } catch let err as HostRequestError where err.isUnsupportedMethod || err.code == "forbidden" {
      error = String(localized: "Confirm this key transfer directly on \(host.displayName).")
    } catch {
      self.error = error.localizedDescription
    }
  }
}
