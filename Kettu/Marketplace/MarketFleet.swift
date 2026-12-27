import KettuKit
import SwiftUI

// The Marketplace over every computer: what waits for the user, what has an update and how many
// things are installed, whichever computers they are on.

/// One installed thing that waits for the user on a computer.
@MainActor
struct MarketNeed: Identifiable {
  enum Kind {
    case signIn(MarketServer)
    case failing(MarketServer)
    case tools(MarketServer, McpToolChanges)
    case setUp(InstalledKettuPlugin)
    case held(InstalledKettuPlugin)
    case stopped(InstalledKettuPlugin)
    case approve(WorkflowEntry)
  }

  let model: MarketplaceModel
  let kind: Kind
  var host: HostModel { model.host }

  var id: String {
    switch kind {
    case .signIn(let s): "\(host.id)/sign/\(s.id)"
    case .failing(let s): "\(host.id)/fail/\(s.id)"
    case .tools(let s, _): "\(host.id)/tools/\(s.id)"
    case .setUp(let p): "\(host.id)/setup/\(p.id)"
    case .held(let p): "\(host.id)/held/\(p.id)"
    case .stopped(let p): "\(host.id)/stop/\(p.id)"
    case .approve(let w): "\(host.id)/flow/\(w.id)"
    }
  }

  var title: String {
    switch kind {
    case .signIn(let s), .failing(let s), .tools(let s, _): s.title
    case .setUp(let p), .held(let p), .stopped(let p): model.pluginName(p)
    case .approve(let w): w.shownName
    }
  }

  /// Why it waits, short for a row.
  var line: String {
    switch kind {
    case .signIn(let server):
      expired(server)
        ? String(localized: "Sign-in expired, agents can’t use it")
        : String(localized: "Not signed in, agents can’t use it")
    case .failing(let s): McpWords.state(McpLibrary.of(host).checks[s.id], spec: s.spec)
    case .tools(_, let changes): McpWords.changedTag(changes)
    case .setUp: String(localized: "Needs a setting before it runs")
    case .held: String(localized: "Its update asks for more")
    case .stopped(let p): p.status ?? String(localized: "It stopped working")
    case .approve: String(localized: "A Workflow that needs your approval")
    }
  }

  /// The same with what to do about it, for a card.
  var detail: String {
    switch kind {
    case .signIn(let server):
      expired(server)
        ? String(localized: "Sign-in expired. Agents can’t use it until you sign in again.")
        : String(localized: "Agents can’t use it until you sign in.")
    case .tools(_, let changes): McpWords.changedBanner(changes)
    case .setUp: String(localized: "It needs a setting before it runs.")
    case .held: String(localized: "Its update asks for more than it may do now.")
    case .approve: String(localized: "It waits for your approval.")
    case .failing, .stopped: line.last.map { ".!?。！？".contains($0) } == true ? line : "\(line)."
    }
  }

  var button: LocalizedStringKey {
    switch kind {
    case .signIn: "Sign in"
    case .setUp: "Set up"
    case .failing: "Open"
    case .stopped: "Open"
    case .tools, .held, .approve: "Review"
    }
  }

  private func expired(_ server: MarketServer) -> Bool {
    switch model.connections[server.id] {
    case .needsReconnect?, .error?: true
    default: false
    }
  }

  var art: MarketTileArt {
    switch kind {
    case .signIn(let s), .failing(let s), .tools(let s, _): model.art(.kept(s))
    case .setUp(let p), .held(let p), .stopped(let p):
      .kettuPlugin(name: p.contents.name, icon: p.contents.icon)
    case .approve: .glyph(.workflowSquare)
    }
  }

  /// Answers it: its sheet, or its page where that is what it takes.
  func answer(_ app: AppModel, sheet: (MarketSheet) -> Void) {
    switch kind {
    case .signIn(let server): sheet(.connect(nil, server))
    case .tools(let server, _): sheet(.toolReview(serverId: server.id, title: server.title))
    case .held(let plugin): sheet(.pluginUpdate(plugin.id))
    case .failing(let server): app.open(.mcpServer(hostId: host.id, serverId: server.id))
    case .setUp(let plugin), .stopped(let plugin): app.open(.plugin(hostId: host.id, pluginId: plugin.id))
    case .approve(let entry): app.open(.workflow(hostId: host.id, workflowId: entry.id))
    }
  }

  /// Opens the thing itself.
  func open(_ app: AppModel) {
    switch kind {
    case .signIn(let server), .tools(let server, _), .failing(let server):
      app.open(.mcpServer(hostId: host.id, serverId: server.id))
    case .held(let plugin), .setUp(let plugin), .stopped(let plugin):
      app.open(.plugin(hostId: host.id, pluginId: plugin.id))
    case .approve(let entry): app.open(.workflow(hostId: host.id, workflowId: entry.id))
    }
  }
}

extension MarketplaceModel {
  /// What waits for the user on this computer, sign-ins first.
  var needs: [MarketNeed] {
    guard host.state.isConnected else { return [] }
    let library = McpLibrary.of(host)
    var signIns: [MarketNeed] = []
    var rest: [MarketNeed] = []
    for server in kept?.mcp ?? [] where server.on {
      switch library.state(of: server, connection: connections[server.id]) {
      case .needsSignIn?: signIns.append(MarketNeed(model: self, kind: .signIn(server)))
      case .error?: rest.append(MarketNeed(model: self, kind: .failing(server)))
      default:
        if let changed = library.toolChanges[server.id] {
          rest.append(MarketNeed(model: self, kind: .tools(server, changed)))
        }
      }
    }
    for plugin in kettuPlugins.installed {
      if plugin.held != nil { rest.append(MarketNeed(model: self, kind: .held(plugin))) }
      switch plugin.state {
      case .needsSetup: rest.append(MarketNeed(model: self, kind: .setUp(plugin)))
      case .error: rest.append(MarketNeed(model: self, kind: .stopped(plugin)))
      default: break
      }
    }
    for entry in WorkflowLibrary.of(host).entries where entry.block?.waits == true {
      rest.append(MarketNeed(model: self, kind: .approve(entry)))
    }
    return signIns + rest
  }

