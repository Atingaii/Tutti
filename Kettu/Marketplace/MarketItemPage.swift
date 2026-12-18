import KettuKit
import SwiftUI

/// Unified item page for catalog MCP servers and skills: 72pt hero with full-width Install CTA,
/// three-column facts strip, `Before you install` transparency card, type-specific sections,
/// publisher links and related items.
struct MarketItemPage: View {
  let model: MarketplaceModel
  let item: MarketItem
  @State private var sheet: MarketSheet?
  @State private var confirming = false
  @State private var skillFiles: SkillFilesResult?
  @State private var insight: McpServerInsight?
  @State private var openServerManage = false

  private var host: HostModel { model.host }

  /// The catalog's entry for a kept server, which knows its publisher and links.
  private var catalogServer: CatalogServer? {
    switch item {
    case .server(let s): s
    case .kept(let k):
      model.catalog?.sections.flatMap(\.items).first { $0.id == k.id }
        ?? model.search?.items.first { $0.id == k.id }
    default: nil
    }
  }

  private var keptServer: MarketServer? {
    switch item {
    case .server(let s): model.keptServer(matching: s)
    case .kept(let k): model.keptServer(k.id) ?? k
    default: nil
    }
  }

  private var catalogSkill: CatalogSkill? {
    switch item {
    case .skill(let s): s
    case .keptSkill(let k): model.skills?.catalog.first { $0.id == k.id }
    default: nil
    }
  }

  private var keptSkill: MarketSkill? {
    switch item {
    case .skill(let s): model.keptSkill(s.id)
    case .keptSkill(let k): model.keptSkill(k.id) ?? k
    default: nil
    }
  }

  /// The plugin this kept server or skill came with, which alone removes it.
  private var fromPlugin: InstalledKettuPlugin? {
    guard let id = keptServer?.id ?? keptSkill?.id else { return nil }
    return model.kettuPlugins.plugin(ofItem: id)
  }

  private var art: MarketTileArt {
    if let catalogServer { return model.art(.server(catalogServer)) }
    return model.art(item)
  }

