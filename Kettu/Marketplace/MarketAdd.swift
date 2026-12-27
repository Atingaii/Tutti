import KettuKit
import SwiftUI

// Adding your own to a computer: what follows adding an MCP server that signs in, and a skill from
// a folder on it.

/// What follows Add for a server that signs in: GitHub's device code entered here, or a browser
/// sign-in finished on the computer, where its callback lands; or that it could not be checked.
struct AddedServerSheet: View {
  let model: MarketplaceModel
  let added: AddedServer
  @Environment(\.putAway) private var putAway
  @Environment(\.openURL) private var openURL
  @State private var copiedCode = false

  private var host: HostModel { model.host }
  private var server: MarketServer { added.server }

  /// Who it signs in with: GitHub for the device code Kettu has an app for, else the service
  /// named by the URL.
  private var service: String {
    if added.flow == "device" { return "GitHub" }
    let parts = URL(string: server.spec.url ?? "")?.host()?.split(separator: ".").map(String.init) ?? []
    let named = parts.dropLast().last { !["mcp", "api", "www", "app"].contains($0) } ?? parts.first ?? server.name
    return MarketText.title(named)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(title: String(localized: "Connect \(server.name)"))
      MarketSheetCard {
        HStack(spacing: 12) {
          MarketTile(art: .glyph(MarketTileArt.server))
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: server.name).font(Typography.mono(15, relativeTo: .body).weight(.medium))
            Text(verbatim: shortURL).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
          }
          Spacer(minLength: 6)
          Text("Added").font(.subheadline.weight(.medium)).foregroundStyle(Palette.ok)
        }
        .frame(minHeight: 60)
      }
      if let unchecked = added.unchecked {
        note(
          Text(
            "Couldn't check whether \(server.name) needs a sign-in: \(unchecked). Agents get it as you entered it."))
        done
      } else if added.flow == "device" {
        note(Text("It answered that it needs a sign-in with \(service), so Tutti connects it now."))
        device
      } else {
        note(Text("It answered that it needs a sign-in with \(service), which finishes in a browser."))
        MarketSheetCard {
          HStack(alignment: .top, spacing: 12) {
            Image(icon: .laptop).font(Typography.icon(22)).foregroundStyle(Palette.iconInk).frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
              Text("Finish connecting on \(host.displayName)").font(.headline)
              Text("Signing in to \(server.name) opens a browser on \(host.displayName). Connect it from Tutti there.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
          }
          .padding(.vertical, 12)
        }
        .padding(.top, 4)
        note(Text("It stays in Installed as Not connected until then, since you typed it in."))
        done
      }
    }
    .onChange(of: model.connecting) { _, now in
      // Connected: the sheet closes and the page's toast says who can use it.
      if now == nil, added.flow == "device", model.toast != nil { putAway() }
    }
  }

  private var shortURL: String {
    let url = server.spec.url ?? server.spec.runs
    return url.replacing(/^https?:\/\//, with: "").replacing(/\/$/, with: "")
  }

  private func note(_ text: Text) -> some View {
    text.font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 4).padding(.top, 8).padding(.bottom, 10)
  }

  private var done: some View {
    Button {
      putAway()
    } label: {
      Text("Done")
    }
    .buttonStyle(.primary(.large, fill: true))
    .padding(.top, 6)
  }

  @ViewBuilder private var device: some View {
    let state = model.connecting?.serverId == server.id ? model.connecting?.phase : nil
    switch state {
    case .waiting(.device(_, let code, let uri, _))?:
      Text("Enter this code at \(service)").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        .padding(.horizontal, 4).padding(.bottom, 6)
      MarketSheetCard {
        CodeTiles(code: code).padding(.vertical, 8)
        Button {
          SensitiveClipboard.copy(code)
          copiedCode = true
          if let url = URL(string: uri) { openURL(url) }
        } label: {
          Text("Copy code and open \(service)")
        }
        .buttonStyle(.primary(.large, fill: true))
        .padding(.vertical, 10)
        if copiedCode {
          Text("Copied on this device · clears in 60 seconds.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 4)
        }
        HStack(spacing: 8) {
          DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
          Text("Waiting for \(service)…").foregroundStyle(.secondary)
          Spacer(minLength: 0)
        }
        .frame(minHeight: 46)
      }
      note(
        Text(
          "You enter a code at \(service). Tutti on \(host.displayName) keeps the sign-in, and its agents reach the server through Tutti."
        ))
    case .failed(let why)?:
      VStack(alignment: .leading, spacing: 2) {
        Label("It didn't connect", image: .alertCircle)
          .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.danger)
        Text(why).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        Task { await model.connect(nil, kept: server, agents: .all) }
      } label: {
        Text("Get a new code")
      }
      .buttonStyle(.primary(.large, fill: true))
      .padding(.top, 14)
      done
    default:
      HStack(spacing: 8) {
        DotMatrix(phase: .chase, size: 16, tint: Palette.ink3)
        Text("Starting the sign-in on \(host.displayName)…").foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 18)
    }
  }
}

