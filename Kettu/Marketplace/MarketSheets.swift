import KettuKit
import SwiftUI

/// The Marketplace's sheets: which agents get a server or skill, connecting, and adding your own.
struct MarketSheetView: View {
  let model: MarketplaceModel
  let sheet: MarketSheet
  /// Asks for a sheet to follow this one once it closes.
  var follow: (MarketSheet) -> Void = { _ in }
  @State private var height: CGFloat = 400

  var body: some View {
    if sheet.tall {
      tall.modifier(McpSheetGround(on: sheet.mcp))
    } else {
      short
    }
  }

  @ViewBuilder private var tall: some View {
    switch sheet {
    case .addServer: McpAddSheet(model: model)
    case .importMcp(let row): McpImportSheet(model: model, given: row)
    case .terminalOn(let target): McpTerminalOnSheet(model: model, target: target)
    case .terminalOff(let row): McpTerminalOffSheet(model: model, row: row)
    case .terminalDrift(let row): McpTerminalDriftSheet(model: model, row: row)
    case .terminalRestore(let row): McpTerminalRestoreSheet(model: model, row: row)
    case .toolReview(let id, let title):
      McpToolReviewSheet(
        host: model.host, serverId: id, title: title, changes: McpLibrary.of(model.host).toolChanges[id])
    case .skillFolder: SkillFolderSheet(model: model, follow: follow)
    case .importAll: MarketUnifiedImportSheet(model: model)
    case .bundle(let plan, let kept): BundleSheet(model: model, plan: plan, kept: kept)
    case .pluginInstall(let source, let title): PluginConsentSheet(model: model, source: source, title: title)
    case .pluginUpdate(let id): PluginUpdateSheet(model: model, pluginId: id)
    case .publishFolder: PublishFolderSheet(model: model)
    case .publishCheck(let path, let draftId): PublishCheckSheet(model: model, path: path, draftId: draftId)
    case .publishFlow(let path, let draftId): MarketPublishFlowSheet(model: model, initialPath: path, draftId: draftId)
    case .editListing(let listing): EditListingSheet(model: model, listing: listing)
    case .files(let listing, let version): VersionFilesSheet(model: model, listing: listing, version: version)
    default: EmptyView()
    }
  }

  private var short: some View {
    Group {
      switch sheet {
      case .connect(let server, let kept):
        MarketInstallFlowSheet(model: model, server: server, kept: kept, startImmediately: kept != nil)
      case .install(let server):
        MarketInstallFlowSheet(model: model, server: server, kept: nil)
      case .installSkill(let skill): InstallSkillSheet(model: model, skill: skill)
      case .serverAgents(let server): AgentsSheet(model: model, kind: .server(server))
      case .skillAgents(let skill): AgentsSheet(model: model, kind: .skill(skill))
      case .keys(let server): KeysSheet(model: model, server: server)
      case .addSkill: AddSkillSheet(model: model)
      case .addFromGitHub: MarketGitHubAddSheet(model: model, follow: follow)
      case .addPlugin: AddPluginSheet(model: model, follow: follow)
      case .addWorkflow: AddWorkflowSheet(model: model)
      case .added(let added): AddedServerSheet(model: model, added: added)
      case .communitySkill(let pick): CommunitySkillSheet(model: model, pick: pick)
      case .report(let id, let name): ReportSheet(model: model, listingId: id, name: name)
      case .profile(let handle): ProfileSheet(model: model, current: handle)
      default: EmptyView()
      }
    }
    .marketSheet(height: $height)
  }
}

/// The agents a server or skill can be given, each with a check; all by default.
struct AgentChecks: View {
  let model: MarketplaceModel
  @Binding var chosen: Set<String>
  var forSkills = false

  var body: some View {
    MarketSheetCard {
      ForEach(model.agents, id: \.id) { agent in
        let takes = !forSkills || MarketplaceModel.takesSkills(agent.id)
        Button {
          if chosen.contains(agent.id) { chosen.remove(agent.id) } else { chosen.insert(agent.id) }
        } label: {
          AgentLine(
            agent: agent,
            note: takes ? MarketAgentNote.of(agent, model: model) : String(localized: "Takes no Skills folder yet")
          ) {
            MarketCheck(on: takes && chosen.contains(agent.id))
          }
        }
        .buttonStyle(.plain)
        .disabled(!takes)
        .opacity(takes ? 1 : 0.5)
      }
    }
  }

