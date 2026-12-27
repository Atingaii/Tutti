import KettuKit
import SwiftUI

/// Gives a Bot a job without its chat: what to do, in which project it may touch, and what runs it.
struct BotJobDrawer: View {
  let host: HostModel
  let bot: BotView
  var sent: (BotRequest) -> Void = { _ in }

  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway

  @State private var words = ""
  /// The computer and project it works in, by the target's id and the project's path.
  @State private var computer = "__self__"
  @State private var project = ""
  /// What runs it; nil for what the Bot itself runs on.
  @State private var agent: String?
  @State private var model: String?
  @State private var worktree = false
  @State private var sending = false
  @State private var failure: String?
  /// The job as it came back when it could not start at once.
  @State private var held: BotRequest?
  @FocusState private var writing: Bool

  private var live: BotView { host.bot(bot.id) ?? bot }
  private var cap: BotPermissionCapInfo { BotPermissionCapInfo(bot: live) }
  private var trimmed: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }

  /// The computers it may use, each with the projects it may touch there.
  private var targets: [BotHostTarget] {
    BotTargetAuthorization.authorizedTargets(
      for: live, from: BotDisplay.allDiscoveredTargets(for: host, app: app), homeHostId: host.id)
  }

  private func place(in targets: [BotHostTarget]) -> (target: BotHostTarget, project: BotHostProject)? {
    let target = targets.first { $0.id == computer && !$0.projects.isEmpty } ?? targets.first { !$0.projects.isEmpty }
    guard let target, let first = target.projects.first else { return nil }
    return (target, target.projects.first { $0.path == project } ?? first)
  }

  var body: some View {
    let targets = targets
    let place = place(in: targets)
    VStack(spacing: 0) {
      DrawerBar(title: Text("Give \(live.name) a job")) {
        Button(held == nil ? "Send" : "Done") {
          if held == nil { if let place { send(place) } } else { putAway() }
        }
        .buttonStyle(.primary(.regular, pill: true))
        .disabled(held == nil && (place == nil || trimmed.isEmpty || sending || !cap.canDispatch || !online))
      }
      Form {
        if let held {
          waiting(held)
        } else {
          blocker
          Section {
            TextField("What to do", text: $words, prompt: Text("What should it do?"), axis: .vertical)
              .lineLimit(4...9)
              .focused($writing)
          } footer: {
            if let failure {
              FormFootnoteMark { Text(verbatim: failure).foregroundStyle(Palette.danger) }
            }
          }
          Section {
            if let place {
              BotChoiceRow(
                title: Text("Where"), icon: .folder,
                value: targets.count > 1 ? "\(place.project.name) · \(place.target.name)" : place.project.name
              ) { places(targets, chosen: place) }
              BotChoiceRow(
                title: Text("Agent"), art: AnyView(AgentMark(agent ?? live.agentId, size: 20)),
                value: agentName(on: place.target)
              ) { agents(on: place.target) }
              .truncationMode(.head)
              Toggle(isOn: $worktree) {
                Label {
                  BotRowText(Text("In a worktree"), note: Text("On a branch of its own, away from your checkout"))
                } icon: {
                  Image(icon: .branch)
                }
              }
            } else {
              NoPlace(bot: live, host: host)
            }
          }
        }
      }
      .deskForm()
      .toggleStyle(.soft)
      .scrollDismissesKeyboard(.interactively)
    }
    .popHost()
    .drawerHeight(.half(470, tall: 720))
    .task {
      writing = true
      if online { await host.refreshBotTargets() }
    }
  }

  private var online: Bool { host.state.isConnected }

  /// Why nothing can be sent now, with what lifts it.
  @ViewBuilder private var blocker: some View {
    switch cap.dispatchBlocker {
    case .paused?:
      Section {
        HStack(spacing: 12) {
          BotRowText(Text("\(live.name) is paused"), note: Text("It takes no work until it is resumed."))
            .frame(maxWidth: .infinity, alignment: .leading)
          Button("Resume") { host.setBotPaused(live.id, paused: false) }.buttonStyle(.primary(.small)).disabled(!online)
        }
      }
    case .dailyLimitReached(let limit)?:
      Section {
        BotRowText(Text("Today’s limit is reached"), note: Text("\(limit) jobs a day. You can raise it in Limits."))
      }
    case nil:
      if !online { Section { Text("\(host.displayName) is offline.").foregroundStyle(Palette.ink3) } }
    }
  }

  @ViewBuilder private func waiting(_ request: BotRequest) -> some View {
    Section {
      if request.status == .waitingHost {
        BotRowText(
          Text("It starts when \(request.targetHostName) is back"), note: Text("You find it under Tasks until then."))
      } else {
        BotRowText(
          Text("It did not start"),
          note: Text(verbatim: request.error?.isEmpty == false ? request.error! : String(localized: "Try it again.")))
      }
      Button {
        again(request)
      } label: {
        Label("Try again", image: .refresh)
      }
      .disabled(sending || !online)
    } footer: {
      if let failure { FormFootnoteMark { Text(verbatim: failure).foregroundStyle(Palette.danger) } }
    }
  }

  private func places(
    _ targets: [BotHostTarget], chosen: (target: BotHostTarget, project: BotHostProject)
  ) -> [PopItem] {
    targets.filter { !$0.projects.isEmpty }.flatMap { target -> [PopItem] in
      let rows = target.projects.map { item in
        PopItem.row(
          item.name, icon: .folder, on: target.id == chosen.target.id && item.path == chosen.project.path
        ) {
          if target.id != chosen.target.id {
            agent = nil
            model = nil
          }
          computer = target.id
          project = item.path
        }
      }
      let name = target.online || target.isSelf ? target.name : String(localized: "\(target.name) · offline")
      return targets.count > 1 ? [.head(name)] + rows : rows
    }
  }

  /// The host whose agents and models are known here for that computer.
  private func known(_ target: BotHostTarget) -> HostModel? {
    target.isSelf ? host : target.hostId.flatMap { app.host($0) }
  }

  private func models(_ agentId: String, on target: BotHostTarget) -> [ConfigOption.Choice] {
    known(target)?.agentOptions.first { $0.agentId == agentId }?.config
      .first { $0.category == .model && !$0.isBoolean }?.choices ?? []
  }

  private func agentName(on target: BotHostTarget) -> String {
    guard let agent else { return BotDisplay.modelDisplayName(for: live, on: host) }
    let name = known(target)?.agentName(agent) ?? target.agents.first { $0.id == agent }?.name ?? agent
    guard let model else { return name }
    return known(target)?.modelTitle(model, agentId: agent).words ?? model
  }

  private func agents(on target: BotHostTarget) -> [PopItem] {
    var choices = target.agents.filter(\.ready)
    if choices.isEmpty { choices = target.agents }
    if choices.isEmpty {
      choices =
        known(target)?.agents.menuAgents.map { BotHostAgent(id: $0.id, name: $0.name, ready: true, mcp: true) }
        ?? []
    }
    let own = PopItem.row(
      String(localized: "Same as \(live.name)"), art: AgentMark(live.agentId, size: 18), on: agent == nil
    ) {
      agent = nil
      model = nil
    }
    return [own, .line]
      + choices.map { choice in
        let models = models(choice.id, on: target)
        guard !models.isEmpty else {
          return .row(choice.name, art: AgentMark(choice.id, size: 18), on: agent == choice.id) {
            agent = choice.id
            model = nil
          }
        }
        let byDefault = PopItem.row(String(localized: "Agent default"), on: agent == choice.id && model == nil) {
          agent = choice.id
          model = nil
        }
        let listed = known(target)?.modelItems(of: choice.id, on: agent == choice.id ? model : nil) {
          agent = choice.id
          model = $0
        }
        var row = PopItem.more(choice.name, [byDefault] + (listed ?? []))
        row.art = AnyView(AgentMark(choice.id, size: 18))
        row.on = agent == choice.id
        return row
      }
  }

  private func send(_ place: (target: BotHostTarget, project: BotHostProject)) {
    let job = BotDispatchParams(
      botId: live.id, targetHostId: place.target.isSelf ? nil : place.target.hostId, projectPath: place.project.path,
      title: BotTargetAuthorization.derivedTaskTitle(title: "", prompt: words), prompt: trimmed,
      agentId: agent,
      // Another agent on its default says so, or it would take over the Bot's own model.
      model: agent == nil ? nil : .some(model), worktree: worktree)
    run { try await host.dispatchBot(job) }
  }

  private func again(_ request: BotRequest) { run { try await host.retryBotRequest(request.id) } }

  private func run(_ call: @escaping () async throws -> BotRequest) {
    sending = true
    failure = nil
    Task {
      defer { sending = false }
      do {
        let request = try await call()
        if request.status == .waitingHost || request.status == .failed {
          held = request
        } else {
          sent(request)
          putAway()
        }
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  /// It may touch no project yet, with the way to give it one.
  private struct NoPlace: View {
    let bot: BotView
    let host: HostModel
    @State private var adding = false

    var body: some View {
      Button {
        adding = true
      } label: {
        Label("Add a project it may touch", image: .plus).foregroundStyle(Palette.primaryInk)
      }
      .disabled(!host.state.isConnected)
      .drawer(isPresented: $adding) {
        BotAddPlacesDrawer(host: host, name: bot.name, existing: bot.effectiveGrants) { added in
          host.editBot(bot.id) { BotChanges(grants: BotGrant.merging($0.effectiveGrants, with: added)) }
        }
      }
    }
  }
}
