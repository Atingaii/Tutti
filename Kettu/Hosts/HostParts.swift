import KettuKit
import SwiftUI

extension HostRequestError {
  /// True when the connected host predates or disables this RPC method.
  var isUnsupportedMethod: Bool {
    code == "unknown_method" || code == "unavailable" || code == "not_implemented"
  }
}

// What the Hosts pages share: the pages under a host's Manage, its logo on a tile, the title bar
// that names the host, rows with a second line, and errors.

/// Which of a host's sessions its page's counts open.
enum HostSessionFilter: Hashable {
  case all, running, waiting

  func includes(_ summary: SessionSummary) -> Bool {
    switch self {
    case .all: true
    case .running: summary.status.isRunning
    case .waiting: summary.attention == .permission
    }
  }
}

/// A page under a host's Manage.
enum HostPage: Hashable {
  case agents
  case harnesses
  /// A harness's page, by its default agent's id.
  case harness(String)
  case agent(String)
  case atLimit(String)
  case addAgent
  case remote
  case device(String)
  case activity(String)
  case addDevice
  case updates
  case report
  case reportRecording(RecordedSpan)
  case advanced
  case providers
  case sshServers
  case memory
  case cloudSync
  case notifications
  /// Kettu's own commands, the owner's and the plugins'.
  case commands
  /// Instructions a session can start with.
  case roles
  /// What agents may do without asking, and what the system lets Kettu do.
  case permissions
  /// Git, GitHub, worktrees and the terminal.
  case developerTools
  case storage
  /// Sessions the agents kept outside Kettu, to bring in.
  case importSessions
  /// The relays the computer is reached through.
  case relay
  case portTunnels
  /// How this device reaches the computer, and what it is called there.
  case connection
}

/// A page under Manage, which reads what the owner manages on the host first.
struct HostManagePage: View {
  let host: HostModel
  let page: HostPage

  var body: some View {
    content.task { host.admin.start() }
  }

  @ViewBuilder private var content: some View {
    switch page {
    case .agents: AgentsPage(host: host)
    case .harnesses: HarnessesPage(host: host)
    case .harness(let id): HarnessPage(host: host, harnessId: id)
    case .agent(let id): AgentPage(host: host, agentId: id)
    case .atLimit(let id): AtLimitPage(host: host, agentId: id)
    case .addAgent: AddAgentPage(host: host)
    case .remote: RemoteControlPage(host: host)
    case .device(let id): DevicePage(host: host, deviceId: id)
    case .activity(let id): DeviceActivityPage(host: host, deviceId: id)
    case .addDevice: AddDevicePage(host: host)
    case .updates: HostUpdatesPage(host: host)
    case .report: ReportPage(host: host)
    case .reportRecording(let span): ReportPage(host: host, recordedSpan: span)
    case .advanced: AdvancedPage(host: host)
    case .providers: ModelProvidersPage(host: host)
    case .sshServers: SshServersPage(host: host)
    case .memory: HostMemoryPage(host: host)
    case .cloudSync: HostSyncPage(host: host)
    case .notifications: HostNotificationsSettingsPage(host: host)
    case .commands: HostCommandsPage(host: host)
    case .roles: RolesPage(host: host)
    case .permissions: PermissionsPage(host: host)
    case .developerTools: DeveloperToolsPage(host: host)
    case .storage: StoragePage(host: host)
    case .importSessions: ImportSessionsPage(host: host)
    case .relay: RelaySettingsPage(host: host)
    case .portTunnels: PortTunnelsPage(host: host)
    case .connection: ConnectionPage(host: host)
    }
  }
}

extension HostModel {
  /// The agents set up on the host: those that can start, removed ones left out.
  var setUpAgents: [AgentStatus] {
    let agents = agents.filter { $0.canStart && $0.uninstalled != true && $0.registered != false }
    // A harness's agents sit together, in the order the host lists the harnesses.
    var order: [String] = []
    for agent in agents where !order.contains(AgentMark.harness(agent.id)) { order.append(AgentMark.harness(agent.id)) }
    return order.flatMap { harness in agents.filter { AgentMark.harness($0.id) == harness } }
  }

  /// The sessions waiting for the user's answer.
  var waitingCount: Int { visibleSessions.count { $0.attention == .permission } }
}

extension AgentStatus {
  /// Turned off in the host's settings: it never starts, and keeps everything.
  var isOff: Bool { disabled == true }
}

/// A short dialog that names what a change costs and asks first.
struct Confirmation: Identifiable {
  let id = UUID()
  let title: String
  let message: String
  let action: String
  var destructive = true
  let run: () -> Void
}