// MARK: From a folder on the computer (skill, plugin, workflow or .mcpb)

/// Unified folder browser on the host: marks folders holding `plugin.json`, `SKILL.md`,
/// a workflow `.yaml` file, or a `.mcpb` MCP bundle, and routes to the matching add flow.
struct SkillFolderSheet: View {
  let model: MarketplaceModel
  var follow: (MarketSheet) -> Void = { _ in }

  var body: some View {
    HostFolderBrowser(
      host: model.host, action: "Choose", verb: "Inspects",
      note: Text(
        "Choose a folder with a SKILL.md, plugin.json, workflow .yaml, or .mcpb bundle on \(model.host.displayName)."
      ),
      mark: { listing in
        if listing.entries.contains(where: { $0.name == "plugin.json" }) { return "plugin.json" }
        if listing.entries.contains(where: { $0.kind == "file" && $0.name == "SKILL.md" }) { return "SKILL.md" }
        if listing.entries.contains(where: { $0.kind == "file" && $0.name.lowercased().hasSuffix(".mcpb") }) {
          return ".mcpb"
        }
        if listing.entries.contains(where: {
          $0.kind == "file"
            && ($0.name.lowercased().hasSuffix(".yaml") || $0.name.lowercased().hasSuffix(".yml"))
        }) {
          return ".yaml"
        }
        return nil
      },
      next: { path, close in
        AnyView(UnifiedFolderAddPage(model: model, path: path, follow: follow, close: close))
      },
      choose: { _ in })
  }
}

/// Inspects a chosen folder on the host to decide whether it holds a plugin, skill, `.mcpb` bundle or workflow.
private struct UnifiedFolderAddPage: View {
  let model: MarketplaceModel
  let path: String
  let follow: (MarketSheet) -> Void
  let close: () -> Void

  enum DetectedKind {
    case checking
    case skill
    case plugin
    case bundle(filePath: String)
    case empty(String)
  }

  @State private var detected: DetectedKind = .checking
  @State private var bundleError: String?
  @State private var preparingBundle = false

  var body: some View {
    Group {
      switch detected {
      case .checking:
        Form {
          Section {
            FormLoadingRow().padding(.vertical, 24).formBareRow()
          }
        }
        .formPage(Text("Add from folder"))
      case .skill:
        FolderSkillPage(model: model, path: path, close: close)
      case .plugin:
        Form {
          Section {
            HStack(spacing: 12) {
              MarketTile(art: .glyph(MarketTileArt.plugin), size: .discover)
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: (path as NSString).lastPathComponent)
                  .font(Typography.scaled(16, .semibold, relativeTo: .callout))
                Text("Tutti plugin folder")
                  .font(Typography.scaled(13, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink3)
              }
            }
            .padding(.vertical, 4)
            LabeledContent("Folder") {
              Text(verbatim: InstalledList.homeShort(path))
                .font(Typography.mono(13, relativeTo: .footnote))
                .lineLimit(1)
                .truncationMode(.head)
            }
          }
          Section {
            MarketBlueCapsuleButton(title: Text("Review permissions & install")) {
              let title = (path as NSString).lastPathComponent
              follow(.pluginInstall(.local(path: path), title: title))
              close()
            }
            .formBareRow()
          }
        }
        .formPage(Text("Add a plugin"))
      case .bundle(let filePath):
        Form {
          Section {
            HStack(spacing: 12) {
              MarketTile(art: .glyph(.package), size: .discover)
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: (filePath as NSString).lastPathComponent)
                  .font(Typography.scaled(16, .semibold, relativeTo: .callout))
                Text("Local MCP bundle (.mcpb)")
                  .font(Typography.scaled(13, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink3)
              }
            }
            .padding(.vertical, 4)
            if let bundleError {
              Text(verbatim: bundleError)
                .font(Typography.scaled(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.danger)
            }
          }
          Section {
            MarketBlueCapsuleButton(title: Text("Inspect & install"), busy: preparingBundle) {
              Task { await prepareLocalBundle(filePath) }
            }
            .formBareRow()
          }
        }
        .formPage(Text("Add an MCP bundle"))
      case .empty(let reason):
        Form {
          Section {
            Label {
              Text(verbatim: reason)
                .font(Typography.scaled(14, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink2)
            } icon: {
              Image(icon: .alert).foregroundStyle(Palette.warning)
            }
          }
        }
        .formPage(Text("Nothing to add"))
      }
    }
    .task { await inspect() }
  }

