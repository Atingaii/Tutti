import KettuKit
import SwiftUI

/// A library server's page: its head with the state, a failed check's fix, and five tabs, Overview,
/// Tools, Calls, Logs for a command server, and Settings. The rest of what it could do is in •••.
enum McpServerTab: Hashable {
  case overview, tools, calls, logs, settings
}

/// A server's page opened from elsewhere, such as Session info: it reads the Marketplace itself and
/// shows the page once the library is in.
struct McpServerRoute: View {
  let host: HostModel
  let serverId: String
  @State private var model: MarketplaceModel

  init(host: HostModel, serverId: String) {
    self.host = host
    self.serverId = serverId
    _model = State(initialValue: MarketplaceModel(host: host))
  }

  var body: some View {
    Group {
      if model.kept != nil {
        McpServerPage(model: model, serverId: serverId)
      } else {
        DotMatrix(phase: .chase, size: 22, tint: Palette.ink3).frame(maxWidth: .infinity, maxHeight: .infinity)
          .formPage(Text("MCP server"), computer: host)
      }
    }
    .task(id: host.state.isConnected) {
      guard host.state.isConnected else { return }
      await model.open()
    }
  }
}

struct McpServerPage: View {
  let model: MarketplaceModel
  let serverId: String
  @State private var insight: McpServerInsight?
  @State private var lastCall: McpCallRecord?
  @State private var sheet: MarketSheet?
  @State private var removing = false
  @State private var openSession: SessionRef?
  @State private var openTerminalPage = false
  @Environment(\.dismiss) private var dismiss
  @Environment(AppModel.self) private var app

  private var host: HostModel { model.host }
  private var library: McpLibrary { McpLibrary.of(host) }
  private var server: MarketServer? { model.keptServer(serverId) }

  private var catalogMatch: CatalogServer? {
    model.catalog?.sections.flatMap(\.items).first { $0.id == serverId }
  }

  private var fromPlugin: InstalledKettuPlugin? {
    model.kettuPlugins.plugin(ofItem: serverId)
  }