  /// The choice to store: every agent, agents added later too, or the ones checked.
  static func choice(_ chosen: Set<String>, model: MarketplaceModel, forSkills: Bool = false) -> MarketAgents {
    let all = model.agents.filter { !forSkills || MarketplaceModel.takesSkills($0.id) }.map(\.id)
    return Set(all).isSubset(of: chosen) ? .all : .some(all.filter(chosen.contains))
  }
}

/// An agent in a sheet: its mark, its name over how it takes the item, and what ends the row.
struct AgentLine<Trailing: View>: View {
  let agent: AgentStatus
  let note: String
  @ViewBuilder var trailing: Trailing

  var body: some View {
    HStack(spacing: 12) {
      Bubble(size: 32) { AgentMark(agent.id, size: 19) }
      VStack(alignment: .leading, spacing: 1) {
        Text(agent.name)
        Text(note).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 8)
      trailing
    }
    .frame(minHeight: 56)
    .contentShape(Rectangle())
  }
}

/// How an item reaches an agent, under its name.
enum MarketAgentNote {
  @MainActor static func of(_ agent: AgentStatus, model: MarketplaceModel) -> String {
    AgentMark.harness(agent.id) == "opencode"
      ? String(localized: "Takes it from its next start") : model.host.harnessName(agent.id)
  }
}

/// The primary button at a sheet's foot.
struct SheetButton: View {
  let title: Text
  var busy = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      if busy { DotMatrix(phase: .chase, size: 16, tint: Palette.primaryInk) } else { title }
    }
    .buttonStyle(.primary(.large, fill: true))
    .padding(.top, 14)
  }
}

/// A sheet's row that names a choice and opens its menu.
struct SheetMenuRow<Items: View>: View {
  let title: Text
  let value: Text
  @ViewBuilder var items: Items

  var body: some View {
    HStack {
      title
      Spacer(minLength: 8)
      Menu {
        items
      } label: {
        MenuValue(text: value)
      }
    }
    .frame(minHeight: 46)
  }
}

/// A sheet's text field for a link or a name, in mono.
struct SheetField: View {
  let prompt: String
  @Binding var text: String

  var body: some View {
    TextField(prompt, text: $text)
      .font(Typography.mono(14))
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .frame(minHeight: 46)
  }
}

// MARK: Connect

/// Connect: which agents get it, then the sign-in. GitHub's device code is shown here, large, with
/// where to enter it; a browser sign-in returns only to the computer, so the server is added and
/// its sign-in finished there.
private struct ConnectSheet: View {
  let model: MarketplaceModel
  let server: CatalogServer?
  let kept: MarketServer?
  @State private var copied = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL

  private var id: String { server?.id ?? kept?.id ?? "" }
  private var title: String { server?.title ?? kept?.title ?? "" }
  private var flow: String? { (server?.spec ?? kept?.spec)?.oauthFlow }
  private var art: MarketTileArt {
    if let server { return model.art(.server(server)) }
    if let kept { return model.art(.kept(kept)) }
    return .tinted(MarketTileArt.server, .slate)
  }

