import KettuKit
import Observation
import SwiftUI

/// The SSH servers of a computer as its pages share them: what the vault holds, who holds access
/// now, what the last check of each server found, and what ran on them lately.
@Observable
final class SshServersModel {
  let host: HostModel
  private(set) var snapshot = SshVaultFullSnapshot.empty
  private(set) var leases: [SshAccessLease] = []
  private(set) var forwards: [SshPortForward] = []
  private(set) var records: [SshAuditRecord] = []
  /// What each check from this device found, newer than the server's own `lastCheck`.
  private(set) var probes: [String: SshProbeResult] = [:]
  private(set) var checking: Set<String> = []
  private(set) var loaded = false
  private(set) var unsupported = false
  var failure: String?

  init(host: HostModel) {
    self.host = host
    if let kept = host.admin.sshVault {
      snapshot = kept
      loaded = true
    }
  }

  var servers: [SshVaultServer] {
    snapshot.activeServers.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
  }

  func server(_ id: String) -> SshVaultServer? { servers.first { $0.id == id } }

  func credential(_ server: SshVaultServer) -> SshCredentialMeta? {
    server.credentialId.flatMap { id in snapshot.activeCredentials.first { $0.id == id } }
  }

  /// How many commands ran today, on one server or all of them.
  func today(on alias: String? = nil) -> Int {
    records.count { record in
      Calendar.current.isDateInToday(Date(timeIntervalSince1970: record.timestamp / 1000))
        && (alias.map(record.servers.contains) ?? true)
    }
  }

  // MARK: State

  /// How a server is now.
  enum Health: Equatable {
    case unknown, ready(ms: Int?), gitOnly
    /// It waits for the owner: its key is new or another one.
    case newKey, changedKey
    case failed(String)

    var needsYou: Bool {
      switch self {
      case .newKey, .changedKey, .failed: true
      case .unknown, .ready, .gitOnly: false
      }
    }
  }

  func health(_ server: SshVaultServer) -> Health {
    if let probe = probes[server.id] {
      switch probe.status {
      case .verified: return .ready(ms: probe.latencyMs)
      case .gitOnly: return .gitOnly
      case .newFingerprint: return .newKey
      case .mismatch: return .changedKey
      case .authFailed: return .failed(String(localized: "It refused the sign-in"))
      case .unreachable: return .failed(String(localized: "It can't be reached"))
      case .error: return .failed(probe.error ?? String(localized: "It can't be reached"))
      }
    }
    guard let check = server.lastCheck else { return server.hostKey == nil ? .newKey : .unknown }
    switch check.status {
    case "ready": return .ready(ms: check.latencyMs.map { Int($0) })
    case "git_only": return .gitOnly
    case "new_host_key": return .newKey
    case "host_key_changed": return .changedKey
    case "signin_failed": return .failed(String(localized: "It refused the sign-in"))
    default: return .failed(String(localized: "It can't be reached"))
    }
  }

  // MARK: Reading

  func load() async {
    guard host.state.isConnected else { return }
    do {
      async let snap = host.client.sshVaultDetails()
      async let held = host.client.listSshLeases()
      async let open = host.client.listSshForwards()
      async let ran = host.client.querySshAudit(SshAuditQuery(limit: 200))
      snapshot = try await snap
      leases = (try? await held) ?? []
      forwards = (try? await open) ?? []
      records = (try? await ran) ?? []
      loaded = true
      unsupported = false
    } catch let error as HostRequestError where error.isUnsupportedMethod {
      unsupported = true
    } catch is CancellationError {
      return
    } catch {
      failure = error.localizedDescription
    }
  }

  func follow() async {
    await load()
    for await event in host.events() {
      let type = event["type"]?.stringValue
      if type == "sshVault.changed" || type == "ssh.leases" { await load() }
    }
  }

  // MARK: Changing

  func take(_ updated: SshVaultFullSnapshot) {
    snapshot = updated
    Task { await host.admin.refreshSshVault() }
  }

  /// Checks servers now; answers with what each said.
  @discardableResult
  func check(_ ids: [String]) async -> [SshProbeResult] {
    checking.formUnion(ids)
    defer { checking.subtract(ids) }
    do {
      let results = try await host.client.probeSshServers(ids)
      for result in results { probes[result.serverId] = result }
      return results
    } catch {
      failure = error.localizedDescription
      return []
    }
  }

