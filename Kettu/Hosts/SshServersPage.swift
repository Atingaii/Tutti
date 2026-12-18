import KettuKit
import SwiftUI
import UniformTypeIdentifiers

/// Managed SSH servers on one computer: master toggle, host-key-change alert banner, server list
/// with tier & verification status, active leases & port forwards, shared credentials, and 30-day
/// audit log with JSONL export.
struct SshServersPage: View {
  enum TierFilter: String, CaseIterable, Identifiable {
    case all, standard, production
    var id: String { rawValue }
    var title: String {
      switch self {
      case .all: String(localized: "All tiers")
      case .standard: String(localized: "Standard")
      case .production: String(localized: "Production")
      }
    }
  }

  let host: HostModel
  @State private var snapshot = SshVaultFullSnapshot.empty
  @State private var leases: [SshAccessLease] = []
  @State private var forwards: [SshPortForward] = []
  @State private var probeResults: [String: SshProbeResult] = [:]
  @State private var tierFilter: TierFilter = .all
  @State private var loading = true
  @State private var probingAll = false
  @State private var unsupported = false
  @State private var showAddServer = false
  @State private var fingerprintPrompt: FingerprintPrompt?
  @State private var confirm: Confirmation?
  @State private var failure: String?

  private var activeServers: [SshVaultServer] { snapshot.activeServers }
  private var activeCredentials: [SshCredentialMeta] { snapshot.activeCredentials }

  private var filteredServers: [SshVaultServer] {
    switch tierFilter {
    case .all: activeServers
    case .standard: activeServers.filter { $0.tier == .standard }
    case .production: activeServers.filter { $0.tier == .production }
    }
  }

  private var mismatchedProbes: [SshProbeResult] {
    probeResults.values.filter { $0.status == .mismatch }
  }