  var body: some View {
    let state = model.connecting?.serverId == id ? model.connecting?.phase : nil
    VStack(alignment: .leading, spacing: 0) {
      head
      switch state {
      case .waiting(.device(_, let code, let uri, _))?:
        device(code: code, uri: uri)
      case .waiting?, .starting?:
        VStack(spacing: 10) {
          DotMatrix(phase: .chase, size: 22, tint: Palette.ink3)
          Text(
            state == .starting
              ? "Starting the sign-in on \(model.host.displayName)…" : "Finish signing in on \(model.host.displayName)"
          )
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        cancel
      case .failed(let why)?:
        Banner(tone: .bad, icon: .alertCircle) {
          VStack(alignment: .leading, spacing: 2) {
            Text("It didn't connect").fontWeight(.medium)
            Text(verbatim: why).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
          }
        }
        SheetButton(title: flow == "device" ? Text("Get a new code") : Text("Try again")) { start() }
        cancel
      case .ready?:
        EmptyView()
      case nil:
        choose
      }
    }
    .onAppear {
      // A code is asked for at once; the agents are chosen on the server's page.
      if flow == "device", model.connecting?.serverId != id { start() }
    }
    .onChange(of: model.connecting) { _, now in
      // Connected: the sheet closes and the page's toast says who can use it.
      if now == nil, model.toast != nil { dismiss() }
    }
  }

  /// The sheet's head (`.sheet-h`): the service's tile, Connect and how it signs in.
  private var head: some View {
    HStack(spacing: 10) {
      MarketTile(art: art, size: .small)
      VStack(alignment: .leading, spacing: 1) {
        Text("Connect \(title)").font(Typography.navTitle).foregroundStyle(Palette.ink).lineLimit(1)
        Group {
          if flow == "device" {
            Text("Connects with a code at \(title)")
          } else {
            Text("Signs in with a browser on \(model.host.displayName)")
          }
        }
        .font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(1)
      }
      Spacer(minLength: 0)
      SheetCloseButton()
    }
    .padding(.leading, -4)
    .padding(.trailing, -8)
    .padding(.top, 16)
    .padding(.bottom, 12)
    .frame(minHeight: 52)
  }

  /// The code to enter, where to enter it, and the wait for the service.
  private func device(code: String, uri: String) -> some View {
    VStack(spacing: 0) {
      Text(verbatim: code)
        .font(Typography.mono(34, relativeTo: .largeTitle, weight: .semibold))
        .tracking(2)
        .foregroundStyle(Palette.ink)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity)
        .padding(.top, 22)
        .padding(.bottom, 20)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.top, 2)
      Text("Enter it at \(Text(verbatim: Self.shown(uri)).fontWeight(.medium).foregroundStyle(Palette.ink))")
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .multilineTextAlignment(.center)
        .padding(.top, 12)
      HStack(spacing: 8) {
        DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
        Text("Waiting for \(title)…")
      }
      .font(Typography.scaled(14.5, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink3)
      .padding(.top, 16)
      Text("Kettu on \(model.host.displayName) keeps the sign-in, and your agents reach \(title) through Kettu.")
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .lineSpacing(2)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 16)
      HStack(spacing: 8) {
        Button {
          UIPasteboard.general.string = code
          copied = true
        } label: {
          Label(copied ? String(localized: "Copied") : String(localized: "Copy code"), image: copied ? .check : .copy)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.secondary(.large, fill: true))
        Button {
          if let url = URL(string: uri) { openURL(url) }
        } label: {
          HStack(spacing: 6) {
            Text("Open \(title)")
            Image(icon: .external).font(Typography.icon(17))
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary(.large, fill: true))
      }
      .padding(.top, 18)
    }
    .sensoryFeedback(.success, trigger: copied)
  }

  /// "github.com/login/device" for the page's address.
  private static func shown(_ uri: String) -> String {
    guard let url = URL(string: uri), let host = url.host() else { return uri }
    let path = url.path() == "/" ? "" : url.path()
    return host + path
  }

  /// A sign-in that finishes in a browser, which only the computer can open.
  @ViewBuilder private var choose: some View {
    if flow == "device" {
      DotMatrix(phase: .chase, size: 22, tint: Palette.ink3).frame(maxWidth: .infinity).padding(.vertical, 18)
    } else {
      Text("Signing in to \(title) opens a browser on \(model.host.displayName). Finish it in Kettu there.")
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 8)
    }
  }

  private var cancel: some View {
    Button("Cancel") {
      Task { await model.cancelConnect() }
      dismiss()
    }
    .buttonStyle(.secondary(.large, fill: true))
    .padding(.top, 8)
  }

  private func start() {
    Task { await model.connect(server, kept: kept, agents: kept?.agents ?? .all) }
  }
}

/// A device code in large type, a tile per character.
struct CodeTiles: View {
  let code: String

  var body: some View {
    HStack(spacing: 6) {
      ForEach(Array(code.enumerated()), id: \.offset) { _, char in
        if char == "-" {
          Text(verbatim: "–").font(Typography.mono(24)).foregroundStyle(.tertiary).frame(width: 10)
        } else {
          Text(String(char))
            .font(Typography.mono(24).weight(.semibold))
            .frame(width: 34, height: 46)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 6)
    .padding(.bottom, 4)
    .accessibilityElement()
    .accessibilityLabel(Text(verbatim: code))
  }
}

// MARK: Install

/// Install a server: which agents, and the values it needs.
private struct InstallServerSheet: View {
  let model: MarketplaceModel
  let server: CatalogServer
  @State private var chosen: Set<String> = []
  @State private var values: [String: String] = [:]
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let missing = server.spec.inputs.contains { $0.required && (values[$0.name] ?? "").isEmpty }
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(
        title: String(localized: "Install \(server.title)"),
        note: String(
          localized: "Kettu keeps it on \(model.host.displayName) and hands it to these agents when a session starts."))
      AgentChecks(model: model, chosen: $chosen)
      if !server.spec.inputs.isEmpty {
        MarketSheetCard {
          ForEach(server.spec.inputs, id: \.name) { input in
            MarketField(
              input: input, value: Binding(get: { values[input.name] ?? "" }, set: { values[input.name] = $0 })
            )
            .padding(.vertical, 8)
          }
        }
        .padding(.top, 10)
      }
      SheetButton(title: Text("Install"), busy: model.busy.contains(server.id)) {
        Task {
          let trimmed = values.mapValues { $0.trimmingCharacters(in: .whitespaces) }
          if await model.installServer(server, agents: AgentChecks.choice(chosen, model: model), values: trimmed) {
            dismiss()
          }
        }
      }
      .disabled(chosen.isEmpty || missing)
    }
    .onAppear { chosen = Set(model.agents.map(\.id)) }
  }
}

