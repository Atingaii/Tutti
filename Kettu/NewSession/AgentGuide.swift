import KettuKit
import SwiftUI

/// New session while the chosen computer has no agent, in the greeting's place: the main agents,
/// one found on the computer with Add and the others with Install, then Check again and the way to
/// every agent. Install runs on the computer in the background; a program the user installs in a
/// terminal opens its agent's page instead, with the command to copy.
struct AgentGuide: View {
  let host: HostModel
  let open: (AppRoute) -> Void
  @State private var detecting = false
  @State private var failure: String?
  @State private var installing: Set<String> = []
  @State private var failures: [String: String] = [:]

  /// The harnesses the guide offers, by the ids of their default agents.
  static let harnesses = ["claude-code", "codex", "opencode", "pi"]

  private var statuses: [AgentStatus] {
    Self.harnesses.compactMap { id in host.agents.first { $0.id == id } }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      PlainHead(Text("No agent on \(host.displayName) yet"))
      ForEach(statuses) { row($0) }
      HStack(spacing: 24) {
        Button(action: redetect) {
          HStack(spacing: 6) {
            Text("Check again")
            if detecting { ProgressView().controlSize(.mini) }
          }
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .disabled(detecting)
        Button {
          open(.manage(host.id, .agents))
        } label: {
          Text("Other agents…").frame(minHeight: 44).contentShape(Rectangle())
        }
      }
      .buttonStyle(.plain)
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .foregroundStyle(Palette.control)
      .padding(.leading, 52)
    }
    .failureAlert($failure, title: "Couldn't detect the agents")
  }

  private func row(_ status: AgentStatus) -> some View {
    let failure =
      failures[status.id]
      ?? (status.task?.state == "failed" ? status.task?.error ?? String(localized: "Install failed") : nil)
    let running = status.task?.state == "running" || status.state == "installing" || installing.contains(status.id)
    let found = !running && failure == nil && Self.hasProgram(status)
    return HStack(spacing: 12) {
      OnboardingAgentMark(agent: status.id, size: 24).frame(width: 24)
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: status.harnessName ?? status.name)
          .font(Typography.scaled(16, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        Group {
          if let failure {
            Text(verbatim: failure).foregroundStyle(Palette.dangerStrong)
          } else if found {
            Text("Found on this computer")
          } else {
            Text(verbatim: Self.about(status.id))
          }
        }
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 6)
      if running {
        HStack(spacing: 5) {
          ProgressView().controlSize(.mini)
          Text("Installing…")
        }
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
      } else {
        Button {
          if found { add(status) } else { install(status) }
        } label: {
          Text(found ? "Add" : failure == nil ? "Install" : "Retry")
            .foregroundStyle(found ? Palette.control : Palette.ink)
        }
        .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small, pill: true))
        .accessibilityLabel(
          found
            ? Text("Add \(status.harnessName ?? status.name)") : Text("Install \(status.harnessName ?? status.name)"))
      }
    }
    .frame(minHeight: 54)
    .padding(.horizontal, 16)
    .accessibilityElement(children: .contain)
  }

  private static func about(_ id: String) -> String {
    switch id {
    case "claude-code": String(localized: "Your Claude plan or an API key")
    case "codex": String(localized: "Your ChatGPT plan or an API key")
    default: String(localized: "Any model provider")
    }
  }

  /// Its harness's program is on the computer, even one that cannot run yet.
  static func hasProgram(_ status: AgentStatus) -> Bool {
    !["not-installed", "node-missing", "node-outdated"].contains(status.state) || status.cli?.installed != nil
  }

  /// How it is installed, as the desktop decides: the vendor's program the user installs, a
  /// package Kettu installs in the background, or requirements to set up first.
  enum InstallKind { case program, package, setup }

  static func installKind(_ status: AgentStatus) -> InstallKind? {
    let programMissing = status.state == "not-installed" && status.cli?.installed == nil
    if programMissing && !(status.installMethods ?? []).isEmpty { return .program }
    if let package = status.package, !package.installed, status.state == "available" {
      // The SDK installs itself on first use beside the user's CLI.
      return package.isSdk == true ? nil : .package
    }
    if ["not-installed", "node-missing", "node-outdated"].contains(status.state) { return .setup }
    return nil
  }

  /// Adds the default agent of a program already on the computer.
  private func add(_ status: AgentStatus) {
    failures[status.id] = nil
    installing.insert(status.id)
    Task {
      defer { installing.remove(status.id) }
      do {
        try await host.admin.update(HostSettingsPatch().addAgents([status.id]))
      } catch {
        failures[status.id] = error.localizedDescription
      }
    }
  }

  private func install(_ status: AgentStatus) {
    guard Self.installKind(status) == .package else {
      open(.manage(host.id, .agent(status.id)))
      return
    }
    failures[status.id] = nil
    installing.insert(status.id)
    Task {
      defer { installing.remove(status.id) }
      do {
        if status.uninstalled == true, let harness = status.harnessId {
          try await host.admin.update(HostSettingsPatch().reinstall(harness))
        }
        try await host.client.installAgent(status.id)
        // A harness installed from Kettu gets its default agent, as on the desktop.
        if status.registered == false { try await host.admin.update(HostSettingsPatch().addAgents([status.id])) }
      } catch {
        failures[status.id] = error.localizedDescription
      }
    }
  }

  /// Detects again and adds the default agent of every program found that has none.
  private func redetect() {
    detecting = true
    Task {
      defer { detecting = false }
      do {
        let found = try await host.client.detectedPrograms()
        let added = found.filter { id in host.agents.first { $0.id == id }?.registered == false }
        if !added.isEmpty { try await host.admin.update(HostSettingsPatch().addAgents(added)) }
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
