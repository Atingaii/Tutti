import KettuKit
import SwiftUI

/// A computer's MCP library as its MCP servers tab and server pages show it: what discovery found
/// in the agents' and apps' files, each server's last check, and the terminal and apps rows. The
/// computer carries out every change; this keeps what it last said.
@Observable
@MainActor
final class McpLibrary {
  let host: HostModel

  private(set) var discovery: McpDiscovery?
  private(set) var discoveryFailed = false
  private(set) var discovering = false
  private(set) var checks: [String: McpCheck] = [:]
  private(set) var terminal: [McpTerminalRow]?
  private(set) var terminalFailed = false
  /// Each library server's tools that changed since the user accepted them, by server.
  private(set) var toolChanges: [String: McpToolChanges] = [:]

  private static var all: [String: McpLibrary] = [:]

  /// The computer's library, the same for every screen.
  static func of(_ host: HostModel) -> McpLibrary {
    if let library = all[host.id], library.host === host { return library }
    let library = McpLibrary(host: host)
    all[host.id] = library
    return library
  }

  private init(host: HostModel) {
    self.host = host
  }

  private var client: HostClient { host.client }

  /// Reads everything once, then follows what the computer says changed.
  func follow() async {
    async let a: Void = loadDiscovery()
    async let b: Void = loadChecks()
    async let c: Void = loadTerminal()
    async let d: Void = loadToolChanges()
    _ = await (a, b, c, d)
    for await event in host.events() {
      if let change = McpToolsChange(event: event) {
        toolChanges[change.serverId] = change.changes.flatMap { $0.count > 0 ? $0 : nil }
        continue
      }
      switch event["type"]?.stringValue {
      case "market.discoveryChanged":
        async let d: Void = loadDiscovery()
        async let t: Void = loadTerminal()
        _ = await (d, t)
      case "market.mcpCheckChanged":
        if let id = event["serverId"]?.stringValue, let check = try? event["check"]?.decode(as: McpCheck.self) {
          checks[id] = check
        }
      default: break
      }
    }
  }

  func loadDiscovery() async {
    discovering = true
    defer { discovering = false }
    do {
      discovery = try await client.discoverMcp()
      discoveryFailed = false
    } catch {
      discoveryFailed = true
    }
  }

  func loadChecks() async {
    if let read = try? await client.mcpChecks() { checks = read }
  }

  func loadTerminal() async {
    do {
      terminal = try await client.mcpTerminal()
      terminalFailed = false
    } catch {
      terminalFailed = true
    }
  }

  func loadToolChanges() async {
    guard let read = try? await client.mcpToolChanges() else { return }
    toolChanges = Dictionary(read.filter { $0.count > 0 }.map { ($0.serverId, $0) }, uniquingKeysWith: { a, _ in a })
  }

  // MARK: What the tab shows

  /// The rows of Found elsewhere, as the desktop picks them.
  var found: [McpDiscoveryRow] { (discovery?.servers ?? []).filter(\.listedAsFound) }

  /// The servers the notice counts: found since the user last looked.
  var fresh: [McpDiscoveryRow] { (discovery?.servers ?? []).filter(\.isNew) }

  /// The state a library row shows: its check, or that its sign-in waits.
  func state(of server: MarketServer, connection: MarketConnection?) -> McpCheck? {
    McpCheck.shown(check: checks[server.id], oauth: server.spec.oauthFlow != nil, connection: connection)
  }

  // MARK: Changes, carried out on the computer

  func dismissNotice() async {
    guard let id = discovery?.notice else { return }
    try? await client.dismissMcpNotice(id)
    await loadDiscovery()
  }

  /// Asks the computer to check a server again; its state follows in `market.mcpCheckChanged`.
  func check(_ serverId: String) async throws {
    checks[serverId] = .checking
    do {
      try await client.checkMcp(serverId)
    } catch {
      checks[serverId] = nil
      throw error
    }
  }
}

/// Where a file's server came from, in words: the agent's name, the app's, or Project.
@MainActor
enum McpWords {
  static func owner(agentId: String?, app: String?, host: HostModel) -> String {
    if let agentId { return host.agentName(agentId) }
    return app ?? String(localized: "Project")
  }

  /// The owners of some files, each once, in order.
  static func owners(_ sources: [McpDiscoverySource], host: HostModel) -> [String] {
    var seen: Set<String> = []
    return sources.map { owner(agentId: $0.agentId, app: $0.app, host: host) }.filter { seen.insert($0).inserted }
  }

  /// A target's name: the agent's, or the app's.
  static func target(_ target: String, host: HostModel) -> String {
    if let app = McpTerminalApps.app(of: target) { return McpTerminalApps.names[app] ?? app }
    return host.agentName(target)
  }

  /// "Command", "Streamable HTTP" or "SSE".
  static func transport(_ spec: McpSpec) -> String {
    guard spec.isRemote else { return String(localized: "Command") }
    return spec.transport == "sse" ? String(localized: "SSE") : String(localized: "Streamable HTTP")
  }

