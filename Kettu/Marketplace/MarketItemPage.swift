import KettuKit
import SwiftUI

/// The page of an MCP server or a skill from a catalog: what it is, which computers have it, what
/// it can do, and where it comes from.
struct MarketItemPage: View {
  /// The computer whose catalog it was found in.
  let model: MarketplaceModel
  let item: MarketItem
  @Environment(AppModel.self) private var app
  @State private var open: MarketOpen?
  @State private var page: MarketPagePick?
  @State private var removing: HostModel?
  @State private var skillFiles: SkillFilesResult?
  @State private var tools: [McpToolInfo] = []

  // MARK: What it is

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

  private var catalogSkill: CatalogSkill? {
    switch item {
    case .skill(let s): s
    case .keptSkill(let k): model.skills?.catalog.first { $0.id == k.id }
    default: nil
    }
  }

  private var isSkill: Bool {
    switch item {
    case .skill, .keptSkill: true
    default: false
    }
  }

  private var thing: MarketThing? {
    catalogServer.map { .server($0) } ?? catalogSkill.map { .skill($0) }
  }

  private var spec: McpSpec? { catalogServer?.spec ?? models.lazy.compactMap { server(on: $0) }.first?.spec }

  // MARK: Where it is

  private var models: [MarketplaceModel] { app.hosts.map(MarketplaceModel.of) }

  private func server(on model: MarketplaceModel) -> MarketServer? {
    switch item {
    case .server(let s): model.keptServer(matching: s)
    case .kept(let k): model.keptServer(k.id)
    default: nil
    }
  }

  private func skill(on model: MarketplaceModel) -> MarketSkill? {
    switch item {
    case .skill(let s): model.keptSkill(s.id)
    case .keptSkill(let k): model.keptSkill(k.id)
    default: nil
    }
  }

  private func has(_ model: MarketplaceModel) -> Bool { server(on: model) != nil || skill(on: model) != nil }

  private var holders: [MarketplaceModel] { models.filter { $0.host.state.isConnected && has($0) } }

  private var absent: [MarketplaceModel] { models.filter { $0.host.state.isConnected && !has($0) } }

  /// The plugin it came with on the first computer that has it, which alone removes it.
  private var fromPlugin: (model: MarketplaceModel, plugin: InstalledKettuPlugin)? {
    holders.lazy.compactMap { model in
      guard let id = server(on: model)?.id ?? skill(on: model)?.id, let plugin = model.kettuPlugins.plugin(ofItem: id)
      else { return nil }
      return (model, plugin)
    }.first
  }

  // MARK: The page

