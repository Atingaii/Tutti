import KettuKit
import SwiftUI

/// What the Marketplace installs in one step, on as many computers as are chosen. A plugin asks
/// for its permissions first, so it has a consent of its own.
enum MarketThing: Hashable {
  case server(CatalogServer)
  case skill(CatalogSkill)
  /// A skill listed on the Kettu Marketplace.
  case listedSkill(id: String, name: String)
  case workflow(id: String, name: String)

  var id: String {
    switch self {
    case .server(let server): "server:\(server.id)"
    case .skill(let skill): "skill:\(skill.id)"
    case .listedSkill(let id, _): "listed:\(id)"
    case .workflow(let id, _): "workflow:\(id)"
    }
  }

  var name: String {
    switch self {
    case .server(let server): server.shownTitle(locale: WorkflowLocale.code)
    case .skill(let skill): MarketText.title(skill.name)
    case .listedSkill(_, let name), .workflow(_, let name): name
    }
  }

  var spec: McpSpec? { if case .server(let server) = self { server.spec } else { nil } }

  /// A workflow picks its agents step by step, so nobody is chosen for it.
  var forAgents: Bool { if case .workflow = self { false } else { true } }

  private var isSkill: Bool {
    switch self {
    case .skill, .listedSkill: true
    default: false
    }
  }

  func takes(_ agentId: String) -> Bool { !isSkill || MarketplaceModel.takesSkills(agentId) }

  /// It asks for something before it works: a sign-in or a key.
  var asks: Bool { spec.map { $0.oauthFlow != nil || !$0.inputs.isEmpty } ?? false }

  @MainActor func installed(on model: MarketplaceModel) -> Bool {
    switch self {
    case .server(let server): model.keptServer(matching: server) != nil
    case .skill(let skill): model.keptSkill(skill.id) != nil
    case .listedSkill(let id, _): model.keptCommunitySkill(id) != nil
    case .workflow(let id, _): model.listingWorkflow(id) != nil
    }
  }

  @MainActor func busy(on model: MarketplaceModel) -> Bool {
    switch self {
    case .server(let server): model.busy.contains(server.id)
    case .skill(let skill): model.busy.contains("skill:\(skill.id)")
    case .listedSkill(let id, _): model.busy.contains("skill:\(CommunityIds.kept(id))")
    case .workflow(let id, _): model.busy.contains("community:\(id)")
    }
  }

  /// Installs it on one computer. `change` puts Change on the toast that says so.
  @MainActor @discardableResult func install(
    on model: MarketplaceModel, agents: MarketAgents = .all, values: [String: String] = [:],
    change: ((MarketSheet) -> Void)? = nil
  ) async -> Bool {
    var onChange: (@MainActor () -> Void)?
    if let change {
      onChange = { if let sheet = agentsSheet(on: model) { change(sheet) } }
    }
    switch self {
    case .server(let server):
      guard await model.installServer(server, agents: agents, values: values, onChange: onChange) else { return false }
      await model.loadCommunityInstalled(refresh: true)
      return true
    case .skill(let skill):
      return await model.installSkill(
        .catalog(id: skill.id), agents: agents, key: "skill:\(skill.id)", onChange: onChange)
    case .listedSkill(let id, _):
      return await model.installCommunitySkill(id, agents: agents, onChange: onChange)
    case .workflow(let id, let name):
      return await model.addCommunityWorkflow(id, name: name, approve: true) != nil
    }
  }

  @MainActor private func agentsSheet(on model: MarketplaceModel) -> MarketSheet? {
    switch self {
    case .server(let server): model.keptServer(matching: server).map { .serverAgents($0) }
    case .skill(let skill): model.keptSkill(skill.id).map { .skillAgents($0) }
    case .listedSkill(let id, _): model.keptCommunitySkill(id).map { .skillAgents($0) }
    case .workflow: nil
    }
  }

  /// Install as tapped: in place where there is nothing to choose, else its drawer.
  @MainActor func start(lead: MarketplaceModel, on models: [MarketplaceModel], open: @escaping (MarketSheet) -> Void) {
    let ready = models.filter { $0.host.state.isConnected && !installed(on: $0) }
    guard models.count == 1, let only = ready.first, !asks else { return open(.install(self)) }
    Task { await install(on: only, change: open) }
  }
}