extension View {
  /// The confirmation, when one is set, as a system alert.
  func confirmation(_ item: Binding<Confirmation?>) -> some View {
    alert(
      item.wrappedValue?.title ?? "",
      isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
      presenting: item.wrappedValue
    ) { confirmation in
      Button(confirmation.action, role: confirmation.destructive ? .destructive : nil) { confirmation.run() }
      Button("Cancel", role: .cancel) {}
    } message: { confirmation in
      Text(confirmation.message)
    }
  }

  /// An alert for a change the host refused, with its reason.
  func failureAlert(_ message: Binding<String?>, title: LocalizedStringKey = "Couldn't change it") -> some View {
    alert(
      title, isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(message.wrappedValue ?? "")
    }
  }
}

extension View {
  /// Says a folder is still on its way from the computer, which on a Mac may be asking on its own
  /// screen whether Kettu may read it, and offers to give up.
  func stillWaitingAlert(
    _ shown: Bool, host: HostModel, keepWaiting: @escaping () -> Void, cancel: @escaping () -> Void
  ) -> some View {
    alert("Still waiting for the computer", isPresented: Binding(get: { shown }, set: { _ in })) {
      Button("Keep waiting", action: keepWaiting)
      Button("Cancel", role: .cancel, action: cancel)
    } message: {
      if HostSystem(host.adminIfCreated?.details?.system ?? host.info.system) == .macOS {
        Text(
          "\(host.displayName) has not answered yet. It may be asking for permission on its screen; if so, click Allow on that computer."
        )
      } else {
        Text("\(host.displayName) has not answered yet.")
      }
    }
  }
}

/// A row that stands in while the host has not answered, or says why it could not.
struct LoadingRow: View {
  let host: HostModel

  var body: some View {
    HStack(spacing: 10) {
      if let error = host.admin.readError, host.state.isConnected {
        Image(icon: .alertCircle).foregroundStyle(Palette.dangerStrong)
        Text(error)
      } else if host.state.isConnected {
        DotMatrix(phase: .think, size: 14, tint: Palette.ink3)
        Text("Reading from \(host.displayName)…")
      } else {
        Image(icon: .unavailable).foregroundStyle(.tertiary)
        Text("Opens once \(host.displayName) is online.")
      }
    }
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A host's system as it reports it, "macOS 27.1 (arm64)", told apart into its parts.
enum SystemText {
  static func split(_ full: String) -> (system: String, arch: String?) {
    guard let open = full.lastIndex(of: "("), full.hasSuffix(")") else { return (full, nil) }
    let arch = String(full[full.index(after: open)..<full.index(before: full.endIndex)])
    return (full[..<open].trimmingCharacters(in: .whitespaces), arch)
  }

  /// "macOS 27.1 · Apple silicon".
  static func about(_ full: String) -> String {
    let (system, arch) = split(full)
    guard let arch else { return system }
    let mac = system.hasPrefix("macOS")
    let name =
      switch arch {
      case "arm64" where mac: String(localized: "Apple silicon")
      case "x64" where mac: String(localized: "Intel")
      default: arch
      }
    return "\(system) · \(name)"
  }
}

/// A localized text whose counts agree with their nouns, as `Text` does for a key, as a string.
enum Inflected {
  static func text(_ resource: LocalizedStringResource) -> String {
    String(AttributedString(localized: resource.shown).characters)
  }
}

/// Persistent tappable banner shown when one or more pairing approval sheets were collapsed with
/// "Later" and remain pending until answered or expired.
struct PendingPairingBanner: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    let cards = app.pairingRequests.dismissedCards
    if let first = cards.first {
      let target = targetNames(for: first)
      Button {
        app.pairingRequests.reopen(first)
      } label: {
        HStack(spacing: 10) {
          Circle()
            .fill(Palette.attDot)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
          Text(bannerText(count: cards.count, card: first, target: target))
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.att)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
          HStack(spacing: 3) {
            Text("Review")
              .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
            Image(icon: .chevronRight)
              .font(Typography.icon(12, .semibold))
          }
          .foregroundStyle(Palette.att)
          .fixedSize()
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(Palette.attTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Palette.attRing, lineWidth: 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(.isButton)
    }
  }

  private func targetNames(for card: PairingRequests.Card) -> String {
    let names = card.requests.compactMap { app.host($0.hostId)?.displayName }
    if names.isEmpty { return String(localized: "your computer") }
    return names.formatted(.list(type: .and))
  }

  private func bannerText(count: Int, card: PairingRequests.Card, target: String) -> AttributedString {
    let prefix =
      count == 1
      ? String(localized: "1 pending approval: ")
      : String(localized: "\(count) pending approvals: ")
    let detail = "\(card.device.name) → \(target) (\(card.formattedCode))"
    var attributed = AttributedString(prefix)
    attributed.inlinePresentationIntent = .stronglyEmphasized
    attributed.append(AttributedString(detail))
    return attributed
  }
}