  var body: some View {
    Group {
      if let server {
        page(server)
      } else {
        ContentUnavailableView("This server is no longer in Tutti.", image: .mcp)
      }
    }
    .deskForm()
    .navigationTitle(Text(verbatim: ""))
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $sheet) { MarketSheetView(model: model, sheet: $0) }
    .navigationDestination(item: $openSession) { ref in
      if let host = app.host(ref.hostId) { SessionScreen(model: host.session(ref.sessionId)) }
    }
    .navigationDestination(isPresented: $openTerminalPage) {
      McpTerminalPage(model: model)
    }
    .overlay(alignment: .bottom) {
      if let toast = model.toast, sheet == nil {
        MarketToastView(toast: toast) { model.toast = nil }
          .padding(.bottom, 16)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .id(toast.id)
      }
    }
    .animation(.snappy, value: model.toast)
    .task(id: serverId) {
      await loadLastCall()
      while !Task.isCancelled {
        if let read = try? await host.client.mcpInsight(serverId: serverId) {
          insight = read.first { $0.serverId == serverId }
        }
        try? await Task.sleep(for: .seconds(5))
      }
    }
    .task(id: host.id) { await library.follow() }
  }

  private func loadLastCall() async {
    if let calls = try? await host.client.mcpCalls(serverId: serverId, limit: 1) {
      lastCall = calls.first
    }
  }

  private func page(_ server: MarketServer) -> some View {
    let check = library.state(of: server, connection: model.connections[server.id])
    let toolChanges = library.toolChanges[server.id]

    return Form {
      Section {
        McpInstalledHero(
          model: model,
          server: server,
          catalog: catalogMatch,
          check: check,
          toolChanges: toolChanges,
          lastCall: lastCall,
          onFix: { handlePrimaryFix(server: server, check: check, toolChanges: toolChanges) }
        )
      }

      if let plugin = fromPlugin {
        PluginOriginSection(model: model, plugin: plugin)
      }

      whoCanUseSection(server)

      toolsSection(server, changes: toolChanges)

      if server.spec.oauthFlow != nil || !server.spec.inputs.isEmpty {
        accountOrKeysSection(server, check: check)
      }

      statusAndSettingsSection(server, check: check)

      if fromPlugin == nil {
        Section {
          Button(role: .destructive) {
            removing = true
          } label: {
            VStack(alignment: .leading, spacing: 2) {
              Text("Uninstall")
                .font(Typography.scaled(16, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.dangerStrong)
              Text("Removes it from every agent on \(host.displayName)")
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
            }
            .padding(.vertical, 2)
          }
        }
      }
    }
    .contentMargins(.top, -10, for: .scrollContent)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) { more(server) }
    }
    .confirmationDialog(
      String(localized: "Uninstall \(server.title)?"), isPresented: $removing, titleVisibility: .visible
    ) {
      Button("Uninstall", role: .destructive) {
        Task {
          await model.uninstallServer(server)
          dismiss()
        }
      }
    } message: {
      Text("New sessions start without it, and its keys are deleted from \(host.displayName).")
    }
  }

  // MARK: Who can use it

  private func whoCanUseSection(_ server: MarketServer) -> some View {
    let isAll: Bool = {
      if case .all = server.agents { return true }
      return false
    }()
    let costs = insight?.agents ?? model.agents.map { McpAgentCost(agentId: $0.id, carry: "full", tokens: 0) }
    let known = insight?.tools != nil

    return Section {
      Toggle(
        isOn: Binding(
          get: { isAll },
          set: { nextAll in
            let next: MarketAgents = nextAll ? .all : .some(model.agents.map(\.id))
            Task { await model.changeServer(server.id) { $0.agents = next } }
          })
      ) {
        VStack(alignment: .leading, spacing: 2) {
          Text("All your agents")
          Text(allAgentsNote)
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
      }

      if !isAll {
        ForEach(costs, id: \.agentId) { cost in
          Toggle(
            isOn: Binding(
              get: { server.agents.includes(cost.agentId) },
              set: { on in
                let next = server.agents.setting(cost.agentId, on, in: model)
                Task { await model.changeServer(server.id) { $0.agents = next } }
              })
          ) {
            HStack(spacing: 8) {
              AgentMark(cost.agentId, size: 19)
              Text(verbatim: host.agentName(cost.agentId))
              Spacer(minLength: 6)
              if known, cost.carry != "gateway" {
                Text(verbatim: "~\(McpWords.toolSize(cost.tokens))")
                  .font(Typography.scaled(13, relativeTo: .footnote))
                  .monospacedDigit()
                  .foregroundStyle(Palette.ink3)
              }
            }
          }
        }
        NavigationLink {
          McpProjectsPage(model: model, serverId: server.id)
        } label: {
          LabeledContent("Projects", value: projectsWords(server))
        }
      }

      alsoInTerminalRow(server)
    } header: {
      Text("Who can use it")
    }
  }

  /// 单服务器“同时在终端中使用”开关行（D5）：有终端接管时仅切换该服务器，否则引导进入终端接管管理页。
  private func alsoInTerminalRow(_ server: MarketServer) -> some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Text("Also in the terminal")
          .foregroundStyle(Palette.ink)
        Text(verbatim: terminalSubtitle)
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
        Button {
          openTerminalPage = true
        } label: {
          Text("Manage terminals")
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.control)
        }
        .buttonStyle(.borderless)
        .padding(.top, 1)
      }
      Spacer(minLength: 0)
      SoftSwitch(
        on: Binding(
          get: { McpServerTerminalToggle.isOn(server: server, hasTakeover: hasTerminalTakeover) },
          set: { next in handleTerminalToggle(server: server, next: next) })
      )
      .accessibilityLabel(Text("Also in the terminal"))
    }
    .padding(.vertical, 2)
  }

  private var allAgentsNote: String {
    let names = model.agents.prefix(2).map(\.name)
    if names.isEmpty { return String(localized: "Current and future agents") }
    return String(localized: "\(names.joined(separator: ", ")), and future agents")
  }

  private func projectsWords(_ server: MarketServer) -> String {
    switch server.projects?.mode {
    case "only"?: String(localized: "Only selected")
    case "except"?: String(localized: "All except selected")
    default: String(localized: "All projects")
    }
  }

  /// 当前已开启终端接管的 CLI 智能体与桌面应用名称列表（去重保序）。
  private var activeTerminalNames: [String] {
    var seen: Set<String> = []
    return (library.terminal ?? [])
      .filter(\.on)
      .map { McpWords.target($0.target, host: host) }
      .filter { seen.insert($0).inserted }
  }

  private var hasTerminalTakeover: Bool { !activeTerminalNames.isEmpty }

  private var terminalSubtitle: String {
    if hasTerminalTakeover {
      let names = activeTerminalNames.formatted(.list(type: .and))
      return String(localized: "\(names) use Kettu's copy when you run them yourself")
    }
    return String(localized: "Turn on to choose which terminal apps use Tutti's copy")
  }

  private func handleTerminalToggle(server: MarketServer, next: Bool) {
    switch McpServerTerminalToggle.action(for: server, hasTakeover: hasTerminalTakeover, next: next) {
    case .updateServer(let terminal):
      Task { _ = await model.setServerTerminal(server.id, on: terminal) }
    case .openTerminalManagement(let clearExclusion):
      if clearExclusion {
        Task { _ = await model.setServerTerminal(server.id, on: true) }
      }
      openTerminalPage = true
    case .none:
      break
    }
  }

  // MARK: Tools (first 5 inline + Show N more)

  @ViewBuilder private func toolsSection(_ server: MarketServer, changes: McpToolChanges?) -> some View {
    let tools = insight?.tools ?? []
    let offSet = Set(server.toolsOff)
    let onCount = tools.count { !offSet.contains($0.name) }

    Section {
      if let changes {
        HStack(spacing: 10) {
          Image(icon: .alert)
            .font(Typography.icon(16, .semibold))
            .foregroundStyle(Palette.att)
          Text(verbatim: McpWords.changedBanner(changes))
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
          MarketPillButton(title: "Review") {
            sheet = .toolReview(serverId: server.id, title: server.title)
          }
        }
        .padding(.vertical, 4)
      }

      if tools.isEmpty {
        Text(
          insight == nil
            ? "Loading tools from \(host.displayName)…"
            : "No tools listed yet. Tools appear once the server connects."
        )
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
      } else {
        ForEach(tools.prefix(5)) { tool in
          Toggle(
            isOn: Binding(
              get: { !offSet.contains(tool.name) },
              set: { on in toggleTool(server: server, name: tool.name, on: on) })
          ) {
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: tool.name)
                .font(Typography.mono(13.5, relativeTo: .footnote, weight: .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              if !tool.summary.isEmpty {
                Text(verbatim: tool.summary)
                  .font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(1)
              }
            }
          }
        }
        if tools.count > 5 {
          NavigationLink {
            McpServerToolsPage(model: model, serverId: server.id, insight: insight, changes: changes)
          } label: {
            Text("Show \(tools.count - 5) more")
              .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.control)
          }
        }
      }
    } header: {
      HStack(spacing: 6) {
        Text("Tools")
        if !tools.isEmpty {
          Spacer(minLength: 6)
          Text("\(onCount) of \(tools.count) on")
            .fontWeight(.regular)
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
      }
    }
  }

  private func toggleTool(server: MarketServer, name: String, on: Bool) {
    var off = Set(server.toolsOff)
    if on { off.remove(name) } else { off.insert(name) }
    let next = off.sorted()
    Task { await model.changeServer(server.id) { $0.toolsOff = next } }
  }

  // MARK: Account / Keys

  @ViewBuilder private func accountOrKeysSection(_ server: MarketServer, check: McpCheck?) -> some View {
    Section {
      if server.spec.oauthFlow != nil {
        let connection = model.connections[server.id]
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Signed in with \(server.title)")
              .font(Typography.scaled(15, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text(verbatim: oauthDetail(connection: connection, check: check))
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(oauthIsWarning(connection: connection, check: check) ? Palette.att : Palette.ink3)
          }
          Spacer(minLength: 8)
        }
        .padding(.vertical, 2)

        Button {
          sheet = .connect(nil, server)
        } label: {
          Label("Sign in again", image: .refresh)
        }

        if case .connected? = connection {
          Button(role: .destructive) {
            Task { await model.disconnect(server) }
          } label: {
            Label("Sign out", image: .unlink)
          }
        }
      }

      if !server.spec.inputs.isEmpty {
        Button {
          sheet = .keys(server)
        } label: {
          LabeledContent {
            let stored = (model.keys[server.id] ?? []).count
            Text(stored > 0 ? "\(stored) saved" : "Set up")
              .foregroundStyle(Palette.ink3)
          } label: {
            Label("Keys & environment", image: .key)
          }
        }
      }
    } header: {
      Text(server.spec.oauthFlow != nil ? "Account" : "Keys")
    }
  }

  private func oauthDetail(connection: MarketConnection?, check: McpCheck?) -> String {
    switch connection {
    case .connected(let account?)?:
      return String(localized: "Connected as \(account)")
    case .connected?:
      return String(localized: "Connected")
    case .needsReconnect(let reason)?:
      return reason.isEmpty ? String(localized: "Sign in expired") : reason
    case .error(let message)?:
      return message
    default:
      if check == .needsSignIn { return String(localized: "Not signed in") }
      return String(localized: "Not connected yet")
    }
  }

  private func oauthIsWarning(connection: MarketConnection?, check: McpCheck?) -> Bool {
    if check == .needsSignIn { return true }
    if case .needsReconnect? = connection { return true }
    if case .error? = connection { return true }
    return false
  }

  // MARK: Status & settings

  private func statusAndSettingsSection(_ server: MarketServer, check: McpCheck?) -> some View {
    Section {
      Toggle(
        isOn: Binding(get: { server.on }, set: { on in Task { await model.changeServer(server.id) { $0.on = on } } })
      ) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Turned on")
          Text("On \(host.displayName)")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
      }

      NavigationLink {
        McpServerActivityPage(
          model: model, serverId: server.id, check: check, insight: insight,
          openSession: { openSession = SessionRef(hostId: host.id, sessionId: $0) },
          onRemove: { removing = true })
      } label: {
        Label("Activity & settings", image: .sliders)
      }

      if let version = server.version, !version.isEmpty {
        LabeledContent("Version") {
          Text(verbatim: version).monospacedDigit()
        }
      }

      if let catalog = catalogMatch {
        NavigationLink {
          MarketItemPage(model: model, item: .server(catalog))
        } label: {
          Label("View in Discover", image: .globe)
        }
      }
    } header: {
      Text("Status and settings")
    }
  }

  // MARK: Toolbar & actions

  private func handlePrimaryFix(server: MarketServer, check: McpCheck?, toolChanges: McpToolChanges?) {
    if case .needsSignIn? = check {
      sheet = .connect(nil, server)
    } else if toolChanges != nil {
      sheet = .toolReview(serverId: server.id, title: server.title)
    } else {
      Task { await recheck(server) }
    }
  }

  private func more(_ server: MarketServer) -> some View {
    Menu {
      Toggle(
        isOn: Binding(get: { server.on }, set: { on in Task { await model.changeServer(server.id) { $0.on = on } } })
      ) {
        Label("Turned on", image: .power)
      }
      .toggleStyle(.automatic)
      Button {
        Task { await recheck(server) }
      } label: {
        Label("Check connection", image: .refresh)
      }
      if !server.spec.inputs.isEmpty {
        Button {
          sheet = .keys(server)
        } label: {
          Label("Change keys…", image: .key)
        }
      }
      Button {
        sheet = .serverAgents(server)
      } label: {
        Label("Choose agents…", image: .users)
      }
      Button {
        openTerminalPage = true
      } label: {
        Label("Manage terminals", image: .terminal)
      }
      if server.spec.oauthFlow != nil {
        Button {
          sheet = .connect(nil, server)
        } label: {
          Label("Sign in again…", image: .refresh)
        }
        if case .connected? = model.connections[server.id] {
          Button {
            Task { await model.disconnect(server) }
          } label: {
            Label("Sign out", image: .unlink)
          }
        }
      }
      if fromPlugin == nil {
        Divider()
        Button(role: .destructive) {
          removing = true
        } label: {
          Label("Uninstall", image: .trash)
        }
        .destructiveMenuIcon()
      }
    } label: {
      Image(icon: .more)
    }
    .accessibilityLabel(Text("More"))
  }

  private func recheck(_ server: MarketServer) async {
    do {
      try await library.check(server.id)
    } catch {
      model.show(String(localized: "Could not check this server."), ok: false)
    }
  }
}