/// Install: on which computers, for which agents and with what keys, then each computer's sign-in
/// in turn where the server keeps an account.
struct MarketInstallSheet: View {
  /// The computer whose catalog it was found in.
  let lead: MarketplaceModel
  let thing: MarketThing
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  @State private var hosts: Set<String>?
  @State private var everyAgent = true
  @State private var chosen: Set<String> = []
  @State private var values: [String: String] = [:]
  @State private var installing = false
  @State private var failures: [String: String] = [:]
  /// The computers left to sign in on, the one shown first.
  @State private var signIns: [String] = []
  @State private var signedIn = 0

  var body: some View {
    Group {
      if let id = signIns.first, let host = app.host(id), case .server(let server) = thing {
        let total = signedIn + signIns.count
        MarketSignInView(
          model: .of(host), server: server, kept: nil, agents: agents,
          step: total > 1 ? (signedIn + 1, total) : nil,
          next: signIns.count > 1
            ? {
              signedIn += 1
              signIns.removeFirst()
            } : nil
        )
        .id(id)
      } else {
        choose
      }
    }
    .onAppear {
      if hosts == nil {
        let open = lead.host.state.isConnected && !thing.installed(on: lead) ? [lead.host.id] : []
        hosts = Set(open.isEmpty ? pickable.prefix(1).map(\.id) : open)
      }
      chosen = Set(allAgents.map(\.id))
    }
  }

  // MARK: The choices