/// Change a kept server's keys: only what is typed is sent, and the host keeps it.
private struct KeysSheet: View {
  let model: MarketplaceModel
  let server: MarketServer
  @State private var values: [String: String] = [:]
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let typed = values.mapValues { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.value.isEmpty }
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(
        title: String(localized: "Change keys"),
        note: String(
          localized:
            "Sent to \(model.host.displayName) over the encrypted channel and kept in its keychain. Leave a field empty to keep what is there."
        ))
      MarketSheetCard {
        ForEach(server.spec.inputs, id: \.name) { input in
          MarketField(
            input: input, value: Binding(get: { values[input.name] ?? "" }, set: { values[input.name] = $0 }),
            kept: (model.keys[server.id] ?? []).contains(input.name)
          )
          .padding(.vertical, 8)
        }
      }
      SheetButton(title: Text("Save"), busy: model.busy.contains(server.id)) {
        Task { if await model.changeKeys(server, values: typed) { dismiss() } }
      }
      .disabled(typed.isEmpty)
    }
  }
}

/// Install a skill: which agents get it.
private struct InstallSkillSheet: View {
  let model: MarketplaceModel
  let skill: CatalogSkill
  @State private var chosen: Set<String> = []
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(
        title: String(localized: "Install \(MarketText.title(skill.name))"),
        note: String(
          localized: "Kettu keeps it on \(model.host.displayName) and hands it to these agents when a session starts."))
      AgentChecks(model: model, chosen: $chosen, forSkills: true)
      SheetButton(title: Text("Install"), busy: model.busy.contains("skill:\(skill.id)")) {
        Task {
          let agents = AgentChecks.choice(chosen, model: model, forSkills: true)
          if await model.installSkill(.catalog(id: skill.id), agents: agents, key: "skill:\(skill.id)") { dismiss() }
        }
      }
      .disabled(chosen.isEmpty)
    }
    .onAppear { chosen = Set(model.agents.filter { MarketplaceModel.takesSkills($0.id) }.map(\.id)) }
  }
}

// MARK: Agents

/// Which agents get a kept server or skill: a switch per agent, saying how it reaches that agent;
/// one that cannot take it is listed as Not applicable.
private struct AgentsSheet: View {
  enum Kind {
    case server(MarketServer)
    case skill(MarketSkill)
  }

  let model: MarketplaceModel
  let kind: Kind

  private var current: MarketAgents {
    switch kind {
    case .server(let s): model.keptServer(s.id)?.agents ?? s.agents
    case .skill(let s): model.keptSkill(s.id)?.agents ?? s.agents
    }
  }

  var body: some View {
    let skills = if case .skill = kind { true } else { false }
    VStack(alignment: .leading, spacing: 0) {
      switch kind {
      case .server(let server):
        MarketSheetHead(
          title: String(localized: "\(server.title) · Agents"),
          note: String(localized: "Their new sessions get it; sessions already open keep what they started with."))
      case .skill(let skill):
        MarketSheetHead(
          title: String(localized: "\(MarketText.title(skill.name)) · Agents"),
          note: String(localized: "Handed to these agents at the start of each session."))
      }
      MarketSheetCard {
        ForEach(model.agents, id: \.id) { agent in
          let takes = !skills || MarketplaceModel.takesSkills(agent.id)
          AgentLine(agent: agent, note: note(agent, takes: takes, skill: skills)) {
            if takes {
              Toggle(
                agent.name,
                isOn: Binding(get: { current.includes(agent.id) }, set: { set(agent.id, $0, skills: skills) })
              )
              .toggleStyle(.soft).labelsHidden()
            } else {
              Text("Not applicable").font(.subheadline).foregroundStyle(.secondary)
            }
          }
          .opacity(takes ? 1 : 0.5)
        }
      }
    }
  }