  /// Trusts the key a server answered with, in place of the one it had when it changed.
  func trust(_ probe: SshProbeResult) async throws {
    guard let algorithm = probe.algorithm, let fingerprint = probe.fingerprint else { return }
    var entry = SshTrustHostKeyEntry(serverId: probe.serverId, algorithm: algorithm, fingerprint: fingerprint)
    entry.publicKeyBase64 = probe.publicKeyBase64
    entry.hostPattern = probe.hostPattern
    if probe.status == .mismatch { entry.replace = true }
    take(try await host.client.trustSshHostKeys([entry]))
    probes[probe.serverId] = nil
  }

  func setEnabled(_ on: Bool) {
    let before = snapshot.enabled
    snapshot.enabled = on
    Task {
      do {
        take(try await host.client.setSshVaultEnabled(on))
      } catch {
        snapshot.enabled = before
        failure = error.localizedDescription
      }
    }
  }

  /// Saves a server with one thing changed.
  func change(_ server: SshVaultServer, _ edit: (inout SshServerUpsertInput) -> Void) async throws {
    var input = SshServerUpsertInput(
      id: server.id, alias: server.alias, host: server.host, port: server.port, username: server.username,
      groups: server.groups, tier: server.tier, note: server.note, jumpServerId: server.jumpServerId,
      credentialId: server.credentialId)
    input.name = server.name
    edit(&input)
    let moved = input.host != server.host || input.port != server.port
    _ = try await host.client.upsertSshServer(input)
    if moved { probes[server.id] = nil }
    await load()
    await host.admin.refreshSshVault()
  }

  func remove(_ ids: [String]) async throws { take(try await host.client.deleteSshServers(ids)) }

  func end(_ lease: SshAccessLease) {
    Task {
      do {
        _ = try await host.client.revokeSshLease(leaseId: lease.id)
        withAnimation(.snappy) { leases.removeAll { $0.id == lease.id } }
        await host.admin.refreshSshVault()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  func endAll() {
    Task {
      do {
        _ = try await host.client.revokeSshLease(all: true)
        withAnimation(.snappy) { leases = [] }
        await host.admin.refreshSshVault()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  func close(_ forward: SshPortForward) {
    Task {
      do {
        _ = try await host.client.stopSshForward(id: forward.id)
        withAnimation(.snappy) { forwards.removeAll { $0.id == forward.id } }
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// An SSH address as people paste it: `root@1.2.3.4:2222`, with or without `ssh` before it.
struct SshAddress {
  var host: String
  var port: Int?
  var user: String?

  init?(pasted text: String) {
    var rest = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if rest.hasPrefix("ssh://") { rest = String(rest.dropFirst(6)) }
    if rest.hasPrefix("ssh ") { rest = String(rest.dropFirst(4)).trimmingCharacters(in: .whitespaces) }
    guard !rest.isEmpty, !rest.contains(" ") else { return nil }
    if let at = rest.lastIndex(of: "@") {
      user = String(rest[..<at])
      rest = String(rest[rest.index(after: at)...])
    }
    // More than one colon is an IPv6 address, which has no port written this way.
    let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
    if parts.count == 2, let number = Int(parts[1]), (1...65535).contains(number) {
      port = number
      rest = String(parts[0])
    }
    guard !rest.isEmpty, user != nil || port != nil else { return nil }
    host = rest
  }

  /// The short name agents call a server by: a typed one when it can be one, else made from the
  /// address, numbered when taken.
  static func alias(name: String, host: String, taken: Set<String>) -> String {
    let allowed = { (text: String) in
      text.first.map { $0.isASCII && ($0.isLetter || $0.isNumber) } == true
        && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
    }
    var base = allowed(name) ? name : String(host.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    while base.hasPrefix("-") { base.removeFirst() }
    while base.hasSuffix("-") { base.removeLast() }
    if base.isEmpty { base = "server" }
    if !taken.contains(base) { return base }
    return (2...).lazy.map { "\(base)-\($0)" }.first { !taken.contains($0) } ?? base
  }
}