  private func inspect() async {
    if path.lowercased().hasSuffix(".mcpb") {
      detected = .bundle(filePath: path)
      return
    }
    do {
      let listing = try await model.host.client.completePath(path + "/")
      let names = Set(listing.entries.map(\.name))
      if names.contains("plugin.json") || names.contains(".kettu-plugin") {
        detected = .plugin
      } else if names.contains("SKILL.md") {
        detected = .skill
      } else if let mcpb = listing.entries.first(where: { $0.kind == "file" && $0.name.lowercased().hasSuffix(".mcpb") }
      ) {
        detected = .bundle(filePath: (path as NSString).appendingPathComponent(mcpb.name))
      } else {
        detected = .empty(
          String(
            localized:
              "No SKILL.md, plugin.json or .mcpb bundle was found in \(InstalledList.homeShort(path)). Choose the folder that directly contains one."
          ))
      }
    } catch {
      detected = .skill
    }
  }

  private func prepareLocalBundle(_ filePath: String) async {
    preparingBundle = true
    bundleError = nil
    defer { preparingBundle = false }
    do {
      let plan = try await model.host.client.bundlePrepareLocal(path: filePath)
      follow(.bundle(plan, kept: nil))
      close()
    } catch {
      bundleError = error.localizedDescription
    }
  }
}

/// Unified GitHub repository / file URL sheet supporting Skill, Plugin and Workflow.
struct MarketGitHubAddSheet: View {
  enum Kind: String, CaseIterable {
    case skill, plugin, workflow

    var title: LocalizedStringKey {
      switch self {
      case .skill: "Skill"
      case .plugin: "Plugin"
      case .workflow: "Workflow"
      }
    }
  }

  let model: MarketplaceModel
  let follow: (MarketSheet) -> Void
  @State private var kind: Kind = .skill
  @State private var url = ""
  @State private var busy = false
  @State private var failure: String?
  @Environment(\.putAway) private var putAway

  private var trimmed: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      MarketSheetHead(
        title: String(localized: "Add from GitHub"),
        note: String(localized: "Paste a GitHub repository, folder or workflow file URL."))

      Picker(String(localized: "Type"), selection: $kind) {
        ForEach(Kind.allCases, id: \.self) { option in
          Text(option.title).tag(option)
        }
      }
      .pickerStyle(.segmented)

      MarketSheetCard {
        SheetField(prompt: placeholder, text: $url)
      }

