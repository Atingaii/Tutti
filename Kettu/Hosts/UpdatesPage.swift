import KettuKit
import SwiftUI

/// Updates on every computer at once: Kettu's own, each agent's once for all the computers that
/// can take it, and how they go from now on. A computer's row opens its own updates in full.
struct UpdatesPage: View {
  @Environment(AppModel.self) private var app
  @State private var confirm: Confirmation?
  @State private var failure: String?

  private var fleet: FleetUpdateModel { app.fleetUpdates }
  private var hosts: [HostModel] { app.hosts.filter(\.isMine) }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 5)) { context in
      let summary = fleet.summary(for: hosts, now: context.date)
      let digest = UpdatesDigest(hosts)
      Form {
        if hosts.isEmpty {
          Section { Text("No computers yet.").foregroundStyle(Palette.ink3) }
        } else {
          computers(summary)
          agents(digest.agents)
          fromNowOn
        }
      }
      .formPage(
        Text("Updates"),
        subtitle: hosts.count > 1 ? Text("All computers") : Text(verbatim: hosts.first?.displayName ?? "")
      )
      .safeAreaInset(edge: .bottom, spacing: 0) { bar(summary, digest) }
      .ignoresSafeArea(.keyboard, edges: .bottom)
    }
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          Task { await check() }
        } label: {
          if fleet.checkingAll {
            DotMatrix(phase: .fetch, size: 15, tint: Palette.ink)
          } else {
            Image(icon: .refresh)
          }
        }
        .disabled(fleet.checkingAll || !hosts.contains { $0.state.isConnected })
        .accessibilityLabel("Check for updates")
      }
    }
    .refreshable { await check() }
    .task { fleet.bind(hosts: hosts) }
    .confirmation($confirm)
    .failureAlert($failure)
  }

  private func check() async {
    await fleet.checkAll(hosts: hosts)
    await withTaskGroup(of: Void.self) { group in
      for host in hosts where host.state.isConnected {
        let client = host.client
        group.addTask { _ = try? await client.checkAgentUpdates() }
      }
    }
  }

  // MARK: Kettu

  private func computers(_ summary: FleetUpdateSummary) -> some View {
    Section {
      ForEach(summary.primaryHosts + summary.skippedHosts) { item in
        if let host = app.host(item.id) { FleetHostRow(item: item, host: host) }
      }
    } header: {
      HStack {
        if let version = summary.highestTargetVersion {
          Text("Tutti \(version)")
          Spacer(minLength: 8)
          if let notes = URL(string: "https://github.com/Atingaii/Tutti/releases/tag/v\(version)") {
            Link(destination: notes) {
              Text("What’s new").font(Typography.scaled(14, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.primaryInk)
            }
          }
        } else {
          Text("Tutti")
        }
      }
    }
  }

  // MARK: Agents

  @ViewBuilder private func agents(_ offers: [AgentOffer]) -> some View {
    if !offers.isEmpty {
      Section {
        ForEach(offers) { offer in
          HStack(spacing: 12) {
            Label {
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "\(offer.name) \(offer.version)").lineLimit(1)
                Text(verbatim: offer.note).font(Typography.facts)
                  .foregroundStyle(offer.error == nil ? Palette.ink3 : Palette.dangerStrong).lineLimit(2)
              }
            } icon: {
              AgentMark(offer.mark, size: 21)
            }
            Spacer(minLength: 8)
            if offer.updating {
              DotMatrix(phase: .chase, size: 15, tint: Palette.ink3)
            } else if offer.waiting {
              Text("Waiting").font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
            } else {
              Button(offer.error == nil ? "Update" : "Retry") { ask([offer]) }.buttonStyle(.primary(.small))
            }
          }
          .contextMenu {
            Button {
              Task {
                for host in offer.hosts { try? await HarnessUpdates.of(host).skip(offer.agentIds[host.id] ?? "") }
              }
            } label: {
              Label("Skip this version", image: .skip)
            }
          }
        }
      } header: {
        Text("Agents")
      }
    }
  }

  /// Names what will be updated and where; each then waits for its own running sessions.
  private func ask(_ offers: [AgentOffer]) {
    guard let first = offers.first else { return }
    let names = offers.map { "\($0.name) \($0.version)" }.formatted(.list(type: .and))
    let places = Set(offers.flatMap { $0.hosts.map(\.displayName) }).sorted().formatted(.list(type: .and))
    let commands = Set(offers.compactMap(\.command)).sorted()
    let message =
      String(localized: "On \(places). Each waits for its running sessions to end.")
      + (commands.isEmpty ? "" : "\n\n" + commands.joined(separator: "\n"))
    confirm = Confirmation(
      title: offers.count == 1
        ? String(localized: "Update \(first.name) to \(first.version)?") : String(localized: "Update \(names)?"),
      message: message, action: String(localized: "Update"), destructive: false
    ) { start(offers) }
  }

  private func start(_ offers: [AgentOffer]) {
    for host in hosts {
      let ids = offers.filter { $0.hosts.contains { $0.id == host.id } }.compactMap { $0.agentIds[host.id] }
      if !ids.isEmpty { HarnessUpdates.of(host).request(ids) }
    }
  }

  // MARK: From now on

  @ViewBuilder private var fromNowOn: some View {
    let able = hosts.filter { $0.state.isConnected && $0.admin.details?.updates != false && $0.admin.settings != nil }
    Section {
      PopButton {
        FleetUpdateStrategy.allCases.map { option in
          .row(Self.name(option), on: fleet.strategy == option) { fleet.strategy = option }
        }
      } label: {
        LabeledContent {
          MenuValue(text: Text(verbatim: Self.name(fleet.strategy)))
        } label: {
          Text("While sessions are running").foregroundStyle(Palette.ink)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if !able.isEmpty {
        Toggle(
          "Update by itself",
          isOn: Binding(
            get: { able.allSatisfy { ["download", "restart"].contains($0.admin.settings?.updates.automatic) } },
            set: { on in change(able) { HostSettingsPatch().automaticUpdates(on ? "download" : "notify") } }))
        let channels = able.filter { $0.admin.settings?.updates.channel != nil }
        if !channels.isEmpty {
          let beta = channels.allSatisfy { $0.admin.settings?.updates.channel == "beta" }
          PopButton {
            [
              .row(String(localized: "Stable"), on: !beta) {
                change(channels) { HostSettingsPatch().updateChannel("stable") }
              },
              .row(String(localized: "Beta"), on: beta) {
                change(channels) { HostSettingsPatch().updateChannel("beta") }
              },
            ]
          } label: {
            LabeledContent {
              MenuValue(text: beta ? Text("Beta") : Text("Stable"))
            } label: {
              Text("Channel").foregroundStyle(Palette.ink)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
    } header: {
      Text("From now on")
    } footer: {
      FormFootnoteMark {
        if hosts.count > 1 {
          Text("For every computer that is online. One with unsaved files is never restarted by itself.")
        } else {
          Text("A computer with unsaved files is never restarted by itself.")
        }
      }
    }
  }

  static func name(_ strategy: FleetUpdateStrategy) -> String {
    switch strategy {
    case .whenIdle: String(localized: "Wait until idle")
    case .now: String(localized: "Restart now")
    case .downloadOnly: String(localized: "Only download")
    }
  }

  private func change(_ hosts: [HostModel], _ patch: @escaping () -> HostSettingsPatch) {
    Task {
      for host in hosts {
        do { try await host.admin.update(patch()) } catch { failure = error.localizedDescription }
      }
    }
  }

  // MARK: The bar

  @ViewBuilder private func bar(_ summary: FleetUpdateSummary, _ digest: UpdatesDigest) -> some View {
    let waiting = digest.agents.filter { !$0.updating && !$0.waiting }
    if summary.triggerableCount + waiting.count > 1 {
      GlassBar {
        Button {
          Task { await fleet.startUpdateAll(hosts: hosts) }
          start(waiting)
        } label: {
          Text("Update all")
        }
        .buttonStyle(.primary(.large, fill: true, pill: true))
      }
    } else if fleet.batchActive && summary.activeCount + summary.waitingIdleCount > 0 {
      GlassBar {
        Button("Cancel remaining") { Task { await fleet.cancelRemaining(hosts: hosts) } }
          .buttonStyle(.secondary(.large, fill: true, pill: true))
      }
    } else if summary.overallPhase == .done {
      GlassBar {
        Button {
          fleet.dismissCompleted(hosts: hosts)
        } label: {
          Text("Done")
        }
        .buttonStyle(.secondary(.large, fill: true, pill: true))
      }
    }
  }
}

// MARK: - What is on offer

/// An agent's newer version, with every computer that can take it.
struct AgentOffer: Identifiable {
  let name: String
  let version: String
  /// Any of its agents' ids, for its mark.
  let mark: String
  let command: String?
  var hosts: [HostModel]
  /// The harness's agent id on each computer.
  var agentIds: [String: String]
  var updating = false
  var waiting = false
  var error: String?

  var id: String { "\(name) \(version)" }

  /// "MacBook Pro, build-box", or why the last try failed.
  var note: String { error ?? hosts.map(\.displayName).formatted(.list(type: .and, width: .narrow)) }
}

/// What there is to update across the computers, in a few words for a row's end.
struct UpdatesDigest {
  private(set) var agents: [AgentOffer] = []
  /// The newest Kettu a computer can take, and how many can.
  private(set) var kettu: (version: String, count: Int)?

  @MainActor init(_ hosts: [HostModel]) {
    for host in hosts where host.isMine && host.state.isConnected {
      let queue = HarnessUpdates.of(host)
      for status in host.harnessStatuses where status.uninstalled != true && status.updateSkipped != true {
        guard let offer = HarnessOffer(status) else { continue }
        let updating =
          status.task?.kind == "update" && status.task?.state == "running" || queue.queued.contains(status.id)
        let waiting = queue.waiting.contains(status.id)
        let error = status.task?.state == "failed" ? status.task?.error : queue.errors[status.id]
        if let index = agents.firstIndex(where: { $0.name == offer.name && $0.version == offer.to }) {
          agents[index].hosts.append(host)
          agents[index].agentIds[host.id] = status.id
          agents[index].updating = agents[index].updating || updating
          agents[index].waiting = agents[index].waiting || waiting
          agents[index].error = agents[index].error ?? error
        } else {
          agents.append(
            AgentOffer(
              name: offer.name, version: offer.to, mark: status.id, command: offer.command, hosts: [host],
              agentIds: [host.id: status.id], updating: updating, waiting: waiting, error: error))
        }
      }
      if let version = host.kettuOffer {
        let newest = kettu.map {
          FleetUpdateCoordinator.compareVersions(version, $0.version) > 0 ? version : $0.version
        }
        kettu = (newest ?? version, (kettu?.count ?? 0) + 1)
      }
    }
  }

  var count: Int { agents.count + (kettu?.count ?? 0) }

  /// "Kettu 0.1.61 and 2 agents"; nil while there is nothing.
  var summary: Text? {
    let agents = agents.isEmpty ? nil : Inflected.text("^[\(agents.count) agent](inflect: true)")
    return switch (kettu, agents) {
    case (let kettu?, let agents?): Text("Tutti \(kettu.version) and \(agents)")
    case (let kettu?, nil): Text("Tutti \(kettu.version)")
    case (nil, let agents?): Text(verbatim: agents)
    case (nil, nil): nil
    }
  }
}

// MARK: - A computer

/// A computer's own Kettu update in one row, with what it needs from the user under it.
private struct FleetHostRow: View {
  let item: FleetHostSnapshot
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var copied = false

  private var fleet: FleetUpdateModel { app.fleetUpdates }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Button {
        app.open(.manage(host.id, .updates))
      } label: {
        HStack(spacing: 12) {
          Label {
            VStack(alignment: .leading, spacing: 1) {
              Text(verbatim: item.name).foregroundStyle(Palette.ink).lineLimit(1)
              note.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(2).monospacedDigit()
            }
          } icon: {
            HostIcon(host.info, size: 20)
          }
          Spacer(minLength: 0)
          end
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      detail
    }
  }

  /// "From 0.1.60 · 2 sessions running", "Up to date · 0.1.61", "Updates when it is back".
  private var note: Text {
    switch item.skipReason {
    case .offline: return Text("Updates when it is back")
    case .upToDate: return Text("Up to date · \(item.currentVersion)")
    case .development: return Text("Development build")
    case .packageManager: return Text("Updated by its package manager")
    case .linkOnly: return Text("Download it on the computer")
    case .manualDaemon: return Text("Run kettu update there")
    case nil: break
    }
    switch item.phase {
    case .updated: return Text("Now on \(item.currentVersion)")
    case .upToDate: return Text("Up to date · \(item.currentVersion)")
    default: break
    }
    if item.busySessions > 0 {
      return Text(
        LocalizedStringResource(
          "Updates from a version while sessions run",
          defaultValue:
            "From \(item.currentVersion) · \(Inflected.text("^[\(item.busySessions) session](inflect: true) running"))"
        ))
    }
    return Text(LocalizedStringResource("Updates from a version", defaultValue: "From \(item.currentVersion)"))
  }

  @ViewBuilder private var end: some View {
    switch item.phase {
    case .available:
      Button("Update") { Task { await fleet.updateOne(host: host, joinBatch: true) } }.buttonStyle(.primary(.small))
    case .ready:
      Button("Restart") { Task { await fleet.restartNow(host: host) } }.buttonStyle(.primary(.small))
    case .failed:
      Button("Retry") { Task { await fleet.updateOne(host: host, joinBatch: true) } }.buttonStyle(.primary(.small))
    case .downloading(let percent):
      HStack(spacing: 6) {
        DotMatrix(phase: .chase, size: 13, tint: Palette.ink3)
        Text(verbatim: "\(percent)%").monospacedDigit()
      }
      .modifier(EndWords())
    case .waitingForIdle: Text("Waiting").modifier(EndWords())
    case .awaitingConfirmation: Pill(item.unsavedFiles > 0 ? Text("Unsaved files") : Text("Needs you"), tone: .fox)
    case .awaitingHostConfirmation: Pill(Text("Confirm there"), tone: .fox)
    case .restarting:
      HStack(spacing: 6) {
        DotMatrix(phase: .chase, size: 13, tint: Palette.ink3)
        Text("Restarting…")
      }
      .modifier(EndWords())
    case .updated: Image(icon: .check).font(Typography.icon(17, .semibold)).foregroundStyle(Palette.success)
    case .checking: DotMatrix(phase: .think, size: 13, tint: Palette.ink3)
    case .skipped, .upToDate, .unknown:
      if item.skipReason == .offline {
        Text("Offline").modifier(EndWords())
      } else if let command = item.manualCommand {
        Button {
          UIPasteboard.general.string = command
          copied = true
        } label: {
          Label(copied ? "Copied" : "Copy command", image: copied ? .check : .copy)
        }
        .buttonStyle(.secondary(.small))
      }
    }
  }

  private struct EndWords: ViewModifier {
    func body(content: Content) -> some View {
      content.font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
    }
  }

  @ViewBuilder private var detail: some View {
    switch item.phase {
    case .downloading(let percent): LimitBar(share: Double(percent) / 100, fill: Palette.control, height: 5)
    case .waitingForIdle:
      ask(Text("Restarts by itself once ^[\(max(item.busySessions, 1)) session](inflect: true) finish.")) {
        Button("Restart now") { Task { await fleet.restartNow(host: host) } }.buttonStyle(.secondary(.small))
      }
    case .awaitingHostConfirmation:
      ask(Text("\(item.name) shows a system prompt. Approve it there to finish.")) {}
    case .awaitingConfirmation:
      if let request = item.confirmation {
        if !request.canAnswer(deviceId: app.deviceId) {
          ask(Text("Waiting for an answer on \(request.initiator.deviceName ?? item.name).")) {}
        } else if item.unsavedFiles > 0 {
          ask(
            Text(
              "\(item.name) has ^[\(item.unsavedFiles) unsaved file](inflect: true). Save on the computer first, skip it, or restart without saving."
            )
          ) {
            if request.allowsNow {
              Button("Restart without saving") { answer(request, .now) }.buttonStyle(.danger(.small))
            }
            Button("Skip") { Task { await fleet.skip(host: host) } }.buttonStyle(.secondary(.small))
          }
        } else {
          ask(Text("Work is still running on \(item.name).")) {
            if request.allowsWhenIdle {
              Button("Wait until idle") { answer(request, .whenIdle) }.buttonStyle(.primary(.small))
            }
            if request.allowsNow {
              Button("Restart now") { answer(request, .now) }.buttonStyle(.secondary(.small))
            }
          }
        }
      }
    case .restarting where item.restartTimedOut:
      ask(Text("Taking longer than usual. Check \(item.name) for a system prompt.")) {
        Button("Reconnect") { host.retry() }.buttonStyle(.secondary(.small))
      }
    case .failed:
      Text(verbatim: item.error.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "The update failed."))
        .font(Typography.facts).foregroundStyle(Palette.dangerStrong)
    default: EmptyView()
    }
  }

  private func answer(_ request: HostUpdateStatus.ConfirmationRequest, _ action: UpdateConfirmationAction) {
    Task { await fleet.confirm(host: host, requestId: request.requestId, action: action) }
  }

  private func ask<Buttons: View>(_ words: Text, @ViewBuilder buttons: () -> Buttons) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      words.font(Typography.facts).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 8) { buttons() }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

extension HostModel {
  /// The newer Kettu this computer can take, downloaded or not; nil when put off or up to date.
  var kettuOffer: String? {
    guard let updates = adminIfCreated?.updates else { return nil }
    switch updates.state {
    case .ready(let version, _), .available(let version, _, _):
      return updates.dismissed == version ? nil : version
    default: return nil
    }
  }
}

/// What a page does as a whole, floating over its end on glass.
struct GlassBar<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    HStack(spacing: 8) { content }
      .padding(5)
      .frame(minHeight: 56)
      .kettuGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
      .frame(maxWidth: 560)
      .padding(.horizontal, 16)
      .padding(.top, 8)
      .padding(.bottom, 4)
      .frame(maxWidth: .infinity)
  }
}