  var body: some View {
    Form {
      if unsupported {
        Section {
          Banner(tone: .neutral, icon: .server) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Update Kettu on \(host.displayName)").fontWeight(.medium)
              Text("Managed SSH servers require a newer version of Kettu on \(host.displayName).")
            }
          }
          .formBareRow()
        }
      } else if loading && activeServers.isEmpty && !snapshot.enabled {
        Section {
          HStack(spacing: 10) {
            DotMatrix(phase: .think, size: 14, tint: Palette.ink3)
            Text("Reading from \(host.displayName)…")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
        }
      } else {
        Section {
          Toggle(
            isOn: Binding(
              get: { snapshot.enabled },
              set: { next in Task { await setEnabled(next) } })
          ) {
            VStack(alignment: .leading, spacing: 1) {
              Text("Enable managed SSH tools for agents")
              Text("Agents request time-limited access leases and never read private keys directly.")
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
            }
          }
        } footer: {
          FormFootnoteMark {
            if snapshot.plainTextSecrets {
              Text("Credentials on \(host.displayName) are stored without system keychain encryption.")
            } else {
              Text("Private keys and passwords stay encrypted in \(host.displayName)'s keychain.")
            }
          }
        }

        if let firstMismatch = mismatchedProbes.first {
          Section {
            Banner(tone: .bad, icon: .alert) {
              VStack(alignment: .leading, spacing: 8) {
                Text("Host key changed for \(firstMismatch.alias)").fontWeight(.semibold)
                Text(
                  "The SSH fingerprint returned by \(firstMismatch.host) no longer matches the pinned key. Verify with your infrastructure team before trusting it."
                )
                Button("Check the key") {
                  fingerprintPrompt = FingerprintPrompt(probes: mismatchedProbes)
                }
                .buttonStyle(.danger(.small))
              }
            }
            .formBareRow()
          }
        }

        serversSection

        if !leases.isEmpty {
          leasesSection
        }

        if !forwards.isEmpty {
          forwardsSection
        }

        Section {
          NavigationLink {
            SshCredentialsPage(
              host: host,
              snapshot: $snapshot,
              onRefresh: { Task { await load() } })
          } label: {
            LabeledContent {
              Text(activeCredentials.count, format: .number).monospacedDigit()
            } label: {
              Label("Credentials", image: .key)
            }
          }

          NavigationLink {
            SshAuditPage(host: host)
          } label: {
            LabeledContent {
              Text("Kept 30 days")
            } label: {
              Label("Audit log", image: .history)
            }
          }
        } header: {
          Text("Vault & auditing")
        }
      }
    }
    .formPage(Text("SSH servers"), computer: host, density: .compact)
    .toolbar {
      if !unsupported {
        if !activeServers.isEmpty {
          ToolbarItem(placement: .topBarTrailing) {
            Button {
              Task { await probeAll() }
            } label: {
              if probingAll {
                ProgressView().controlSize(.small)
              } else {
                Image(icon: .shieldCheck)
              }
            }
            .disabled(probingAll || !host.state.isConnected)
            .accessibilityLabel("Verify host keys")
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            showAddServer = true
          } label: {
            Image(icon: .plus)
          }
          .disabled(!host.state.isConnected)
          .accessibilityLabel("Add SSH server")
        }
      }
    }
    .refreshable { await load() }
    .task { await load() }
    .sheet(isPresented: $showAddServer) {
      SshServerEditorSheet(host: host, server: nil, snapshot: snapshot) {
        Task { await load() }
      }
    }
    .sheet(item: $fingerprintPrompt) { prompt in
      SshFingerprintSheet(host: host, probes: prompt.probes) { updated in
        snapshot = updated
        for probe in prompt.probes {
          probeResults.removeValue(forKey: probe.serverId)
        }
        Task { await host.admin.refreshSshVault() }
      }
    }
    .confirmation($confirm)
    .failureAlert($failure)
  }

  // MARK: Sections

  private var serversSection: some View {
    Section {
      if activeServers.count > 1 {
        Segmented(selection: $tierFilter, options: TierFilter.allCases, small: true) { option in
          Text(verbatim: option.title)
        }
        .formBareRow()
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
      }

      if filteredServers.isEmpty {
        if activeServers.isEmpty {
          VStack(spacing: 10) {
            Image(icon: .server).font(Typography.icon(28)).foregroundStyle(Palette.ink3)
            Text("No SSH servers yet")
              .font(Typography.scaled(16, .semibold, relativeTo: .headline))
              .foregroundStyle(Palette.ink)
            Text("Add servers with pinned host keys so agents can inspect logs or run commands safely.")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
              .multilineTextAlignment(.center)
            Button("Add a server") { showAddServer = true }
              .buttonStyle(.primary())
              .padding(.top, 2)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 14)
        } else {
          Text("No servers in this tier.")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
      } else {
        ForEach(filteredServers) { server in
          NavigationLink {
            SshServerDetailPage(
              host: host,
              serverId: server.id,
              snapshot: $snapshot,
              leases: $leases,
              probeResult: Binding(
                get: { probeResults[server.id] },
                set: { probeResults[server.id] = $0 }),
              onRefresh: { Task { await load() } })
          } label: {
            serverRow(server)
          }
        }
      }
    } header: {
      CountedHeader(title: Text("Servers"), count: filteredServers.count)
    }
  }

  private func serverRow(_ server: SshVaultServer) -> some View {
    let jumpAlias = server.jumpServerId.flatMap { jid in activeServers.first(where: { $0.id == jid })?.alias }
    let credName = server.credentialId.flatMap { cid in activeCredentials.first(where: { $0.id == cid })?.name }
    let isLeased = leases.contains { $0.serverIds.contains(server.id) }
    let probe = probeResults[server.id]

    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Text(verbatim: server.alias)
          .font(Typography.scaled(16, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Pill(
          server.tier == .production ? "Production" : "Standard",
          tone: server.tier == .production ? .fox : .neutral)
        if isLeased {
          Pill("Leased", tone: .blue)
        }
        Spacer(minLength: 4)
        hostKeyBadge(server: server, probe: probe)
      }

      HStack(spacing: 4) {
        Text(verbatim: server.endpoint)
          .font(Typography.mono(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
        if let jumpAlias {
          Text("via \(jumpAlias)")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
      }
      .lineLimit(1)

      if let credName {
        HStack(spacing: 4) {
          Image(icon: .key).font(Typography.icon(12)).foregroundStyle(Palette.faint)
          Text(verbatim: credName)
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
      } else {
        Text("No credential assigned")
          .font(Typography.facts)
          .foregroundStyle(Palette.warning)
      }
    }
    .padding(.vertical, 2)
  }

  @ViewBuilder
  private func hostKeyBadge(server: SshVaultServer, probe: SshProbeResult?) -> some View {
    if probe?.status == .mismatch {
      Pill("Key changed", tone: .bad)
    } else if server.hostKey != nil {
      Pill("Verified", tone: .ok)
    } else {
      Pill("Unverified", tone: .neutral, outline: true)
    }
  }

  private var leasesSection: some View {
    Section {
      ForEach(leases) { lease in
        SshLeaseRow(lease: lease) {
          Task { await revokeLease(lease.id) }
        }
      }
    } header: {
      HStack {
        CountedHeader(title: Text("Active session leases"), count: leases.count)
        Spacer()
        Button("Revoke all") {
          confirm = Confirmation(
            title: String(localized: "Revoke all SSH leases?"),
            message: String(
              localized: "All active agent SSH access leases on \(host.displayName) will end immediately."),
            action: String(localized: "Revoke all")
          ) {
            Task { await revokeAllLeases() }
          }
        }
        .font(Typography.facts)
        .foregroundStyle(Palette.dangerStrong)
        .buttonStyle(.plain)
      }
    }
  }

  private var forwardsSection: some View {
    Section {
      ForEach(forwards) { fwd in
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: fwd.serverAlias)
              .font(Typography.scaled(15, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text(verbatim: "\(fwd.localHost):\(fwd.localPort) → \(fwd.remoteHost):\(fwd.remotePort)")
              .font(Typography.mono(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          Spacer()
          Button("Disconnect") {
            Task { await stopForward(fwd.id) }
          }
          .buttonStyle(.danger(.small))
        }
      }
    } header: {
      CountedHeader(title: Text("Active port forwards"), count: forwards.count)
    }
  }

  // MARK: Actions

  private func load() async {
    loading = true
    defer { loading = false }
    do {
      async let snap = host.client.sshVaultDetails()
      async let activeLeases = host.client.listSshLeases()
      async let activeForwards = host.client.listSshForwards()
      snapshot = try await snap
      leases = (try? await activeLeases) ?? []
      forwards = (try? await activeForwards) ?? []
      unsupported = false
    } catch let error as HostRequestError where error.isUnsupportedMethod {
      unsupported = true
    } catch {
      failure = error.localizedDescription
    }
  }

  private func setEnabled(_ enabled: Bool) async {
    do {
      snapshot = try await host.client.setSshVaultEnabled(enabled)
      await host.admin.refreshSshVault()
    } catch {
      failure = error.localizedDescription
    }
  }

  private func probeAll() async {
    let ids = activeServers.map(\.id)
    guard !ids.isEmpty else { return }
    probingAll = true
    defer { probingAll = false }
    do {
      let results = try await host.client.probeSshServers(ids)
      for res in results { probeResults[res.serverId] = res }
      let needTrust = results.filter { $0.status == .newFingerprint || $0.status == .mismatch }
      if !needTrust.isEmpty {
        fingerprintPrompt = FingerprintPrompt(probes: needTrust)
      }
    } catch {
      failure = error.localizedDescription
    }
  }

  private func revokeLease(_ leaseId: String) async {
    do {
      _ = try await host.client.revokeSshLease(leaseId: leaseId)
      leases.removeAll { $0.id == leaseId }
      await host.admin.refreshSshVault()
    } catch {
      failure = error.localizedDescription
    }
  }

  private func revokeAllLeases() async {
    do {
      _ = try await host.client.revokeSshLease(all: true)
      leases = []
      await host.admin.refreshSshVault()
    } catch {
      failure = error.localizedDescription
    }
  }

  private func stopForward(_ id: String) async {
    do {
      _ = try await host.client.stopSshForward(id: id)
      forwards.removeAll { $0.id == id }
    } catch {
      failure = error.localizedDescription
    }
  }
}

private struct FingerprintPrompt: Identifiable {
  let id = UUID()
  let probes: [SshProbeResult]
}

private struct SshLeaseRow: View {
  let lease: SshAccessLease
  let onRevoke: () -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: lease.serverAliases.joined(separator: ", "))
          .font(Typography.scaled(15, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        let access = lease.level == .exec ? String(localized: "Read & exec") : String(localized: "Read-only")
        if let expiresAt = lease.expiresAt {
          let expires = Date(timeIntervalSince1970: expiresAt / 1000)
            .formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
          Text("\(access) · expires \(expires)")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        } else {
          Text("\(access) · this session")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
      }
      Spacer(minLength: 8)
      Button("Revoke", action: onRevoke)
        .buttonStyle(.danger(.small))
    }
  }
}

// MARK: SSH Server Detail Page

struct SshServerDetailPage: View {
  let host: HostModel
  let serverId: String
  @Binding var snapshot: SshVaultFullSnapshot
  @Binding var leases: [SshAccessLease]
  @Binding var probeResult: SshProbeResult?
  let onRefresh: () -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var probing = false
  @State private var recentAudit: [SshAuditRecord] = []
  @State private var showEdit = false
  @State private var showFingerprintSheet = false
  @State private var confirm: Confirmation?
  @State private var failure: String?

  private var server: SshVaultServer? {
    snapshot.activeServers.first { $0.id == serverId }
  }

  private var matchingLeases: [SshAccessLease] {
    leases.filter { $0.serverIds.contains(serverId) }
  }

  var body: some View {
    Group {
      if let server {
        content(server)
      } else {
        ContentUnavailableView("Server removed", image: .server)
      }
    }
    .formPage(Text(verbatim: server?.alias ?? ""), computer: host)
    .confirmation($confirm)
    .failureAlert($failure)
    .task(id: serverId) { await loadRecentAudit() }
    .sheet(isPresented: $showEdit) {
      if let server {
        SshServerEditorSheet(host: host, server: server, snapshot: snapshot) {
          onRefresh()
        }
      }
    }
    .sheet(isPresented: $showFingerprintSheet) {
      if let probeResult {
        SshFingerprintSheet(host: host, probes: [probeResult]) { updated in
          snapshot = updated
          self.probeResult = nil
          onRefresh()
        }
      }
    }
  }

  private func content(_ server: SshVaultServer) -> some View {
    let cred = server.credentialId.flatMap { id in snapshot.activeCredentials.first(where: { $0.id == id }) }
    let jump = server.jumpServerId.flatMap { id in snapshot.activeServers.first(where: { $0.id == id }) }

    return Form {
      Section {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 12) {
            MarkTile(size: .regular) { Image(icon: .server).font(Typography.icon(20)) }
            VStack(alignment: .leading, spacing: 3) {
              HStack(spacing: 6) {
                Text(verbatim: server.alias)
                  .font(Typography.scaled(19, .semibold, relativeTo: .title3))
                  .foregroundStyle(Palette.ink)
                Pill(
                  server.tier == .production ? "Production" : "Standard",
                  tone: server.tier == .production ? .fox : .neutral)
              }
              Text(verbatim: server.endpoint)
                .font(Typography.mono(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
            }
          }

          if let probeResult {
            probeBanner(probeResult)
          }

          Button {
            Task { await probeServer(server) }
          } label: {
            HStack(spacing: 8) {
              if probing {
                ProgressView().controlSize(.small)
                Text("Verifying fingerprint…")
              } else {
                Image(icon: .shieldCheck).font(Typography.icon(15))
                Text("Test & verify fingerprint")
              }
            }
            .frame(maxWidth: .infinity)
          }
          .buttonStyle(.secondary(fill: true))
          .disabled(probing)
        }
        .padding(.vertical, 4)
      }

      Section {
        LabeledContent("Host") {
          Text(verbatim: server.host).font(Typography.mono(13.5)).textSelection(.enabled)
        }
        LabeledContent("Port") {
          Text(verbatim: String(server.port)).font(Typography.mono(13.5))
        }
        LabeledContent("Username") {
          Text(verbatim: server.username).font(Typography.mono(13.5))
        }
        if let jump {
          LabeledContent("Jump host", value: jump.alias)
        }
        if !server.groups.isEmpty {
          LabeledContent("Groups", value: server.groups.joined(separator: ", "))
        }
        if !server.note.isEmpty {
          VStack(alignment: .leading, spacing: 2) {
            Text("Purpose").font(Typography.facts).foregroundStyle(Palette.ink3)
            Text(verbatim: server.note).font(Typography.scaled(14.5, relativeTo: .subheadline))
          }
        }
      } header: {
        HStack {
          Text("Address")
          Spacer()
          Button("Edit") { showEdit = true }
            .font(Typography.facts)
            .foregroundStyle(Palette.primaryInk)
            .buttonStyle(.plain)
        }
      }

      Section {
        Segmented(
          selection: Binding(
            get: { server.tier },
            set: { next in Task { await updateTier(server, tier: next) } }),
          options: [SshServerTier.standard, SshServerTier.production],
          large: true
        ) { option in
          Text(option == .production ? "Production" : "Standard")
        }
        .formBareRow()
        .padding(.vertical, 4)
      } header: {
        Text("Environment tier")
      } footer: {
        FormFootnoteMark {
          Text("Production servers require stricter confirmation and never allow autonomous unattended changes.")
        }
      }

      Section {
        Picker(
          "Credential",
          selection: Binding(
            get: { server.credentialId ?? "" },
            set: { next in Task { await updateCredential(server, credentialId: next.isEmpty ? nil : next) } })
        ) {
          Text("None").tag("")
          ForEach(snapshot.activeCredentials) { item in
            Text(verbatim: item.name).tag(item.id)
          }
        }
        if let cred {
          LabeledContent("Auth type", value: cred.authType.displayLabel)
        }
      } header: {
        Text("Credential")
      }

      Section {
        if let key = server.hostKey {
          LabeledContent("Algorithm") {
            Text(verbatim: key.algorithm).font(Typography.mono(13))
          }
          VStack(alignment: .leading, spacing: 3) {
            Text("Pinned fingerprint").font(Typography.facts).foregroundStyle(Palette.ink3)
            Text(verbatim: key.fingerprint)
              .font(Typography.mono(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink)
              .textSelection(.enabled)
          }
        } else {
          Text("Host key not pinned yet. Tap Test & verify fingerprint above to pin it.")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
      } header: {
        Text("Host key")
      }

      Section {
        if matchingLeases.isEmpty {
          Text("No active session leases for this server.")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        } else {
          ForEach(matchingLeases) { lease in
            SshLeaseRow(lease: lease) {
              Task { await revokeLease(lease.id) }
            }
          }
        }
      } header: {
        Text("Who may use it")
      } footer: {
        FormFootnoteMark {
          Text("Sessions ask for your approval before receiving a time-limited lease.")
        }
      }

      Section {
        if recentAudit.isEmpty {
          Text("No recent SSH activity recorded for \(server.alias).")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        } else {
          ForEach(recentAudit.prefix(5)) { record in
            SshAuditRow(record: record)
          }
          NavigationLink {
            SshAuditPage(host: host, initialQuery: server.alias)
          } label: {
            Text("View full audit log")
          }
        }
      } header: {
        Text("Recent activity")
      }

      Section {
        DestructiveRow(title: Text("Delete server…")) {
          confirm = Confirmation(
            title: String(localized: "Delete \(server.alias)?"),
            message: String(
              localized:
                "Removes \(server.alias) from \(host.displayName)'s SSH vault. Its shared credential stays available for other servers."
            ),
            action: String(localized: "Delete")
          ) {
            Task { await deleteServer(server.id) }
          }
        }
      }
    }
  }

  @ViewBuilder
  private func probeBanner(_ result: SshProbeResult) -> some View {
    switch result.status {
    case .verified:
      Banner(tone: .ok, icon: .checkCircle) {
        Text("Host key verified\(result.latencyMs.map { " · \($0) ms" } ?? "").").fontWeight(.medium)
      }
    case .newFingerprint:
      Banner(tone: .blue, icon: .shield) {
        VStack(alignment: .leading, spacing: 6) {
          Text("New host key received").fontWeight(.medium)
          Button("Review & trust") { showFingerprintSheet = true }
            .buttonStyle(.primary(.small))
        }
      }
    case .mismatch:
      Banner(tone: .bad, icon: .alert) {
        VStack(alignment: .leading, spacing: 6) {
          Text("Host key changed!").fontWeight(.semibold)
          Text("The fingerprint returned by this server does not match the pinned key.")
          Button("Check the key") { showFingerprintSheet = true }
            .buttonStyle(.danger(.small))
        }
      }
    case .error:
      Banner(tone: .bad, icon: .alertCircle) {
        Text(result.error ?? String(localized: "Couldn't connect to this server.")).fontWeight(.medium)
      }
    }
  }

  private func probeServer(_ server: SshVaultServer) async {
    probing = true
    defer { probing = false }
    do {
      let results = try await host.client.probeSshServers([server.id])
      if let first = results.first {
        probeResult = first
        if first.status == .newFingerprint || first.status == .mismatch {
          showFingerprintSheet = true
        }
      }
    } catch {
      failure = error.localizedDescription
    }
  }

  private func updateTier(_ server: SshVaultServer, tier: SshServerTier) async {
    guard tier != server.tier else { return }
    do {
      _ = try await host.client.upsertSshServer(
        SshServerUpsertInput(
          id: server.id, alias: server.alias, host: server.host, port: server.port, username: server.username,
          groups: server.groups, tier: tier, note: server.note,
          jumpServerId: server.jumpServerId, credentialId: server.credentialId))
      onRefresh()
    } catch {
      failure = error.localizedDescription
    }
  }

  private func updateCredential(_ server: SshVaultServer, credentialId: String?) async {
    guard credentialId != server.credentialId else { return }
    do {
      _ = try await host.client.upsertSshServer(
        SshServerUpsertInput(
          id: server.id, alias: server.alias, host: server.host, port: server.port, username: server.username,
          groups: server.groups, tier: server.tier, note: server.note,
          jumpServerId: server.jumpServerId, credentialId: credentialId))
      onRefresh()
    } catch {
      failure = error.localizedDescription
    }
  }

  private func revokeLease(_ leaseId: String) async {
    do {
      _ = try await host.client.revokeSshLease(leaseId: leaseId)
      leases.removeAll { $0.id == leaseId }
      onRefresh()
    } catch {
      failure = error.localizedDescription
    }
  }

  private func deleteServer(_ id: String) async {
    do {
      snapshot = try await host.client.deleteSshServers([id])
      onRefresh()
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }

  private func loadRecentAudit() async {
    guard let alias = server?.alias else { return }
    recentAudit = (try? await host.client.querySshAudit(SshAuditQuery(query: alias, limit: 10))) ?? []
  }
}

// MARK: SSH Fingerprint Verification Sheet

private struct SshFingerprintSheet: View {
  let host: HostModel
  let probes: [SshProbeResult]
  let onTrusted: (SshVaultFullSnapshot) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var replaceConfirmed: Set<String> = []
  @State private var trusting = false
  @State private var failure: String?

  private var mismatchIds: Set<String> {
    Set(probes.filter { $0.status == .mismatch }.map(\.serverId))
  }

  private var canTrust: Bool {
    mismatchIds.isSubset(of: replaceConfirmed) && !probes.isEmpty && !trusting
  }

  var body: some View {
    NavigationStack {
      Form {
        if !mismatchIds.isEmpty {
          Section {
            Banner(tone: .bad, icon: .alert) {
              VStack(alignment: .leading, spacing: 4) {
                Text("Host key changed").fontWeight(.semibold)
                Text(
                  "A changed SSH fingerprint can mean the server was rebuilt, or someone is intercepting the connection. Confirm the new fingerprint out of band before replacing."
                )
              }
            }
            .formBareRow()
          }
        }

        ForEach(probes) { probe in
          Section {
            if probe.status == .mismatch, let expected = probe.expectedFingerprint {
              VStack(alignment: .leading, spacing: 3) {
                Text("Expected (\(probe.expectedAlgorithm ?? "pinned"))")
                  .font(Typography.facts)
                  .foregroundStyle(Palette.ink3)
                Text(verbatim: expected)
                  .font(Typography.mono(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink2)
                  .textSelection(.enabled)
              }
            }

            if let received = probe.fingerprint {
              VStack(alignment: .leading, spacing: 3) {
                Text("Received (\(probe.algorithm ?? "SSH"))")
                  .font(Typography.facts)
                  .foregroundStyle(probe.status == .mismatch ? Palette.dangerStrong : Palette.ink3)
                Text(verbatim: received)
                  .font(Typography.mono(12.5, relativeTo: .caption))
                  .foregroundStyle(probe.status == .mismatch ? Palette.dangerStrong : Palette.ink)
                  .textSelection(.enabled)
              }
            }

            if probe.status == .mismatch {
              Toggle(
                isOn: Binding(
                  get: { replaceConfirmed.contains(probe.serverId) },
                  set: {
                    if $0 { replaceConfirmed.insert(probe.serverId) } else { replaceConfirmed.remove(probe.serverId) }
                  })
              ) {
                Text("Will replace the saved fingerprint for \(probe.alias)")
                  .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
              }
            }
          } header: {
            Text(verbatim: "\(probe.alias) · \(probe.host):\(probe.port)")
          }
        }

        Section {
          Button {
            Task { await trustAll() }
          } label: {
            if trusting {
              ProgressView().controlSize(.small)
            } else {
              Text("^[\(probes.count) fingerprint](inflect: true) — Trust")
            }
          }
          .buttonStyle(mismatchIds.isEmpty ? .primary(.large, fill: true) : .danger(.large, fill: true))
          .disabled(!canTrust)
          .formBareRow()
        }
      }
      .formPage(Text("Verify host key"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      }
      .failureAlert($failure)
    }
  }

  private func trustAll() async {
    let entries: [SshTrustHostKeyEntry] = probes.compactMap { probe in
      guard let alg = probe.algorithm, let fp = probe.fingerprint else { return nil }
      return SshTrustHostKeyEntry(serverId: probe.serverId, algorithm: alg, fingerprint: fp)
    }
    guard !entries.isEmpty else { return }
    trusting = true
    defer { trusting = false }
    do {
      let updated = try await host.client.trustSshHostKeys(entries)
      onTrusted(updated)
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }
}

// MARK: SSH Server Add / Edit Sheet

private struct SshServerEditorSheet: View {
  let host: HostModel
  let server: SshVaultServer?
  let snapshot: SshVaultFullSnapshot
  let onSaved: () -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var alias: String
  @State private var hostname: String
  @State private var portText: String
  @State private var username: String
  @State private var tier: SshServerTier
  @State private var jumpServerId: String
  @State private var credentialId: String
  @State private var groupsText: String
  @State private var note: String
  @State private var saving = false
  @State private var failure: String?

  init(host: HostModel, server: SshVaultServer?, snapshot: SshVaultFullSnapshot, onSaved: @escaping () -> Void) {
    self.host = host
    self.server = server
    self.snapshot = snapshot
    self.onSaved = onSaved
    _alias = State(initialValue: server?.alias ?? "")
    _hostname = State(initialValue: server?.host ?? "")
    _portText = State(initialValue: String(server?.port ?? 22))
    _username = State(initialValue: server?.username ?? "")
    _tier = State(initialValue: server?.tier ?? .standard)
    _jumpServerId = State(initialValue: server?.jumpServerId ?? "")
    _credentialId = State(initialValue: server?.credentialId ?? snapshot.activeCredentials.first?.id ?? "")
    _groupsText = State(initialValue: server?.groups.joined(separator: ", ") ?? "")
    _note = State(initialValue: server?.note ?? "")
  }

  private var jumpCandidates: [SshVaultServer] {
    snapshot.activeServers.filter { $0.id != server?.id }
  }

  private var valid: Bool {
    !alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !hostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (1...65535).contains(Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Alias (e.g. prod-api-01)", text: $alias)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          TextField("Host or IP", text: $hostname)
            .font(Typography.mono(14.5))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          TextField("Port", text: $portText).keyboardType(.numberPad)
          TextField("Username", text: $username)
            .font(Typography.mono(14.5))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        } header: {
          Text("Connection")
        }

        Section {
          Picker("Environment tier", selection: $tier) {
            Text("Standard").tag(SshServerTier.standard)
            Text("Production").tag(SshServerTier.production)
          }
          Picker("Credential", selection: $credentialId) {
            Text("None").tag("")
            ForEach(snapshot.activeCredentials) { cred in
              Text(verbatim: cred.name).tag(cred.id)
            }
          }
          if !jumpCandidates.isEmpty {
            Picker("Jump host", selection: $jumpServerId) {
              Text("Direct").tag("")
              ForEach(jumpCandidates) { jump in
                Text(verbatim: jump.alias).tag(jump.id)
              }
            }
          }
        }

        Section {
          TextField("Groups (comma separated)", text: $groupsText)
          TextField("Purpose note (optional)", text: $note)
        } header: {
          Text("Details")
        }
      }
      .formPage(Text(server == nil ? "Add SSH server" : "Edit server"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { Task { await save() } }
            .disabled(!valid || saving)
        }
      }
      .failureAlert($failure)
    }
  }

  private func save() async {
    guard let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
    saving = true
    defer { saving = false }
    let groups = groupsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
      !$0.isEmpty
    }
    do {
      _ = try await host.client.upsertSshServer(
        SshServerUpsertInput(
          id: server?.id,
          alias: alias.trimmingCharacters(in: .whitespacesAndNewlines),
          host: hostname.trimmingCharacters(in: .whitespacesAndNewlines),
          port: port,
          username: username.trimmingCharacters(in: .whitespacesAndNewlines),
          groups: groups,
          tier: tier,
          note: note.trimmingCharacters(in: .whitespacesAndNewlines),
          jumpServerId: jumpServerId.isEmpty ? nil : jumpServerId,
          credentialId: credentialId.isEmpty ? nil : credentialId))
      onSaved()
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }
}

// MARK: SSH Credentials Page

struct SshCredentialsPage: View {
  let host: HostModel
  @Binding var snapshot: SshVaultFullSnapshot
  let onRefresh: () -> Void

  @State private var editing: SshCredentialMeta?
  @State private var showAdd = false
  @State private var confirm: Confirmation?
  @State private var failure: String?

  var body: some View {
    let creds = snapshot.activeCredentials
    Form {
      Section {
        if creds.isEmpty {
          VStack(spacing: 8) {
            Text("No shared credentials yet")
              .font(Typography.scaled(16, .medium, relativeTo: .headline))
            Text("Add a private key, password or SSH agent reference to attach to your servers.")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
              .multilineTextAlignment(.center)
            Button("Add credential") { showAdd = true }
              .buttonStyle(.primary())
              .padding(.top, 4)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 12)
        } else {
          ForEach(creds) { cred in
            let usedBy = snapshot.activeServers.count { $0.credentialId == cred.id }
            Button {
              editing = cred
            } label: {
              HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                  HStack(spacing: 6) {
                    Text(verbatim: cred.name)
                      .font(Typography.scaled(16, .medium, relativeTo: .callout))
                      .foregroundStyle(Palette.ink)
                    Pill(Text(verbatim: cred.badgeLabel), tone: cred.authType == .sshAgent ? .blue : .neutral)
                  }
                  if let fp = cred.keyFingerprint {
                    Text(verbatim: fp)
                      .font(Typography.mono(12, relativeTo: .caption))
                      .foregroundStyle(Palette.ink3)
                      .lineLimit(1)
                      .truncationMode(.middle)
                  }
                  Text("^[\(usedBy) server](inflect: true)")
                    .font(Typography.facts)
                    .foregroundStyle(Palette.faint)
                }
                Spacer()
                Text("Rotate")
                  .font(Typography.facts)
                  .foregroundStyle(Palette.primaryInk)
              }
            }
            .buttonStyle(.plain)
          }
        }
      } header: {
        CountedHeader(title: Text("Shared credentials"), count: creds.count)
      } footer: {
        FormFootnoteMark {
          Text("Private keys and passwords are encrypted in \(host.displayName)'s system keychain and never leave it.")
        }
      }
    }
    .formPage(Text("Credentials"), computer: host)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          showAdd = true
        } label: {
          Image(icon: .plus)
        }
        .accessibilityLabel("Add credential")
      }
    }
    .sheet(isPresented: $showAdd) {
      SshCredentialEditorSheet(host: host, existing: nil) {
        onRefresh()
      } onDeleted: {
        onRefresh()
      }
    }
    .sheet(item: $editing) { cred in
      SshCredentialEditorSheet(host: host, existing: cred) {
        onRefresh()
      } onDeleted: {
        onRefresh()
      }
    }
    .confirmation($confirm)
    .failureAlert($failure)
  }
}

private struct SshCredentialEditorSheet: View {
  let host: HostModel
  let existing: SshCredentialMeta?
  let onSaved: () -> Void
  let onDeleted: () -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var name: String
  @State private var authType: SshAuthType
  @State private var privateKey = ""
  @State private var passphrase = ""
  @State private var password = ""
  @State private var keyFilePath: String
  @State private var agentProvider: SshAgentProvider
  @State private var agentSocketPath: String
  @State private var showKeyImporter = false
  @State private var saving = false
  @State private var confirm: Confirmation?
  @State private var failure: String?

  init(
    host: HostModel, existing: SshCredentialMeta?, onSaved: @escaping () -> Void, onDeleted: @escaping () -> Void
  ) {
    self.host = host
    self.existing = existing
    self.onSaved = onSaved
    self.onDeleted = onDeleted
    _name = State(initialValue: existing?.name ?? "")
    _authType = State(initialValue: existing?.authType ?? .managedKey)
    _keyFilePath = State(initialValue: existing?.keyFilePath ?? "")
    _agentProvider = State(initialValue: existing?.agentProvider ?? .onePassword)
    _agentSocketPath = State(initialValue: existing?.agentSocketPath ?? "")
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Credential name", text: $name)
          Picker("Type", selection: $authType) {
            Text("Managed private key").tag(SshAuthType.managedKey)
            Text("Managed password").tag(SshAuthType.managedPassword)
            Text("Key file on computer").tag(SshAuthType.keyFile)
            Text("SSH agent (1Password / system)").tag(SshAuthType.sshAgent)
          }
        }

        switch authType {
        case .managedKey:
          Section {
            TextEditor(text: $privateKey)
              .font(Typography.mono(12.5))
              .frame(minHeight: 110)
              .autocorrectionDisabled()
              .textInputAutocapitalization(.never)
            Button {
              showKeyImporter = true
            } label: {
              Label("Load key from file…", image: .fileAdd)
            }
            SecureField("Passphrase (optional)", text: $passphrase)
          } header: {
            Text(existing == nil ? "Private key (PEM / OpenSSH)" : "New private key (leave blank to keep current)")
          }
        case .managedPassword:
          Section {
            SecureField(existing == nil ? "Password" : "New password (leave blank to keep current)", text: $password)
          } header: {
            Text("Password")
          }
        case .keyFile:
          Section {
            TextField("/Users/you/.ssh/id_ed25519", text: $keyFilePath)
              .font(Typography.mono(14))
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
            SecureField("Passphrase (optional)", text: $passphrase)
          } header: {
            Text("Key file on \(host.displayName)")
          }
        case .sshAgent:
          Section {
            Picker("Agent", selection: $agentProvider) {
              Text("1Password").tag(SshAgentProvider.onePassword)
              Text("System SSH agent").tag(SshAgentProvider.system)
              Text("Custom socket").tag(SshAgentProvider.custom)
            }
            if agentProvider == .custom {
              TextField("Agent socket path", text: $agentSocketPath)
                .font(Typography.mono(14))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            }
          } header: {
            Text("SSH Agent")
          }
        }

        if let existing {
          Section {
            DestructiveRow(title: Text("Delete credential…")) {
              confirm = Confirmation(
                title: String(localized: "Delete \(existing.name)?"),
                message: String(localized: "Servers using this credential will need another credential assigned."),
                action: String(localized: "Delete")
              ) {
                Task { await deleteCredential(existing.id) }
              }
            }
          }
        }
      }
      .formPage(Text(existing == nil ? "New credential" : "Edit credential"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { Task { await save() } }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
        }
      }
      .fileImporter(isPresented: $showKeyImporter, allowedContentTypes: [.data, .plainText]) { result in
        if let url = try? result.get() {
          let accessed = url.startAccessingSecurityScopedResource()
          defer { if accessed { url.stopAccessingSecurityScopedResource() } }
          if let text = try? String(contentsOf: url, encoding: .utf8) {
            privateKey = text
          }
        }
      }
      .confirmation($confirm)
      .failureAlert($failure)
    }
  }

  private func save() async {
    saving = true
    defer { saving = false }
    do {
      _ = try await host.client.upsertSshCredential(
        SshCredentialUpsertInput(
          id: existing?.id,
          name: name.trimmingCharacters(in: .whitespacesAndNewlines),
          authType: authType,
          privateKey: privateKey.isEmpty ? nil : privateKey,
          passphrase: passphrase.isEmpty ? nil : passphrase,
          password: password.isEmpty ? nil : password,
          keyFilePath: keyFilePath.isEmpty ? nil : keyFilePath,
          agentProvider: authType == .sshAgent ? agentProvider : nil,
          agentSocketPath: agentSocketPath.isEmpty ? nil : agentSocketPath))
      onSaved()
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }

  private func deleteCredential(_ id: String) async {
    do {
      _ = try await host.client.deleteSshCredential(id)
      onDeleted()
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }
}

// MARK: SSH Audit Log Page

struct SshAuditPage: View {
  let host: HostModel
  var initialQuery = ""

  @State private var query = ""
  @State private var selectedAction: SshAuditAction?
  @State private var records: [SshAuditRecord] = []
  @State private var loading = true
  @State private var exportURL: URL?
  @State private var exporting = false
  @State private var failure: String?

  private static let filterChoices: [(action: SshAuditAction?, title: String)] = [
    (nil, String(localized: "All events")),
    (.exec, String(localized: "Command")),
    (.readFile, String(localized: "Read file")),
    (.blocked, String(localized: "Blocked / alert")),
    (.grant, String(localized: "Access granted")),
    (.portForward, String(localized: "Port forward")),
    (.revoke, String(localized: "Lease revoked")),
  ]

  private var groupedDays: [(title: String, items: [SshAuditRecord])] {
    let calendar = Calendar.current
    var buckets: [(Date, [SshAuditRecord])] = []
    for record in records {
      let date = Date(timeIntervalSince1970: record.timestamp / 1000)
      let start = calendar.startOfDay(for: date)
      if let idx = buckets.firstIndex(where: { $0.0 == start }) {
        buckets[idx].1.append(record)
      } else {
        buckets.append((start, [record]))
      }
    }
    return buckets.map { day, items in
      let title: String =
        if calendar.isDateInToday(day) {
          String(localized: "Today")
        } else if calendar.isDateInYesterday(day) {
          String(localized: "Yesterday")
        } else {
          day.formatted(date: .abbreviated, time: .omitted)
        }
      return (title, items)
    }
  }

  var body: some View {
    Form {
      Section {
        SearchField(prompt: Text("Search commands, servers, agents"), text: $query)
      }
      .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

      Section {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(Array(Self.filterChoices.enumerated()), id: \.offset) { _, choice in
              let active = selectedAction == choice.action
              Button(choice.title) {
                selectedAction = choice.action
                Task { await load() }
              }
              .buttonStyle(active ? .primary(.small, pill: true) : .secondary(.small, pill: true))
            }
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 4)
        }
        .formBareRow()
      }

      if loading && records.isEmpty {
        Section {
          HStack(spacing: 10) {
            DotMatrix(phase: .think, size: 14, tint: Palette.ink3)
            Text("Loading audit log…").foregroundStyle(Palette.ink3)
          }
        }
      } else if records.isEmpty {
        Section {
          Text("No SSH audit events match your filter.")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
      } else {
        ForEach(groupedDays, id: \.title) { group in
          Section {
            ForEach(group.items) { record in
              SshAuditRow(record: record)
            }
          } header: {
            Text(verbatim: group.title)
          }
        }
      }
    }
    .formPage(Text("Audit log"), computer: host, density: .compact)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        if let exportURL {
          ShareLink(item: exportURL) {
            Image(icon: .share)
          }
        } else {
          Button {
            Task { await prepareExport() }
          } label: {
            if exporting {
              ProgressView().controlSize(.small)
            } else {
              Image(icon: .share)
            }
          }
          .disabled(exporting)
          .accessibilityLabel("Export JSONL")
        }
      }
    }
    .onAppear {
      if query.isEmpty && !initialQuery.isEmpty { query = initialQuery }
    }
    .task(id: "\(query)|\(selectedAction?.rawValue ?? "")") {
      await load()
    }
    .failureAlert($failure)
  }

  private func load() async {
    loading = true
    defer { loading = false }
    do {
      let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
      records = try await host.client.querySshAudit(
        SshAuditQuery(action: selectedAction, query: trimmed.isEmpty ? nil : trimmed, limit: 200))
    } catch {
      failure = error.localizedDescription
    }
  }

  private func prepareExport() async {
    exporting = true
    defer { exporting = false }
    do {
      let jsonl = try await host.client.exportSshAudit()
      let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("kettu-ssh-audit-\(Int(Date.now.timeIntervalSince1970)).jsonl")
      try jsonl.write(to: file, atomically: true, encoding: .utf8)
      exportURL = file
    } catch {
      failure = error.localizedDescription
    }
  }
}