  var body: some View {
    Form {
      hero
      MarketPlacesSection { model in
        isSkill
          ? model.place(skill(on: model)) { open = MarketOpen(model: model, sheet: .skillAgents($0)) }
          : model.place(server(on: model)) { page = MarketPagePick(hostId: model.host.id, id: $0.id) }
      }
      if isSkill { skillBody } else { serverBody }
      if let from = fromPlugin { PluginOriginSection(model: from.model, plugin: from.plugin) }
      about
      removal
      neighbours
    }
    .deskForm()
    .contentMargins(.top, -6, for: .scrollContent)
    .kettuNavigationTitle(Text(verbatim: ""))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let link = shareLink {
        ToolbarItem(placement: .topBarTrailing) {
          ShareLink(item: link) { Image(icon: .share) }.accessibilityLabel("Share")
        }
      }
    }
    .navigationDestination(item: $page) { pick in
      if let host = app.host(pick.hostId) { McpServerPage(model: .of(host), serverId: pick.id) }
    }
    .modifier(MarketSheetPresenter(open: $open))
    .marketToasts(quiet: open != nil)
    .marketPlacesFollowed()
    .confirmationDialog(
      Text("Remove \(item.title) from \(removing?.displayName ?? "")?"),
      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible,
      presenting: removing
    ) { host in
      Button("Remove", role: .destructive) { Task { await remove(from: .of(host)) } }
    } message: { _ in
      isSkill
        ? Text("New sessions there start without it, and its files are deleted.")
        : Text("New sessions there start without it, and its keys are deleted.")
    }
    .task {
      if let url = model.siteURL(catalogServer.map(MarketItem.server) ?? item) { await SiteIcons.shared.load([url]) }
    }
    .task(id: holders.map(\.host.id)) { await readHere() }
  }

  private var hero: some View {
    Section {
      MarketHero(
        art: catalogServer.map { model.art(.server($0)) } ?? model.art(item),
        title: catalogServer?.shownTitle(locale: WorkflowLocale.code) ?? item.title,
        kind: isSkill ? String(localized: "Skill") : String(localized: "MCP server"), publisher: publisher,
        verified: official, about: description
      ) {
        if let signIn = holders.first(where: needsSignIn), let kept = server(on: signIn) {
          MarketHeroButton(title: Text("Sign in")) { open = MarketOpen(model: signIn, sheet: .connect(nil, kept)) }
        } else if let thing, holders.isEmpty, !absent.isEmpty {
          MarketHeroButton(title: Text("Install"), busy: absent.contains { thing.busy(on: $0) }) { install(thing) }
        } else if let thing, !absent.isEmpty {
          MarketHeroButton(title: Text("Install on more"), quiet: true) { install(thing) }
        }
      }
    }
  }

  private func install(_ thing: MarketThing) {
    let lead = absent.contains { $0 === model } ? model : absent.first ?? model
    thing.start(lead: lead, on: models) { open = MarketOpen(model: lead, sheet: $0) }
  }

  private func needsSignIn(_ model: MarketplaceModel) -> Bool {
    guard let kept = server(on: model), kept.on else { return false }
    return McpLibrary.of(model.host).state(of: kept, connection: model.connections[kept.id]) == .needsSignIn
  }

  private var publisher: String {
    if isSkill { return catalogSkill?.publisher ?? String(localized: "you") }
    if let name = catalogServer?.publisher, !name.isEmpty { return name }
    return catalogServer == nil ? String(localized: "you") : String(localized: "MCP Registry")
  }

  private var official: Bool {
    switch item {
    case .kept: catalogServer?.official == true
    case .keptSkill: catalogSkill?.isOfficial == true
    case .skill(let skill): skill.isOfficial
    case .server(let server): server.official
    }
  }

  private var description: String? {
    switch item {
    case .server(let s): s.shownDescription(locale: WorkflowLocale.code)
    case .kept: catalogServer?.shownDescription(locale: WorkflowLocale.code)
    case .skill(let s): s.description
    case .keptSkill(let k): k.description
    }
  }

  // MARK: What it can do

  @ViewBuilder private var serverBody: some View {
    if !tools.isEmpty { MarketToolsSection(tools: tools, name: item.title, all: openHolder) }
    if let spec {
      MarketServerNeedsSection(
        host: holders.first?.host ?? model.host, title: item.title, spec: spec, website: catalogServer?.website)
    }
  }

  private var openHolder: () -> Void {
    {
      if let model = holders.first, let kept = server(on: model) {
        page = MarketPagePick(hostId: model.host.id, id: kept.id)
      }
    }
  }

  @ViewBuilder private var skillBody: some View {
    Section {
      MarketBeforeInstallRow(
        icon: .sparkles, title: Text("Instructions your agents read"),
        detail: Text("They load it when what you ask matches what it helps with. Nothing runs in the background."))
      if let used = catalogSkill?.allowedTools, !used.isEmpty {
        MarketBeforeInstallRow(
          icon: .wrench, title: Text("Uses the agent’s own tools"),
          detail: Text(verbatim: used.joined(separator: ", ")))
      }
    } header: {
      Text("What it does")
    }
    if let skillFiles { MarketSkillFilesSection(files: skillFiles) }
  }

  // MARK: About

  @ViewBuilder private var about: some View {
    let version = catalogServer?.version ?? catalogSkill?.version ?? models.lazy.compactMap(versionHere).first
    let repository =
      catalogServer?.repository ?? catalogSkill?.repository
      ?? holders.lazy.compactMap { skill(on: $0) }.first { $0.source == "github" }?.origin
    let source = repository.flatMap(URL.init(string:))
    let site = catalogServer?.website.flatMap(URL.init(string:))
    let named = catalogServer?.publisher ?? catalogSkill?.publisher
    if version != nil || source != nil || site != nil || named?.isEmpty == false || !holders.isEmpty {
      Section {
        if let version { LabeledContent("Version") { Text(verbatim: String(version.prefix(12))).monospacedDigit() } }
        if let named, !named.isEmpty {
          NavigationLink {
            MarketPublisherPage(model: model, publisher: named)
          } label: {
            LabeledContent("Publisher") { Text(verbatim: named) }
          }
        }
        if let site { MarketOutRow(title: Text("Website"), url: site) }
        if let source { MarketOutRow(title: Text("Source"), url: source) }
        if !holders.isEmpty {
          MarketActionRow(title: Text("Check for updates"), busy: checking) { Task { await check() } }
        }
        if let source, source.host() == "github.com" {
          MarketOutRow(title: Text("Report…"), url: source.appending(path: "issues"), bare: true)
        }
      } header: {
        Text("About")
      }
    }
  }

  private func versionHere(_ model: MarketplaceModel) -> String? {
    server(on: model)?.version ?? skill(on: model)?.version
  }

  private var checking: Bool {
    holders.contains { model in
      model.busy.contains("check:server:\(server(on: model)?.id ?? "")")
        || model.busy.contains("check:skill:\(skill(on: model)?.id ?? "")")
    }
  }

  private func check() async {
    for model in holders {
      if let kept = server(on: model) {
        await model.checkSingleServerUpdate(kept)
      } else if let kept = skill(on: model) {
        await model.checkSingleSkillUpdate(kept)
      }
    }
  }

  private var shareLink: URL? {
    (isSkill ? catalogSkill?.repository : catalogServer?.repository ?? catalogServer?.website)
      .flatMap(URL.init(string:))
  }

  // MARK: Removing

  @ViewBuilder private var removal: some View {
    if fromPlugin == nil, !holders.isEmpty {
      Section {
        ForEach(holders, id: \.host.id) { model in
          MarketRemoveRow(title: Text("Remove from \(model.host.displayName)…")) { removing = model.host }
        }
      }
    }
  }

  private func remove(from model: MarketplaceModel) async {
    if let kept = skill(on: model) {
      await model.removeSkill(kept)
    } else if let kept = server(on: model) {
      await model.uninstallServer(kept)
    }
  }

  // MARK: Others

  @ViewBuilder private var neighbours: some View {
    let items: [MarketItem] =
      if isSkill {
        (model.skills?.catalog ?? []).filter { $0.publisher == catalogSkill?.publisher && $0.id != catalogSkill?.id }
          .prefix(3).map(MarketItem.skill)
      } else {
        serverNeighbours
      }
    if !items.isEmpty {
      Section {
        ForEach(items) { MarketItemRow(model: model, item: $0, open: $open) }
      } header: {
        Text("Often installed with it")
      }
    }
  }

  /// Others from the same group of the catalog.
  private var serverNeighbours: [MarketItem] {
    guard let id = catalogServer?.id else { return [] }
    let section = model.catalog?.sections.first { $0.id != "featured" && $0.items.contains { $0.id == id } }
    return (section?.items ?? []).filter { $0.id != id }.prefix(3).map(MarketItem.server)
  }

  // MARK: Reading

  /// What the computers that have it know: a server's tools, a skill's files.
  private func readHere() async {
    if isSkill {
      if let model = holders.first, let kept = skill(on: model) {
        skillFiles = await model.loadSkillFiles(id: kept.id, kind: "installed")
      } else if let catalogSkill {
        skillFiles = await model.loadSkillFiles(id: catalogSkill.id)
      }
      return
    }
    for model in holders {
      guard let kept = server(on: model), let read = try? await model.host.client.mcpInsight(serverId: kept.id),
        let found = read.first(where: { $0.serverId == kept.id })?.tools, !found.isEmpty
      else { continue }
      tools = found
      return
    }
  }
}