  var body: some View {
    Form {
      switch item {
      case .server, .kept: serverBody
      case .skill, .keptSkill: skillBody
      }
    }
    .deskForm()
    .contentMargins(.top, -10, for: .scrollContent)
    .navigationTitle(Text(verbatim: ""))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        moreMenu
      }
    }
    .navigationDestination(isPresented: $openServerManage) {
      if let kept = keptServer {
        McpServerPage(model: model, serverId: kept.id)
      }
    }
    .sheet(item: $sheet) { MarketSheetView(model: model, sheet: $0) }
    .overlay(alignment: .bottom) {
      if let toast = model.toast, sheet == nil {
        MarketToastView(toast: toast) { model.toast = nil }
          .padding(.bottom, 10)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .id(toast.id)
      }
    }
    .animation(.snappy, value: model.toast)
    .confirmationDialog(uninstallTitle, isPresented: $confirming, titleVisibility: .visible) {
      Button(uninstallVerb, role: .destructive) { Task { await uninstall() } }
    } message: {
      Text(uninstallBody)
    }
    .task {
      if let url = model.siteURL(catalogServer.map(MarketItem.server) ?? item) { await SiteIcons.shared.load([url]) }
      await loadSkillFilesIfAvailable()
      if let kept = keptServer, let read = try? await host.client.mcpInsight(serverId: kept.id) {
        insight = read.first { $0.serverId == kept.id }
      }
    }
  }

  // MARK: Toolbar menu

  private var moreMenu: some View {
    Menu {
      if let link = shareLink {
        ShareLink(item: link) {
          Label("Share", image: .share)
        }
      }
      if let kept = keptServer {
        Button {
          openServerManage = true
        } label: {
          Label("Manage on \(host.displayName)", image: .sliders)
        }
        Button {
          sheet = .serverAgents(kept)
        } label: {
          Label("Choose agents…", image: .users)
        }
        if !kept.spec.inputs.isEmpty {
          Button {
            sheet = .keys(kept)
          } label: {
            Label("Change keys…", image: .key)
          }
        }
        if kept.spec.oauthFlow != nil {
          Button {
            sheet = .connect(nil, kept)
          } label: {
            Label("Sign in again…", image: .refresh)
          }
          if case .connected? = model.connections[kept.id] {
            Button {
              Task { await model.disconnect(kept) }
            } label: {
              Label("Sign out", image: .unlink)
            }
          }
        }
      } else if let kept = keptSkill {
        Button {
          sheet = .skillAgents(kept)
        } label: {
          Label("Choose agents…", image: .users)
        }
      }
      if let repo = reportURL {
        Link(destination: repo) {
          Label("Report a problem", image: .flag)
        }
      }
      if (keptServer != nil || keptSkill != nil), fromPlugin == nil {
        Divider()
        Button(role: .destructive) {
          confirming = true
        } label: {
          Label(uninstallVerb, image: .trash)
        }
        .destructiveMenuIcon()
      }
    } label: {
      Image(icon: .more)
    }
    .menuOrder(.fixed)
    .accessibilityLabel(Text("More options"))
  }

  private var officialItem: Bool {
    if case .kept = item { return catalogServer?.official == true }
    if case .keptSkill = item { return catalogSkill?.isOfficial == true }
    if case .skill(let skill) = item { return skill.isOfficial }
    return item.official
  }

  private var description: String? {
    switch item {
    case .server(let s): s.shownDescription(locale: WorkflowLocale.code)
    case .kept: catalogServer?.shownDescription(locale: WorkflowLocale.code)
    case .skill(let s): s.description
    case .keptSkill(let k): k.description
    }
  }

  private var shareLink: URL? {
    let link: String? =
      switch item {
      case .server, .kept: catalogServer?.repository ?? catalogServer?.website
      case .skill, .keptSkill: catalogSkill?.repository
      }
    return link.flatMap(URL.init(string:))
  }

  private var reportURL: URL? {
    guard let url = shareLink, url.host() == "github.com" else { return nil }
    return url.appending(path: "issues")
  }

  private func loadSkillFilesIfAvailable() async {
    if let kept = keptSkill {
      skillFiles = await model.loadSkillFiles(id: kept.id, kind: "installed")
    } else if let catalog = catalogSkill {
      skillFiles = await model.loadSkillFiles(id: catalog.id)
    }
  }

  // MARK: Servers

  @ViewBuilder private var serverBody: some View {
    let spec = keptServer?.spec ?? catalogServer?.spec
    let publisher =
      catalogServer?.publisher.isEmpty == false
      ? (catalogServer?.publisher ?? "")
      : String(localized: "Added by you")
    let runsText: String = {
      guard let spec else { return "—" }
      return spec.isRemote ? String(localized: "Remote") : String(localized: "Local")
    }()
    let versionText = catalogServer?.version ?? keptServer?.version ?? "—"

    Section {
      MarketItemHero(
        art: art,
        title: catalogServer?.shownTitle(locale: WorkflowLocale.code) ?? item.title,
        publisher: publisher,
        verified: officialItem,
        kindLabel: String(localized: "MCP server"),
        description: description,
        host: host,
        installed: keptServer != nil
      ) {
        serverPrimaryButton
      }
    }

    Section {
      MarketFactsStrip(columns: [
        .init(
          "Works with",
          value: MarketAgentMarks(
            agentIds: MarketAgents.all.ids(in: model, skills: false),
            size: 13,
            text: Text("All your agents"))),
        .init("Runs", text: runsText),
        .init("Version", value: Text(verbatim: versionText).monospacedDigit()),
      ])
    }

    if let spec {
      MarketServerBeforeInstallSection(
        host: host, title: item.title, publisher: publisher, spec: spec, website: catalogServer?.website)
    }

    if let plugin = fromPlugin { PluginOriginSection(model: model, plugin: plugin) }

    if let kept = keptServer {
      installedServerSections(kept)
    }

    linksSection(
      publisher: catalogServer?.publisher,
      repository: catalogServer?.repository,
      website: catalogServer?.website)
    oftenInstalledSection(serverNeighbours)
  }

  @ViewBuilder private var serverPrimaryButton: some View {
    if let kept = keptServer {
      if kept.spec.oauthFlow != nil, case .needsReconnect? = model.connections[kept.id] {
        MarketBlueCapsuleButton(title: Text("Sign in again")) {
          sheet = .connect(nil, kept)
        }
      } else {
        MarketGrayCapsuleButton(title: Text("Installed"), icon: .check, tint: Palette.ink2) {
          openServerManage = true
        }
      }
    } else if let server = catalogServer {
      MarketBlueCapsuleButton(title: Text("Install"), busy: model.busy.contains(server.id)) {
        if server.spec.oauthFlow != nil || !server.spec.inputs.isEmpty {
          sheet = .install(server)
        } else {
          Task {
            await model.installServer(server, agents: .all, values: [:]) {
              if let kept = model.keptServer(matching: server) {
                sheet = .serverAgents(kept)
              }
            }
          }
        }
      }
    }
  }

  @ViewBuilder private func installedServerSections(_ kept: MarketServer) -> some View {
    if let tools = insight?.tools, !tools.isEmpty {
      Section {
        ForEach(tools.prefix(5), id: \.name) { tool in
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: tool.name)
              .font(Typography.mono(13.5, relativeTo: .footnote, weight: .medium))
              .foregroundStyle(Palette.ink)
            if !tool.summary.isEmpty {
              Text(verbatim: tool.summary)
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .lineLimit(2)
            }
          }
          .padding(.vertical, 2)
        }
        if tools.count > 5 {
          Button {
            openServerManage = true
          } label: {
            Text("See all \(tools.count) tools")
              .foregroundStyle(Palette.control)
          }
        }
      } header: {
        Text("What it can do")
      }
    }

    Section {
      Toggle(
        isOn: Binding(
          get: { kept.on },
          set: { on in Task { await model.changeServer(kept.id) { $0.on = on } } })
      ) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Turned on")
          Text("On \(host.displayName)").font(.footnote).foregroundStyle(.secondary)
        }
      }
      NavigationLink {
        McpServerPage(model: model, serverId: kept.id)
      } label: {
        Label("Manage tools, agents & activity", image: .sliders)
      }
    } header: {
      Text("On \(host.displayName)")
    }
  }

  /// Others from the same group of the catalog.
  private var serverNeighbours: [MarketItem] {
    guard let id = catalogServer?.id ?? keptServer?.id else { return [] }
    let section = model.catalog?.sections.first { $0.id != "featured" && $0.items.contains { $0.id == id } }
    return (section?.items ?? []).filter { $0.id != id }.prefix(3).map(MarketItem.server)
  }

  // MARK: Skills

  @ViewBuilder private var skillBody: some View {
    let publisher = catalogSkill?.publisher ?? String(localized: "You")
    let version = String((catalogSkill?.version ?? keptSkill?.version ?? "—").prefix(7))

    Section {
      MarketItemHero(
        art: art,
        title: item.title,
        publisher: publisher,
        verified: officialItem,
        kindLabel: String(localized: "Skill"),
        description: description,
        host: host,
        installed: keptSkill != nil
      ) {
        skillPrimaryButton
      }
    }

    Section {
      MarketFactsStrip(columns: [
        .init(
          "Works with",
          value: MarketAgentMarks(
            agentIds: MarketAgents.all.ids(in: model, skills: true),
            size: 13,
            text: Text("All your agents"))),
        .init("Runs", text: String(localized: "Instructions")),
        .init("Version", value: Text(verbatim: version).monospacedDigit()),
      ])
    }

    Section {
      MarketBeforeInstallRow(
        icon: .sparkles,
        title: Text("Prompt instructions only"),
        detail: Text("Agents read this skill when a task calls for it; no background process runs.")
      )
      MarketBeforeInstallRow(
        icon: .checkCircle,
        title: Text("No sign-in needed"),
        detail: Text("Stored in your Kettu library on \(host.displayName).")
      )
      if let tools = catalogSkill?.allowedTools, !tools.isEmpty {
        HStack(alignment: .top, spacing: 12) {
          Image(icon: .terminal)
            .font(Typography.icon(17))
            .foregroundStyle(Palette.ink2)
            .frame(width: 24, height: 24)
          VStack(alignment: .leading, spacing: 6) {
            Text("Uses agent tools")
              .font(Typography.scaled(15, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            MarketChips(names: tools)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 3)
      }
    } header: {
      Text("Before you install")
    }

    if let plugin = fromPlugin { PluginOriginSection(model: model, plugin: plugin) }

    if let kept = keptSkill {
      Section {
        Toggle(
          isOn: Binding(
            get: { kept.on },
            set: { on in Task { await model.changeSkill(kept.id) { $0.on = on } } })
        ) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Turned on")
            Text("On \(host.displayName)").font(.footnote).foregroundStyle(.secondary)
          }
        }
      } header: {
        Text("On \(host.displayName)")
      }
      MarketChooseAgents(model: model, agents: kept.agents, skills: true) { next in
        Task { await model.changeSkill(kept.id) { $0.agents = next } }
      }
    }

    Section {
      Text(
        "Your agents automatically load \(item.title) whenever your request matches what it helps with, keeping sessions fast when you don't need it."
      )
      .font(Typography.scaled(14, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink2)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.vertical, 2)
    } header: {
      Text("When agents use it")
    }

    if let skillFiles {
      MarketSkillFilesSection(files: skillFiles)
    }

    linksSection(
      publisher: catalogSkill?.publisher,
      repository: catalogSkill?.repository ?? keptSkill.flatMap { $0.source == "github" ? $0.origin : nil },
      website: nil)
    oftenInstalledSection(
      (model.skills?.catalog ?? []).filter { $0.publisher == catalogSkill?.publisher && $0.id != catalogSkill?.id }
        .prefix(3).map(MarketItem.skill))
  }

  @ViewBuilder private var skillPrimaryButton: some View {
    if let kept = keptSkill {
      MarketGrayCapsuleButton(title: Text("Installed"), icon: .check, tint: Palette.ink2) {
        sheet = .skillAgents(kept)
      }
    } else if let skill = catalogSkill {
      let key = "skill:\(skill.id)"
      MarketBlueCapsuleButton(title: Text("Install"), busy: model.busy.contains(key)) {
        Task {
          let ok = await model.installSkill(.catalog(id: skill.id), agents: .all, key: key) {
            if let kept = model.keptSkill(skill.id) { sheet = .skillAgents(kept) }
          }
          if ok { await loadSkillFilesIfAvailable() }
        }
      }
    }
  }

  // MARK: Shared sections

  @ViewBuilder private func linksSection(publisher: String?, repository: String?, website: String?) -> some View {
    let source = repository.flatMap(URL.init(string:))
    let site = website.flatMap(URL.init(string:))
    if publisher != nil || source != nil || site != nil {
      Section {
        if let publisher, !publisher.isEmpty {
          NavigationLink {
            MarketPublisherPage(model: model, publisher: publisher)
          } label: {
            LabeledContent {
              HStack(spacing: 4) {
                Text(verbatim: publisher)
                if officialItem { MarketVerified(size: 14) }
              }
            } label: {
              Label("Publisher", image: .user)
            }
          }
        }
        if let site {
          OutLink(
            title: Text("Website"), icon: .globe, value: Text(verbatim: site.host() ?? site.absoluteString), url: site)
        }
        if let source {
          OutLink(
            title: Text("Source code"), icon: .sourceCode, value: Text(verbatim: source.lastPathComponent), url: source)
        }
        if let source, source.host() == "github.com" {
          OutLink(title: Text("Report a problem"), icon: .flag, url: source.appending(path: "issues"))
        }
      } header: {
        Text("About")
      }
    }
  }

  @ViewBuilder private func oftenInstalledSection(_ items: [MarketItem]) -> some View {
    if !items.isEmpty {
      Section {
        ForEach(items) { MarketItemRow(model: model, item: $0, sheet: $sheet) }
      } header: {
        MarketGroupHeader(title: Text("Often installed with it")) { EmptyView() }
      }
    }
  }

  // MARK: Removing

  private var uninstallTitle: String {
    String(localized: "Uninstall \(item.title)?")
  }

  private var uninstallVerb: String {
    if case .skill = item { return String(localized: "Remove") }
    if case .keptSkill = item { return String(localized: "Remove") }
    return String(localized: "Uninstall")
  }

  private var uninstallBody: String {
    keptSkill != nil
      ? String(localized: "Agents' new sessions start without it, and its files are deleted from \(host.displayName).")
      : String(localized: "New sessions start without it, and its keys are deleted from \(host.displayName).")
  }

  private func uninstall() async {
    if let kept = keptSkill {
      await model.removeSkill(kept)
    } else if let kept = keptServer {
      await model.uninstallServer(kept)
    }
  }
}