  /// A path with its home folder as `~`.
  static func short(_ path: String) -> String { InstalledList.homeShort(path) }

  /// Why a file could not be read, as the desktop says it.
  static func fileReason(_ reason: String, line: Int?) -> String {
    switch reason {
    case "permission": String(localized: "Permission denied")
    case "not-file": String(localized: "This path is not a regular file")
    case "too-large": String(localized: "File is too large")
    case "invalid-json":
      line.map { String(localized: "Invalid JSON at line \($0)") } ?? String(localized: "Invalid JSON")
    case "invalid-toml": String(localized: "Invalid TOML")
    case "invalid-yaml": String(localized: "Invalid YAML")
    case "invalid-server": String(localized: "An MCP entry has an invalid format")
    default: String(localized: "Could not open or read the file")
    }
  }

  /// A check's state in words: Connected, Idle, Needs sign-in, or why it failed.
  static func state(_ check: McpCheck?, spec: McpSpec) -> String {
    switch check {
    case .checking?: return String(localized: "Checking…")
    case .connected?: return String(localized: "Connected")
    case .needsSignIn?: return String(localized: "Needs sign-in")
    case .projectOnly?: return String(localized: "Only works in a project folder")
    case .error(let reason, let step, let seconds, let status, let detail)?:
      let host = spec.url.flatMap { URL(string: $0)?.host() } ?? ""
      switch reason {
      case "command-not-found":
        return String(localized: "Command not found: \(spec.json["command"]?.stringValue ?? "")")
      case "timeout":
        let secs = Int((seconds ?? 0).rounded())
        return String(localized: "No answer to \(stepName(step ?? "initialize")) in \(secs) s")
      case "http": return String(localized: "\(host) returned HTTP \(status ?? 0)")
      case "cannot-connect": return String(localized: "Can’t connect to \(host)")
      case "missing-variable": return String(localized: "\(detail ?? "") is not set")
      default:
        return detail.map { String(localized: "Exited after start: \($0)") }
          ?? String(localized: "Exited after start")
      }
    case nil: return String(localized: "Idle")
    }
  }

  /// What to do about a failed check.
  static func fix(_ reason: String) -> String {
    switch reason {
    case "command-not-found": String(localized: "Install the command or edit its path in Settings.")
    case "timeout":
      String(localized: "Check that the server can start and answer, or increase the wait in Settings.")
    case "http": String(localized: "Check the server address and its credentials in Settings.")
    case "cannot-connect": String(localized: "Check the address and that this computer can reach it.")
    case "missing-variable": String(localized: "Set the value in the login shell or in Settings.")
    default: String(localized: "Review the command and the environment variables in Settings.")
    }
  }

  static func stepName(_ step: String) -> String {
    switch step {
    case "start": String(localized: "Start or connect")
    case "tools": String(localized: "List tools")
    default: String(localized: "Initialize")
    }
  }

  /// "1.4 s", or "120 ms" under a tenth of a second.
  static func seconds(_ ms: Double) -> String {
    ms < 100
      ? String(localized: "\(Int(ms.rounded())) ms")
      : String(localized: "\((ms / 1000).formatted(.number.precision(.fractionLength(1)))) s")
  }

  /// A call's answer size: "41 B" under a thousand bytes, then "3.1 kB" and "1.2 MB".
  static func size(_ bytes: Int) -> String {
    let tenth = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
    if bytes < 1000 { return String(localized: "\(bytes) B") }
    return bytes < 1_000_000
      ? String(localized: "\((Double(bytes) / 1000).formatted(tenth)) kB")
      : String(localized: "\((Double(bytes) / 1_000_000).formatted(tenth)) MB")
  }

  /// A server's changed tools on its row: held back, or only changed when Kettu does not hold them.
  static func changedTag(_ changes: McpToolChanges) -> String {
    changes.guardKind == .hold
      ? String(localized: "\(changes.count) tools changed, held back")
      : String(localized: "\(changes.count) tools changed")
  }

  /// The Tools tab's line about the changes, by what Kettu does about them.
  static func changedBanner(_ changes: McpToolChanges) -> String {
    let date = Date(timeIntervalSince1970: changes.since / 1000).formatted(.dateTime.month(.abbreviated).day())
    return switch changes.guardKind {
    case .hold:
      String(localized: "\(changes.count) tools changed on \(date); agents don't get them until you accept them.")
    case .note:
      String(
        localized: "\(changes.count) tools changed on \(date). Their source is trusted, so agents already have them.")
    case .byAgent:
      String(
        localized:
          "\(changes.count) tools changed on \(date). Each agent runs this server itself, so Kettu cannot hold them back."
      )
    }
  }

  /// A tool's size in thousands of tokens' worth of bytes, as the Tools tab writes it: "0.4k".
  static func toolSize(_ bytes: Int) -> String {
    "\((Double(bytes) / 1000).formatted(.number.precision(.fractionLength(1))))k"
  }
}