  private var choose: some View {
    VStack(alignment: .leading, spacing: 0) {
      DrawerBar(title: Text("Install \(thing.name)"))
      if app.hosts.count > 1 {
        DeskHeader(Text("On"))
        DeskCard { ForEach(app.hosts) { computer($0) } }
      }
      if thing.forAgents {
        DeskHeader(Text("For"))
        DeskCard {
          Button {
            withAnimation(.snappy(duration: 0.2)) { everyAgent = true }
          } label: {
            DeskRow(Text("Every agent"), icon: .layers, note: Text("New ones too")) { MarketRadio(on: everyAgent) }
          }
          Button {
            withAnimation(.snappy(duration: 0.2)) { everyAgent = false }
          } label: {
            DeskRow(Text("Only some…"), icon: .filter) { MarketRadio(on: !everyAgent) }
          }
          if !everyAgent {
            ForEach(allAgents, id: \.id) { agent($0) }
          }
        }
        .buttonStyle(DeskPressStyle())
      }
      if let inputs = thing.spec?.inputs, !inputs.isEmpty {
        DeskHeader(Text("Keys"))
        DeskCard(inset: 16) {
          ForEach(inputs, id: \.name) { input in
            MarketField(
              input: input, value: Binding(get: { values[input.name] ?? "" }, set: { values[input.name] = $0 })
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
          }
        }
      }
      if let note { DeskNote(note) }
      ForEach(failures.sorted { $0.key < $1.key }, id: \.key) { id, why in
        Banner(tone: .bad, icon: .alertCircle) {
          Text("\(app.host(id)?.displayName ?? id): \(why)").fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
      }
      Button(action: go) {
        if installing { DotMatrix(phase: .chase, size: 16, tint: Palette.primaryInk) } else { action }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(!ready || installing)
      .padding(.horizontal, 16)
      .padding(.top, 16)
    }
    // The drawer's own margin is meant for sheets that draw no cards of their own.
    .padding(.horizontal, -20)
  }

  private func computer(_ host: HostModel) -> some View {
    let model = MarketplaceModel.of(host)
    let has = thing.installed(on: model)
    let can = host.state.isConnected && !has
    let on = hosts?.contains(host.id) == true
    return Button {
      if on { hosts?.remove(host.id) } else { hosts?.insert(host.id) }
    } label: {
      DeskRow(
        Text(verbatim: host.displayName),
        note: has ? Text("Installed") : host.state.isConnected ? nil : Text("Offline")
      ) {
        HostIcon(host.info, size: 19)
      } trail: {
        if has {
          Image(icon: .check).font(Typography.icon(17)).foregroundStyle(Palette.faint)
        } else {
          MarketRound(on: on && can)
        }
      }
      .opacity(can ? 1 : 0.5)
    }
    .buttonStyle(DeskPressStyle())
    .disabled(!can)
    .accessibilityAddTraits(on ? .isSelected : [])
    .task(id: host.state.isConnected) {
      if host.state.isConnected, model.kept == nil { await model.loadKept() }
    }
  }

  private func agent(_ agent: AgentStatus) -> some View {
    let on = chosen.contains(agent.id)
    return Button {
      if on { chosen.remove(agent.id) } else { chosen.insert(agent.id) }
    } label: {
      DeskRow(Text(verbatim: agent.name)) {
        AgentMark(agent.id, size: 19)
      } trail: {
        MarketRound(on: on)
      }
    }
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  // MARK: What is chosen

  private var pickable: [HostModel] {
    app.hosts.filter { $0.state.isConnected && !thing.installed(on: .of($0)) }
  }

  private var picked: [HostModel] {
    pickable.filter { hosts?.contains($0.id) == true }
  }

  /// The agents of the computers chosen, each once.
  private var allAgents: [AgentStatus] {
    var seen: Set<String> = []
    let from = picked.isEmpty ? [lead.host] : picked
    return from.flatMap { MarketplaceModel.of($0).agents }.filter { thing.takes($0.id) && seen.insert($0.id).inserted }
  }

  private var agents: MarketAgents { everyAgent ? .all : .some(allAgents.map(\.id).filter(chosen.contains)) }

  private var ready: Bool {
    guard !picked.isEmpty else { return false }
    if thing.forAgents, !everyAgent, !allAgents.contains(where: { chosen.contains($0.id) }) { return false }
    return !(thing.spec?.inputs ?? []).contains {
      $0.required && (values[$0.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }
  }

  private var action: Text {
    picked.count > 1 ? Text("Install on \(picked.count) computers") : Text("Install")
  }

  private var note: Text? {
    if let flow = thing.spec?.oauthFlow {
      let several = picked.count > 1
      if flow == "device" {
        return several
          ? Text("You sign in to \(thing.name) with a code, once for each computer.")
          : Text("You sign in to \(thing.name) with a code next.")
      }
      return several
        ? Text("You sign in to \(thing.name) in each computer’s browser, one after the other.")
        : Text(
          "You sign in to \(thing.name) in the browser on \(picked.first?.displayName ?? lead.host.displayName) next.")
    }
    if thing.spec?.inputs.isEmpty == false {
      return Text("Kept in the keychain of each computer you choose, not on this \(UIDevice.current.model).")
    }
    return nil
  }

  // MARK: Installing

  private func go() {
    let picked = picked
    if thing.spec?.oauthFlow != nil {
      withAnimation(.snappy) { signIns = picked.map(\.id) }
      return
    }
    let typed = values.mapValues { $0.trimmingCharacters(in: .whitespaces) }
    let agents = agents
    installing = true
    failures = [:]
    Task {
      await withTaskGroup(of: (String, String?).self) { group in
        for host in picked {
          let model = MarketplaceModel.of(host)
          let id = host.id
          group.addTask {
            if await thing.install(on: model, agents: agents, values: typed) { return (id, nil) }
            return (id, await model.toast?.text ?? String(localized: "It could not be installed."))
          }
        }
        for await (id, why) in group {
          if let why { failures[id] = why }
        }
      }
      installing = false
      if failures.isEmpty {
        if picked.count > 1 {
          // One line for all of them, in place of one from each.
          for host in picked { MarketplaceModel.of(host).toast = nil }
          lead.show(String(localized: "\(thing.name) is installed on \(picked.count) computers."))
        }
        putAway()
      } else {
        for host in picked { MarketplaceModel.of(host).toast = nil }
        hosts = Set(failures.keys)
      }
    }
  }
}

/// A round check for one of several choices.
struct MarketRound: View {
  let on: Bool

  var body: some View {
    Circle().fill(on ? Palette.control : .clear)
      .overlay {
        if on {
          Image(icon: .check).font(Typography.icon(14, .bold)).foregroundStyle(.white)
        } else {
          Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5)
        }
      }
      .frame(width: 24, height: 24)
      .accessibilityHidden(true)
  }
}

/// A round mark for the one choice taken.
struct MarketRadio: View {
  let on: Bool

  var body: some View {
    Circle().strokeBorder(on ? Palette.control : Palette.lineStrong, lineWidth: on ? 7 : 1.5)
      .frame(width: 22, height: 22)
      .accessibilityHidden(true)
  }
}