/// What one publisher lists in the catalogs: delegates to the unified public publisher page.
struct MarketPublisherPage: View {
  let model: MarketplaceModel
  let publisher: String

  var body: some View {
    MarketPublicPublisherPage(
      model: model,
      handle: publisher.hasPrefix("@") ? String(publisher.dropFirst()) : nil,
      displayName: publisher,
      verified: true)
  }
}

/// A value a server asks for: its name in mono over the field, a password field for a secret.
struct MarketField: View {
  let input: McpInput
  @Binding var value: String
  /// The computer already holds a value for it.
  var kept = false
  @FocusState private var focused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        Text(verbatim: input.name).font(Typography.mono(12, relativeTo: .caption)).foregroundStyle(.secondary)
        if kept {
          Text("Kept on the computer").font(.caption).foregroundStyle(.tertiary)
        } else if input.required {
          Text("Required").font(.caption).foregroundStyle(.tertiary)
        }
      }
      Group {
        if input.secret {
          SecureField(input.name, text: $value)
        } else {
          TextField(input.name, text: $value)
        }
      }
      .font(Typography.mono(14))
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .focused($focused)
      if let description = input.description, !description.isEmpty {
        Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
      }
    }
    .padding(.vertical, 2)
    .contentShape(Rectangle())
    .onTapGesture { focused = true }
  }
}

