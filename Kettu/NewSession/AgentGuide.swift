import KettuKit
import SwiftUI

/// New session while the chosen computer has no agent, over the composer as on the desktop: the
/// main harnesses, each with Install, then Re-detect and Add an agent. Install runs on the computer
/// in the background; a program the user installs in a terminal opens its agent's page instead,
/// with the command to copy.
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
      VStack(alignment: .leading, spacing: 2) {
        Text("No agent yet").font(Typography.scaled(16, .semibold, relativeTo: .callout)).foregroundStyle(Palette.ink)
        Text("Install one to start. A program you installed in a terminal shows up after Re-detect.")
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.bottom, 6)
      ForEach(Array(statuses.enumerated()), id: \.element.id) { index, status in
        row(status)
          .overlay(alignment: .top) {
            if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 39) }
          }
      }
      HStack(spacing: 2) {
        Button(action: redetect) {
          Label {
            Text("Re-detect")
          } icon: {
            if detecting { ProgressView().controlSize(.mini) } else { Image(icon: .refresh) }
          }
        }
        .disabled(detecting)
        Button {
          open(.manage(host.id, .agents))
        } label: {
          Label("Add an agent…", image: .plus)
        }
        Spacer(minLength: 0)
      }
      .buttonStyle(KettuButtonStyle(kind: .ghost, size: .small))
      .padding(.leading, -9)
      .padding(.top, 5)
      .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    }
    .padding(.horizontal, 14)
    .padding(.top, 14)
    .padding(.bottom, 6)
    .kitCard(padding: nil)
    .padding(.horizontal, 16)
    .failureAlert($failure, title: "Couldn't detect the agents")
  }

  private func row(_ status: AgentStatus) -> some View {
    let failure =
      failures[status.id]
      ?? (status.task?.state == "failed" ? status.task?.error ?? String(localized: "Install failed") : nil)
    let running = status.task?.state == "running" || status.state == "installing" || installing.contains(status.id)
    let found = !running && failure == nil && Self.hasProgram(status)
    return HStack(spacing: 11) {
      MarkTile(size: .small, white: true) { OnboardingAgentMark(agent: status.id, size: 17) }
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: status.harnessName ?? status.name)
          .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
        Group {
          if found {
            Label("Found on this computer", image: .check).labelStyle(NoteLabelStyle()).foregroundStyle(Palette.success)
          } else {
            Text(failure ?? Self.about(status.id))
              .foregroundStyle(failure == nil ? Palette.ink3 : Palette.dangerStrong)
          }
        }
        .font(Typography.scaled(12.5, relativeTo: .caption))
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
      } else if !found {
        Button {
          install(status)
        } label: {
          if failure != nil {
            Label("Retry", image: .refresh)
          } else {
            Text("Install")
          }
        }
        .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
      }
    }
    .padding(.vertical, 9)
    .accessibilityElement(children: .combine)
  }

  private static func about(_ id: String) -> String {
    switch id {
    case "claude-code": String(localized: "From Anthropic. Sign in with a Claude plan or an API key.")
    case "codex": String(localized: "From OpenAI. Sign in with ChatGPT or an API key.")
    case "opencode": String(localized: "Open source. Bring any provider.")
    default: String(localized: "A small, extensible terminal agent.")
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