/// Top hero of an installed MCP server page: 72pt tile, title, publisher, status pill + real last-used line,
/// and a prominent primary fix CTA when sign-in expired, tools changed or connection failed.
private struct McpInstalledHero: View {
  let model: MarketplaceModel
  let server: MarketServer
  let catalog: CatalogServer?
  let check: McpCheck?
  let toolChanges: McpToolChanges?
  let lastCall: McpCallRecord?
  let onFix: () -> Void

  private var host: HostModel { model.host }

  private var publisherName: String {
    if let pub = catalog?.publisher, !pub.isEmpty { return pub }
    switch server.source {
    case "manual": return String(localized: "Added by you")
    case "plugin": return String(localized: "From a plugin")
    default: return String(localized: "MCP Registry")
    }
  }

  private var statusInfo: (title: String, tone: Tone, icon: ImageResource?) {
    if !server.on {
      return (String(localized: "Off"), .neutral, nil)
    }
    switch check {
    case .needsSignIn?:
      return (String(localized: "Sign in expired"), .fox, .alert)
    case .error?:
      return (String(localized: "Error"), .bad, .alertCircle)
    case .checking?:
      return (String(localized: "Checking"), .neutral, nil)
    case .projectOnly?:
      return (String(localized: "Project only"), .neutral, nil)
    case .connected?:
      if toolChanges != nil {
        return (String(localized: "Tools changed"), .fox, .alert)
      }
      return (String(localized: "Connected"), .ok, .checkCircle)
    case nil:
      return (String(localized: "Ready"), .ok, .checkCircle)
    }
  }