  private func note(_ agent: AgentStatus, takes: Bool, skill: Bool) -> String {
    guard skill else { return MarketAgentNote.of(agent, model: model) }
    guard takes else { return String(localized: "\(agent.name) takes no Skills folder yet") }
    switch AgentMark.harness(agent.id) {
    case "claude-code":
      if case .skill(let s) = kind { return String(localized: "As kettu:\(s.name)") }
      return model.host.harnessName(agent.id)
    case "codex": return String(localized: "Extra Skills folder")
    case "opencode": return String(localized: "From its next start")
    default: return model.host.harnessName(agent.id)
    }
  }

  private func set(_ agentId: String, _ on: Bool, skills: Bool) {
    let all = model.agents.filter { !skills || MarketplaceModel.takesSkills($0.id) }.map(\.id)
    var ids: [String] =
      switch current {
      case .all: all
      case .some(let list): list
      }
    if on { ids.append(agentId) } else { ids.removeAll { $0 == agentId } }
    let next: MarketAgents = Set(all).isSubset(of: Set(ids)) ? .all : .some(all.filter(ids.contains))
    Task {
      switch kind {
      case .server(let s): await model.changeServer(s.id) { $0.agents = next }
      case .skill(let s): await model.changeSkill(s.id) { $0.agents = next }
      }
    }
  }
}

// MARK: Adding your own

private struct AddSkillSheet: View {
  let model: MarketplaceModel
  @State private var url = ""
  @Environment(\.dismiss) private var dismiss

  private var valid: Bool {
    URL(string: url.trimmingCharacters(in: .whitespaces)).map { $0.host() == "github.com" } ?? false
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(
        title: String(localized: "Add a skill from GitHub"),
        note: String(
          localized:
            "Kettu copies the skill to \(model.host.displayName) and hands it to every agent that takes Skills."))
      MarketSheetCard {
        SheetField(prompt: "https://github.com/owner/repo", text: $url).keyboardType(.URL)
      }
      Text("A repository, or a folder in it with a SKILL.md.").font(.footnote).foregroundStyle(.secondary)
        .padding(.top, 8)
      SheetButton(title: Text("Add"), busy: model.busy.contains("github:\(url)")) {
        Task {
          let link = url.trimmingCharacters(in: .whitespaces)
          if await model.installSkill(.github(url: link), agents: .all, key: "github:\(link)") { dismiss() }
        }
      }
      .disabled(!valid)
    }
  }
}

/// A workflow someone shared: its file's address on GitHub, or a .yaml file on this iPhone; it
/// waits for approval.
private struct AddWorkflowSheet: View {
  let model: MarketplaceModel
  @State private var url = ""
  @State private var busy = false
  @State private var failure: String?
  @State private var choosing = false
  @Environment(\.dismiss) private var dismiss

  private var link: String { url.trimmingCharacters(in: .whitespaces) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(
        title: String(localized: "Add a workflow someone shared"),
        note: String(
          localized:
            "Paste the address of a workflow file on GitHub, or choose a .yaml file. It can start tasks once you approve it."
        ))
      MarketSheetCard {
        SheetField(prompt: "https://github.com/owner/repo/blob/main/workflow.yaml", text: $url).keyboardType(.URL)
      }
      Group {
        if let failure {
          Text("Couldn't add the workflow: \(failure)").foregroundStyle(Palette.dangerStrong)
        } else if !link.isEmpty && !WorkflowFiles.isFileURL(link) {
          Text("Enter the address of a file in a GitHub repository.")
        } else {
          Text("The file's page or its raw address on GitHub.")
        }
      }
      .font(.footnote)
      .foregroundStyle(.secondary)
      .padding(.top, 8)
      SheetButton(title: Text("Add"), busy: busy) {
        busy = true
        failure = nil
        Task {
          defer { busy = false }
          do {
            let entry = try await model.host.client.addWorkflow(url: link)
            WorkflowLibrary.of(model.host).keep(entry)
            model.toast = MarketToast(
              text: String(localized: "Added \(entry.shownName). Approve it to use it."), ok: true)
            dismiss()
          } catch {
            failure = error.localizedDescription
          }
        }
      }
      .disabled(!WorkflowFiles.isFileURL(link) || busy)
      Button {
        choosing = true
      } label: {
        Label("Choose a .yaml file…", image: .file)
      }
      .buttonStyle(.secondary(.large, fill: true))
      .padding(.top, 8)
    }
    .workflowFileImporter(isPresented: $choosing, library: WorkflowLibrary.of(model.host)) { toast in
      model.toast = toast
      if toast.ok { dismiss() } else { failure = toast.text }
    }
  }
}

/// The MCP sheets' header sits on the same gray as their form, as the frames draw them.
private struct McpSheetGround: ViewModifier {
  let on: Bool

  func body(content: Content) -> some View {
    if on { content.kettuSheet(desk: true) } else { content }
  }
}