/// A warning line, as for a plugin's hooks.
struct MarketWarning: View {
  let text: Text

  var body: some View {
    Label {
      text.font(.subheadline).fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(icon: .alert).foregroundStyle(Palette.warning)
    }
  }
}

/// Names in mono chips that wrap.
struct MarketChips: View {
  let names: [String]

  var body: some View {
    MarketFlow(spacing: 5) {
      ForEach(names, id: \.self) { name in
        Text(verbatim: name)
          .font(Typography.mono(12, relativeTo: .caption))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      }
    }
  }
}

/// Lays its children out in rows, wrapping when one is full.
struct MarketFlow: Layout {
  var spacing: CGFloat = 6

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let proposedWidth = GeometrySafety.proposalWidth(proposal.width)
    let limit = proposedWidth ?? .infinity
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    var x: CGFloat = 0
    var y: CGFloat = 0
    var line: CGFloat = 0
    var widest: CGFloat = 0
    for subview in subviews {
      let raw = subview.sizeThatFits(.unspecified)
      let width = GeometrySafety.nonNegativeFinite(raw.width)
      let height = GeometrySafety.nonNegativeFinite(raw.height)
      if x > 0, x + width > limit {
        y += line + gap
        x = 0
        line = 0
      }
      x += width + gap
      widest = max(widest, x - gap)
      line = max(line, height)
    }
    return CGSize(width: proposedWidth ?? widest, height: y + line)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    var x = bounds.minX
    var y = bounds.minY
    var line: CGFloat = 0
    for subview in subviews {
      let raw = subview.sizeThatFits(.unspecified)
      let size = CGSize(
        width: GeometrySafety.nonNegativeFinite(raw.width),
        height: GeometrySafety.nonNegativeFinite(raw.height)
      )
      if x > bounds.minX, x + size.width > bounds.maxX {
        y += line + gap
        x = bounds.minX
        line = 0
      }
      subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
      x += size.width + gap
      line = max(line, size.height)
    }
  }
}