private struct SshAuditRow: View {
  let record: SshAuditRecord

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Pill(Text(verbatim: record.action.label), tone: record.ok ? record.action.tone : .bad)
        if !record.servers.isEmpty {
          Text(verbatim: record.servers.joined(separator: ", "))
            .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
        }
        Spacer(minLength: 4)
        Text(Date(timeIntervalSince1970: record.timestamp / 1000), format: .dateTime.hour().minute())
          .font(Typography.facts)
          .foregroundStyle(Palette.faint)
          .monospacedDigit()
      }
      if let cmd = record.command, !cmd.isEmpty {
        Text(verbatim: cmd)
          .font(Typography.mono(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
          .lineLimit(2)
      } else if let path = record.path, !path.isEmpty {
        Text(verbatim: path)
          .font(Typography.mono(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
      } else if !record.summary.isEmpty {
        Text(verbatim: record.summary)
          .font(Typography.facts)
          .foregroundStyle(Palette.ink2)
          .lineLimit(2)
      }
      if !record.agentName.isEmpty {
        Text(verbatim: record.agentName)
          .font(Typography.facts)
          .foregroundStyle(Palette.faint)
      }
    }
    .padding(.vertical, 2)
  }
}

// MARK: Helpers

extension SshAuthType {
  var displayLabel: String {
    switch self {
    case .managedKey: String(localized: "Managed private key")
    case .managedPassword: String(localized: "Managed password")
    case .keyFile: String(localized: "Key file on computer")
    case .sshAgent: String(localized: "SSH agent")
    }
  }
}

extension SshCredentialMeta {
  var badgeLabel: String {
    switch authType {
    case .managedKey, .managedPassword: String(localized: "Keychain isolated")
    case .keyFile: String(localized: "Key file")
    case .sshAgent:
      switch agentProvider {
      case .onePassword: "1Password"
      case .system: String(localized: "System agent")
      case .custom, nil: String(localized: "SSH agent")
      }
    }
  }
}

extension SshAuditAction {
  var label: String {
    switch self {
    case .grant: String(localized: "Granted")
    case .revoke: String(localized: "Revoked")
    case .readFile: String(localized: "Read file")
    case .exec: String(localized: "Command")
    case .listPorts: String(localized: "List ports")
    case .portForward: String(localized: "Port forward")
    case .blocked: String(localized: "Blocked")
    }
  }

  var tone: Tone {
    switch self {
    case .blocked: .bad
    case .grant: .ok
    case .revoke: .warn
    case .portForward: .blue
    default: .neutral
    }
  }
}