  private var lastUsedText: String? {
    guard let lastCall else { return nil }
    let when = McpTime.ago(lastCall.at)
    if let agentId = lastCall.agentId {
      return String(localized: "Last used \(when) by \(host.agentName(agentId))")
    }
    if let app = lastCall.app, !app.isEmpty {
      return String(localized: "Last used \(when) by \(app)")
    }
    return String(localized: "Last used \(when)")
  }

  private var fixCTA: (title: LocalizedStringKey, note: String?)? {
    if case .needsSignIn? = check {
      let note =
        server.spec.oauthFlow == "device"
        ? String(localized: "Uses a short code at \(server.title) on this iPhone.")
        : String(localized: "Completes in a browser on \(host.displayName).")
      return ("Sign in again", note)
    }
    if toolChanges != nil {
      return ("Review tool changes", String(localized: "Some tool definitions changed since you last approved them."))
    }
    if case .error(let reason, _, _, _, _)? = check {
      return ("Check again", McpWords.fix(reason))
    }
    return nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .center, spacing: 14) {
        McpTiles.kept(server, model: model, size: .hero)
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: server.title)
            .font(Typography.scaled(26, .bold, relativeTo: .title2))
            .tracking(-0.5)
            .foregroundStyle(Palette.ink)
            .lineLimit(2)
          HStack(spacing: 4) {
            Text(verbatim: publisherName)
            if catalog?.official == true { MarketVerified(size: 14) }
            Text(verbatim: "·").foregroundStyle(Palette.faint)
            Text("MCP server")
          }
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      HStack(spacing: 8) {
        Pill(Text(verbatim: statusInfo.title), tone: statusInfo.tone, icon: statusInfo.icon)
        if let lastUsedText {
          Text(verbatim: lastUsedText)
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
      }

      if let fix = fixCTA {
        VStack(spacing: 6) {
          MarketBlueCapsuleButton(title: Text(fix.title), action: onFix)
          if let note = fix.note {
            Text(verbatim: note)
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .multilineTextAlignment(.center)
          }
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 8)
    .padding(.bottom, 6)
    .marketEdgeRow()
    .task { if let url = model.siteURL(.kept(server)) { await SiteIcons.shared.load([url]) } }
  }
}

/// Full searchable tools management page pushed from `Show N more` on `McpServerPage`.
private struct McpServerToolsPage: View {
  let model: MarketplaceModel
  let serverId: String
  let insight: McpServerInsight?
  let changes: McpToolChanges?
  @State private var sheet: MarketSheet?