/// A server's tools, each with whether it only reads or changes something.
struct MarketToolsSection: View {
  let tools: [McpToolInfo]
  let name: String
  /// Opens the page with all of them.
  let all: () -> Void

  private static let few = 5

  var body: some View {
    Section {
      ForEach(tools.prefix(Self.few), id: \.name) { tool in
        HStack(spacing: 12) {
          Image(icon: icon(tool)).font(Typography.icon(20)).foregroundStyle(Palette.iconInk).frame(width: 22)
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: MarketText.title(tool.name)).foregroundStyle(Palette.ink)
              .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if !tool.summary.isEmpty {
              Text(verbatim: tool.summary).font(Typography.scaled(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3).lineLimit(2)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          pill(tool)
        }
      }
      if tools.count > Self.few {
        Button(action: all) { Text("See all \(tools.count) tools").foregroundStyle(Palette.primaryInk) }
      }
    } header: {
      CountedHeader(title: Text("What it can do"), count: tools.count)
    }
  }

  private func icon(_ tool: McpToolInfo) -> ImageResource {
    tool.tags.contains("read-only") ? .eye : changes(tool) ? .edit : .wrench
  }

  @ViewBuilder private func pill(_ tool: McpToolInfo) -> some View {
    if tool.tags.contains("read-only") {
      Pill("Reads", tone: .ok)
    } else if tool.tags.contains("deletes") {
      Pill("Can delete", tone: .bad)
    } else if changes(tool) {
      Pill(Text("Changes \(name)"), tone: .warn)
    }
  }

  private func changes(_ tool: McpToolInfo) -> Bool { !Set(tool.tags).isDisjoint(with: ["changes", "deletes"]) }
}

/// A page outside Kettu, named by its address.
struct MarketOutRow: View {
  let title: Text
  let url: URL
  /// Without the address at its end.
  var bare = false

  var body: some View {
    Link(destination: url) {
      HStack(spacing: 8) {
        title.foregroundStyle(Palette.ink)
        Spacer(minLength: 12)
        if !bare {
          Text(verbatim: address).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
        }
        Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
      }
      .contentShape(Rectangle())
    }
  }

  private var address: String {
    let host = (url.host() ?? "").replacing(/^www\./, with: "")
    guard host == "github.com" else { return host.isEmpty ? url.absoluteString : host }
    return host + url.path().split(separator: "/").prefix(2).map { "/\($0)" }.joined()
  }
}

/// A row that does something, with its work showing at the end.
struct MarketActionRow: View {
  let title: Text
  var busy = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack {
        title.foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        if busy { DotMatrix(phase: .chase, size: 14, tint: Palette.ink3) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(busy)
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