      if let failure {
        Text(verbatim: failure)
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.danger)
          .fixedSize(horizontal: false, vertical: true)
      }

      MarketBlueCapsuleButton(title: buttonTitle, busy: busy, disabled: trimmed.isEmpty) {
        submit()
      }
    }
    .onChange(of: url) { _, next in
      let low = next.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if low.hasSuffix(".yaml") || low.hasSuffix(".yml") {
        kind = .workflow
      }
    }
  }

  private var placeholder: String {
    switch kind {
    case .skill: "https://github.com/owner/repo/tree/main/skills/name"
    case .plugin: "https://github.com/owner/repo"
    case .workflow: "https://github.com/owner/repo/blob/main/workflow.yaml"
    }
  }

  private var buttonTitle: Text {
    switch kind {
    case .plugin: Text("Inspect plugin")
    case .workflow: Text("Add workflow")
    case .skill: Text("Install skill")
    }
  }

  private func submit() {
    let link = trimmed
    guard !link.isEmpty else { return }
    failure = nil
    switch kind {
    case .plugin:
      let last = URL(string: link)?.lastPathComponent
      let title = (last?.isEmpty == false ? last : nil) ?? link
      follow(.pluginInstall(.github(url: link), title: title))
      putAway()
    case .workflow:
      busy = true
      Task {
        defer { busy = false }
        do {
          let entry = try await model.host.client.addWorkflow(url: link)
          WorkflowLibrary.of(model.host).keep(entry)
          model.show(String(localized: "Added \(entry.shownName). Approve it in Installed to start tasks."))
          putAway()
        } catch {
          failure = error.localizedDescription
        }
      }
    case .skill:
      busy = true
      Task {
        defer { busy = false }
        let ok = await model.installSkill(.github(url: link), agents: .all, key: "gh-skill:\(link)")
        if ok { putAway() } else { failure = model.toast?.text }
      }
    }
  }
}

/// The skill a folder holds, as the computer read it, and the agents to give it to.
private struct FolderSkillPage: View {
  let model: MarketplaceModel
  let path: String
  let close: () -> Void
  @State private var skill: MarketSkill?
  @State private var failure: String?
  @State private var chosen: Set<String> = []
  @State private var busy = false

  var body: some View {
    Form {
      Section {
        if let skill {
          HStack(spacing: 12) {
            MarketTile(art: .glyph(.sparkles))
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: skill.name).font(Typography.mono(16, relativeTo: .body).weight(.medium))
              if !skill.description.isEmpty {
                Text(verbatim: skill.description).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
              }
            }
          }
          .padding(.vertical, 4)
        } else if let failure {
          Label {
            Text(verbatim: failure).fixedSize(horizontal: false, vertical: true)
          } icon: {
            Image(icon: .alert).foregroundStyle(Palette.warning)
          }
        } else {
          FormLoadingRow()
        }
        LabeledContent {
          Text(verbatim: InstalledList.homeShort(path)).font(Typography.mono(13.5, relativeTo: .footnote))
            .lineLimit(1).truncationMode(.head)
        } label: {
          Label("Folder", image: .folder)
        }
      }
      Section {
        ForEach(model.agents, id: \.id) { agent in
          let takes = MarketplaceModel.takesSkills(agent.id)
          Button {
            if chosen.contains(agent.id) { chosen.remove(agent.id) } else { chosen.insert(agent.id) }
          } label: {
            HStack(spacing: 12) {
              Bubble(size: 32) { AgentMark(agent.id, size: 19) }
              VStack(alignment: .leading, spacing: 1) {
                Text(agent.name).foregroundStyle(.primary)
                if !takes {
                  Text("Takes no Skills folder yet").font(.subheadline).foregroundStyle(.secondary)
                }
              }
              Spacer(minLength: 8)
              MarketCheck(on: takes && chosen.contains(agent.id))
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(!takes)
          .opacity(takes ? 1 : 0.5)
        }
      } header: {
        Text("Agents")
      } footer: {
        FormFootnoteMark {
          if let skill {
            Text(
              "As kettu:\(skill.name). Tutti keeps a copy, so a change in the folder needs Update on the skill's page.")
          }
        }
      }
    }
    .formPage(Text("Add a skill"))
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        if busy {
          DotMatrix(phase: .chase, size: 16, tint: Palette.ink3)
        } else {
          Button("Add", image: .check, action: add)
            .disabled(skill == nil || chosen.isEmpty)
        }
      }
    }
    .task {
      chosen = Set(model.agents.filter { MarketplaceModel.takesSkills($0.id) }.map(\.id))
      do {
        skill = try await model.host.client.addSkill(.local(path: path))
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func add() {
    guard let skill else { return }
    let all = model.agents.filter { MarketplaceModel.takesSkills($0.id) }.map(\.id)
    let agents: MarketAgents = Set(all).isSubset(of: chosen) ? .all : .some(all.filter(chosen.contains))
    busy = true
    Task {
      defer { busy = false }
      if await model.keepSkill(skill, agents: agents) { close() }
    }
  }
}