  var body: some View {
    if let server = model.keptServer(serverId) {
      Form {
        McpToolsTab(model: model, server: server, insight: insight, changes: changes, sheet: $sheet)
      }
      .deskForm()
      .navigationTitle(Text("Tools"))
      .navigationBarTitleDisplayMode(.inline)
      .sheet(item: $sheet) { MarketSheetView(model: model, sheet: $0) }
    }
  }
}

/// Secondary diagnostics page retaining full Calls history, Running processes, command Logs, and Settings.
private struct McpServerActivityPage: View {
  let model: MarketplaceModel
  let serverId: String
  let check: McpCheck?
  let insight: McpServerInsight?
  let openSession: (String) -> Void
  let onRemove: () -> Void

  @State private var tab: McpServerTab = .calls
  @State private var sheet: MarketSheet?

  var body: some View {
    if let server = model.keptServer(serverId) {
      let tabs: [McpServerTab] =
        server.spec.isRemote ? [.calls, .overview, .settings] : [.calls, .logs, .overview, .settings]
      Form {
        Section {
          Picker(String(localized: "Section"), selection: $tab) {
            ForEach(tabs, id: \.self) { option in
              switch option {
              case .calls: Text("Calls").tag(option)
              case .logs: Text("Logs").tag(option)
              case .overview: Text("Status").tag(option)
              case .settings: Text("Settings").tag(option)
              case .tools: Text("Tools").tag(option)
              }
            }
          }
          .pickerStyle(.segmented)
          .formBareRow()
        }

        switch tab {
        case .calls:
          McpCallsTab(model: model, server: server, sheet: $sheet, open: openSession)
        case .logs:
          McpLogsTab(model: model, server: server)
        case .overview:
          McpOverviewTab(model: model, server: server, check: check, insight: insight, sheet: $sheet, open: openSession)
        case .settings:
          McpSettingsTab(model: model, server: server, sheet: $sheet, remove: onRemove)
        case .tools:
          McpToolsTab(
            model: model, server: server, insight: insight, changes: McpLibrary.of(model.host).toolChanges[server.id],
            sheet: $sheet)
        }
      }
      .deskForm()
      .navigationTitle(Text("Activity & settings"))
      .navigationBarTitleDisplayMode(.inline)
      .sheet(item: $sheet) { MarketSheetView(model: model, sheet: $0) }
    }
  }
}

extension MarketplaceModel {
  /// Starts a remote server's sign-in. A device code finishes on the phone in the connect sheet it
  /// returns; one in a browser waits on the computer. A server that never said how it signs in is
  /// asked first, as the desktop asks.
  func mcpSignIn(_ server: MarketServer) async -> MarketSheet? {
    var kept = server
    if kept.spec.oauthFlow == nil {
      guard let url = kept.spec.url else { return nil }
      let flow: String?
      do {
        flow = try await host.client.detectSignIn(url: url, headers: [])
      } catch {
        show(String(localized: "Could not start sign-in. Check the address and try again."), ok: false)
        return nil
      }
      guard let flow else {
        show(String(localized: "This server may have to be signed in through its agent."), ok: false)
        return nil
      }
      var json = kept.spec.json.objectValue ?? [:]
      json["oauth"] = ["flow": .string(flow)]
      kept.spec = McpSpec(json: .object(json))
      let spec = kept.spec
      await changeServer(kept.id) { $0.spec = spec }
    }
    if kept.spec.oauthFlow != nil { return .connect(nil, kept) }
    return nil
  }
}

// MARK: Overview

/// Overview: the last check with its steps, what runs for a command server, and who gets it.
struct McpOverviewTab: View {
  let model: MarketplaceModel
  let server: MarketServer
  let check: McpCheck?
  let insight: McpServerInsight?
  @Binding var sheet: MarketSheet?
  let open: (String) -> Void
  @State private var signingIn = false