  /// What is installed here, by what makes it the same thing on another computer.
  var installedIds: Set<String> {
    var ids = Set((kept?.mcp ?? []).map { "mcp:\($0.id)" })
    ids.formUnion((kept?.skills ?? []).map { "skill:\($0.id)" })
    ids.formUnion(kettuPlugins.installed.map { "plugin:\($0.id)" })
    ids.formUnion(WorkflowLibrary.of(host).entries.map { "workflow:\($0.id)" })
    return ids
  }
}

/// An item's mark without its tile, for a row that leads with an icon.
struct MarketMark: View {
  let art: MarketTileArt
  var size: CGFloat = 20

  var body: some View {
    switch art {
    case .mark(let mark):
      ZStack {
        ForEach(Array(mark.parts.enumerated()), id: \.offset) { _, part in
          VectorShape(path: part.path, viewBox: mark.viewBox)
            .fill(
              mark.parts.count == 1 && mark.tile != nil ? Palette.iconInk : part.fill ?? mark.ink ?? Palette.iconInk)
        }
      }
      .frame(width: size, height: size)
      .accessibilityHidden(true)
    case .glyph(let icon):
      Image(icon: icon).font(Typography.icon(size)).foregroundStyle(Palette.iconInk).accessibilityHidden(true)
    default: MarketTile(art: art, size: .tiny)
    }
  }
}

/// Every computer's Marketplace, as one page shows them.
@MainActor
struct MarketFleet {
  let models: [MarketplaceModel]

  init(_ hosts: [HostModel]) {
    models = hosts.map(MarketplaceModel.of)
  }

  var needs: [MarketNeed] { models.flatMap(\.needs) }

  /// The names of what has an update, each once.
  var updates: [String] {
    var seen: Set<String> = []
    return models.filter { $0.host.state.isConnected }.flatMap(\.pendingUpdateNames)
      .filter { seen.insert($0).inserted }
  }

  /// How many different things are installed, over all of them.
  var count: Int { models.reduce(into: Set<String>()) { $0.formUnion($1.installedIds) }.count }

  var read: Bool { models.contains(where: \.keptRead) }
  var updating: Bool { models.contains { $0.busy.contains("update-all") } }

  func updateAll() {
    for model in models where model.host.state.isConnected && !model.pendingUpdateNames.isEmpty {
      Task { await model.updateAll() }
    }
  }

  /// Follows what is installed on each while the calling page shows.
  func follow() async {
    await withTaskGroup(of: Void.self) { group in
      for model in models { group.addTask { await model.followInstalled() } }
    }
  }
}

/// A sheet over a page that shows several computers, with the computer it is about.
struct MarketOpen: Identifiable {
  let model: MarketplaceModel
  let sheet: MarketSheet
  var id: String { "\(model.host.id)/\(sheet.id)" }
}

/// Opens the Marketplace's sheets and says how each change went, on a page over every computer.
struct MarketSheets: ViewModifier {
  let models: [MarketplaceModel]
  @Binding var open: MarketOpen?
  @State private var next: MarketSheet?

  func body(content: Content) -> some View {
    let speaking = open == nil ? models.first { $0.toast != nil } : nil
    content
      .modifier(MarketSheetPresenter(open: $open))
      .overlay(alignment: .bottom) {
        if let model = speaking, let toast = model.toast {
          MarketToastView(toast: toast) { model.toast = nil }
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
        }
      }
      .animation(.snappy, value: speaking?.toast)
  }
}

/// Shows the Marketplace's sheet asked for: a drawer as tall as what it holds, or a page of its own
/// for a form. One sheet may ask for another to follow it.
struct MarketSheetPresenter: ViewModifier {
  @Binding var open: MarketOpen?
  @State private var next: MarketOpen?

  func body(content: Content) -> some View {
    content
      .sheet(item: part(tall: true)) { sheet($0).popHost() }
      .drawer(item: part(tall: false)) { sheet($0) }
      .onChange(of: open?.id) { _, now in
        guard now == nil, let next else { return }
        self.next = nil
        Task {
          // Once the one before it is gone from the screen.
          try? await Task.sleep(for: .milliseconds(380))
          open = next
        }
      }
  }

  private func sheet(_ shown: MarketOpen) -> some View {
    MarketSheetView(model: shown.model, sheet: shown.sheet) { next = MarketOpen(model: shown.model, sheet: $0) }
  }

  private func part(tall: Bool) -> Binding<MarketOpen?> {
    Binding(
      get: { open.flatMap { $0.sheet.tall == tall ? $0 : nil } },
      set: { if $0 == nil, open?.sheet.tall == tall { open = nil } })
  }
}

extension View {
  /// Shows one computer's Marketplace sheets.
  func marketSheets(_ model: MarketplaceModel, _ sheet: Binding<MarketSheet?>) -> some View {
    modifier(
      MarketSheetPresenter(
        open: Binding(
          get: { sheet.wrappedValue.map { MarketOpen(model: model, sheet: $0) } },
          set: { sheet.wrappedValue = $0?.sheet })))
  }
}