  private var host: HostModel { model.host }
  private var library: McpLibrary { McpLibrary.of(host) }

  var body: some View {
    status
    if !server.spec.isRemote {
      McpRunningGroup(model: model, server: server, open: open)
    }
    whoGets
    about
  }

  // MARK: Status

  private var status: some View {
    Section {
      HStack(spacing: 10) {
        Text(verbatim: McpWords.state(check, spec: server.spec))
          .font(Typography.scaled(16, .medium, relativeTo: .body))
          .foregroundStyle(Palette.ink)
          .frame(maxWidth: .infinity, alignment: .leading)
        if check == .needsSignIn {
          Button("Sign in") {
            Task {
              signingIn = true
              sheet = await model.mcpSignIn(server)
              signingIn = false
            }
          }
          .buttonStyle(.secondary(.small)).disabled(signingIn)
        }
        Button("Check") {
          Task {
            do {
              try await library.check(server.id)
            } catch {
              model.show(String(localized: "Could not check this server."), ok: false)
            }
          }
        }
        .buttonStyle(.secondary(.small))
        .disabled(check == .checking)
      }
      if case .connected(let tools, let start, let initialize, let list)? = check {
        step(Text("Start or connect"), Text(McpWords.seconds(start)))
        step(Text("Initialize"), Text(McpWords.seconds(initialize)))
        step(Text("List tools"), Text("\(McpWords.seconds(list)) · \(tools) tools"))
      }
    } header: {
      Text("Status")
    }
    .environment(\.defaultMinListRowHeight, 40)
  }

  private func step(_ name: Text, _ time: Text) -> some View {
    HStack(spacing: 10) {
      Image(icon: .checkCircle).font(Typography.icon(18)).foregroundStyle(Palette.success)
      name.font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
      Spacer(minLength: 8)
      time.font(Typography.scaled(14, relativeTo: .footnote)).monospacedDigit().foregroundStyle(Palette.ink3)
    }
    .frame(minHeight: 40)
    .formRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
  }

  // MARK: Who gets it

  private var whoGets: some View {
    let costs = insight?.agents ?? model.agents.map { McpAgentCost(agentId: $0.id, carry: "full", tokens: 0) }
    let known = insight?.tools != nil
    return Section {
      NavigationLink {
        McpProjectsPage(model: model, serverId: server.id)
      } label: {
        LabeledContent {
          Text(projectsWords)
        } label: {
          Label("Projects", image: .folder)
        }
      }
      ForEach(costs, id: \.agentId) { cost in
        Toggle(
          isOn: Binding(
            get: { server.agents.includes(cost.agentId) },
            set: { on in
              let next = server.agents.setting(cost.agentId, on, in: model)
              Task { await model.changeServer(server.id) { $0.agents = next } }
            })
        ) {
          HStack(spacing: 8) {
            Label {
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: host.agentName(cost.agentId))
                if let note = note(cost) { note.font(Typography.facts).foregroundStyle(Palette.ink3) }
              }
            } icon: {
              AgentMark(cost.agentId, size: 20)
            }
            Spacer(minLength: 6)
            if known, cost.carry != "gateway" {
              Text(verbatim: "~\(McpWords.toolSize(cost.tokens))").monospacedDigit()
                .font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
            }
          }
        }
        .accessibilityLabel(Text("Give it to \(host.agentName(cost.agentId))"))
      }
    } header: {
      Text("Who gets it")
    } footer: {
      FormFootnoteMark {
        if known { Text("Tokens each agent carries per turn for this server.") }
      }
    }
  }

  private var projectsWords: String {
    switch server.projects?.mode {
    case "only"?: String(localized: "Only these")
    case "except"?: String(localized: "All but these")
    default: String(localized: "All projects")
    }
  }

  private func note(_ cost: McpAgentCost) -> Text? {
    switch cost.carry {
    case "names": Text("Looks tools up when it needs them, so it carries their names only.")
    case "gateway": Text("Goes through Tutti’s gateway, so this server costs it no context.")
    default:
      AgentMark.harness(cost.agentId) == "antigravity"
        ? Text("Carries this one in full; larger servers go through Tutti’s gateway.") : nil
    }
  }

  // MARK: About

  /// Where it came from and what it runs, which the kept server's page showed before.
  @ViewBuilder private var about: some View {
    let from = server.importedFrom
    Section {
      if from.isEmpty {
        LabeledContent("Source") { Text(sourceWords) }
      } else {
        ForEach(Array(from.enumerated()), id: \.offset) { _, source in
          VStack(alignment: .leading, spacing: 2) {
            Text("Imported from \(McpWords.owner(agentId: source.agentId, app: source.app, host: host))")
              .foregroundStyle(Palette.ink)
            McpPath(path: source.path).foregroundStyle(Palette.ink3)
          }
        }
      }
      if let version = server.version {
        LabeledContent("Version") { Text(verbatim: version) }
      }
    } header: {
      Text("About")
    }
  }

  private var sourceWords: String {
    switch server.source {
    case "manual": String(localized: "Added by you")
    case "plugin": String(localized: "From a plugin")
    default: String(localized: "MCP Registry")
    }
  }
}

/// Running (`.srv` rows): a command server's processes, each with Stop, read every 5 seconds.
private struct McpRunningGroup: View {
  let model: MarketplaceModel
  let server: MarketServer
  let open: (String) -> Void
  @State private var instances: [McpInstanceInfo]?

  private var host: HostModel { model.host }

  var body: some View {
    let running = (instances ?? []).filter(\.running)
    Section {
      if running.isEmpty {
        if instances != nil {
          Text("Not running. It starts when a session first calls one of its tools.")
            .font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
        } else {
          FormLoadingRow()
        }
      }
      ForEach(running) { instance in row(instance) }
    } header: {
      HStack {
        CountedHeader(title: Text("Running"), count: running.count)
        Spacer(minLength: 8)
        Text(McpRunWords.title(server.runMode)).fontWeight(.regular).foregroundStyle(Palette.faint)
      }
    }
    .task(id: server.id) {
      while !Task.isCancelled {
        await read()
        try? await Task.sleep(for: .seconds(5))
      }
    }
  }

  private func read() async {
    instances = (try? await host.client.mcpInstances(server.id)) ?? []
  }

  private func row(_ instance: McpInstanceInfo) -> some View {
    let summary = instance.sessionId.flatMap { host.summary($0) }
    let title: String =
      switch instance.sharing {
      case "all": String(localized: "Shared by every session")
      case "folder": String(localized: "Shared in \(McpWords.short(instance.folder))")
      default: summary?.title ?? String(localized: "A session")
      }
    var first: [String] = []
    if instance.sharing == "session" || instance.sharing == "link" { first.append(McpWords.short(instance.folder)) }
    if let at = instance.startedAt { first.append(String(localized: "started \(McpTime.clock(at))")) }
    let second =
      instance.lastCallAt.map { String(localized: "last call \(McpTime.ago($0))") }
      ?? String(localized: "no call yet")
    let stops = instance.stopsAt.map { String(localized: "stops at \(McpTime.clock($0)) if idle") }
    let tile: AnyView? = summary.map { AnyView(MarketTile(art: .agent($0.agentId), size: .small)) }
    return McpRow(tile: tile, name: Text(verbatim: title)) {
      Text(verbatim: first.joined(separator: " · "))
      Text(verbatim: second)
      if let stops { Text(verbatim: stops) }
    } trailing: {
      Button("Stop") { Task { await stop(instance) } }.buttonStyle(.danger(.small))
    }
    .mcpRowInsets()
    .contentShape(Rectangle())
    .onTapGesture { if let id = instance.sessionId, summary != nil { open(id) } }
  }

  private func stop(_ instance: McpInstanceInfo) async {
    do {
      try await host.client.stopMcp(serverId: server.id, instance: instance.id)
    } catch {
      model.show(String(localized: "Could not stop it: \(error.localizedDescription)"), ok: false)
    }
    await read()
  }
}

/// Which projects get a server: every one, only some or all but some.
private struct McpProjectsPage: View {
  let model: MarketplaceModel
  let serverId: String

  private var host: HostModel { model.host }
  private var server: MarketServer? { model.keptServer(serverId) }

  var body: some View {
    let mode = server?.projects?.mode ?? "all"
    let paths = server?.projects?.paths ?? []
    Form {
      Section {
        ChoiceRow(title: Text("All projects"), on: mode == "all") { save(nil) }
        ChoiceRow(title: Text("Only these"), on: mode == "only") { save(McpProjects(mode: "only", paths: paths)) }
        ChoiceRow(title: Text("All but these"), on: mode == "except") {
          save(McpProjects(mode: "except", paths: paths))
        }
      }
      if mode != "all" {
        Section {
          if host.projects.isEmpty {
            Text("No projects on this computer yet.").foregroundStyle(Palette.ink3)
          }
          ForEach(host.projects) { project in
            Toggle(
              isOn: Binding(
                get: { paths.contains(project.path) },
                set: { on in
                  let next = on ? paths + [project.path] : paths.filter { $0 != project.path }
                  save(McpProjects(mode: mode, paths: next))
                })
            ) {
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: project.name)
                McpPath(path: project.path).foregroundStyle(Palette.ink3)
              }
            }
          }
        } header: {
          Text(mode == "only" ? "Only these" : "All but these")
        }
      }
    }
    .formPage(Text("Projects"), computer: host)
  }

  private func save(_ projects: McpProjects?) {
    Task { await model.changeServer(serverId) { $0.projects = projects } }
  }
}

/// The run settings' words, as the desktop's Settings › How it runs has them.
enum McpRunWords {
  static func title(_ mode: String) -> String {
    switch mode {
    case "folder": String(localized: "One per folder")
    case "all": String(localized: "One for all sessions")
    case "agent": String(localized: "Let each agent run it")
    default: String(localized: "One per session")
    }
  }

  static func line(_ mode: String) -> String {
    switch mode {
    case "folder": String(localized: "Sessions in the same folder share it, for a server that indexes a project.")
    case "all":
      String(localized: "Every session shares it, for a server that keeps no state, such as docs or search.")
    case "agent":
      String(
        localized:
          "As before Tutti ran servers: each agent starts its own copy and gets its keys, and calls are not filtered or recorded."
      )
    default:
      String(
        localized:
          "Started in the session’s folder the first time a tool is called, so nothing is shared between sessions.")
    }
  }

  static func minutes(_ minutes: Int) -> String {
    minutes >= 60
      ? String(localized: "\(minutes / 60) hours") : String(localized: "\(minutes) minutes")
  }

  static func seconds(_ seconds: Int) -> String {
    seconds >= 60
      ? String(localized: "\(seconds / 60) minutes") : String(localized: "\(seconds) seconds")
  }
}
