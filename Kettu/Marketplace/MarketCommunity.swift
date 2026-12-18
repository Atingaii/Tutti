import KettuKit
import SwiftUI

// The Kettu Marketplace on a computer: its listings as rows, a listing's page with Install or the
// controls of what is installed, Update to a newer version, an MCP bundle's install, and a report.
// The computer reads it with its own Kettu account.

/// What a sheet needs of a listing to install it.
struct CommunityPick: Hashable {
  let id: String
  let name: String
  let handle: String
  let kind: String
  var harness: String?
  var version: String?
  var mine = false

  init(_ item: CommunityItem) {
    id = item.id
    name = item.name
    handle = item.handle
    kind = item.kind
    harness = item.harness
    version = item.version
  }

  init(_ listing: MarketListing) {
    id = listing.id
    name = listing.name
    handle = listing.handle
    kind = listing.kind
    harness = listing.harness
    version = listing.version
    mine = listing.mine
  }
}

extension CommunityItem {
  /// "@lena", or "@amigo · you" for the account's own.
  @MainActor func byline(mine: Bool) -> String {
    mine ? String(localized: "@\(handle) · you") : "@\(handle)"
  }
}

/// A listing's row: its tile, name, the facts line with who published it and how many have it
/// or the version it can update to, two lines of description, or a workflow's steps, and what
/// ends it.
struct CommunityRow: View {
  let model: MarketplaceModel
  let item: CommunityItem
  @Binding var sheet: MarketSheet?

  var body: some View {
    let locale = WorkflowLocale.code
    let title = item.shownName(locale: locale)
    let desc = item.shownDescription(locale: locale)
    MarketRow(
      tile: MarketTile(art: .community(kind: item.kind, slug: item.slug, name: title, icon: item.icon), size: .list),
      title: title,
      description: item.kind == "workflow" && !(item.steps ?? []).isEmpty ? nil : desc,
      below: steps
    ) {
      MarketFacts(kind: MarketKind.of(kind: item.kind), kettu: item.official == true, parts: facts)
    } trailing: {
      CommunityAction(model: model, item: item, sheet: $sheet)
    }
  }

  private var mine: Bool {
    model.published?.mine?.listings.contains { $0.id == item.id } == true
      || model.communityPages.values.contains { $0.yours.contains { $0.id == item.id } }
  }

  private var facts: [Text] {
    var parts = [Text(verbatim: item.byline(mine: mine))]
    if let version = model.communityUpdate(item.id, kind: item.kind) {
      parts.append(Text("\(version) available").foregroundStyle(Palette.primaryInk))
    } else if item.kind == "workflow", let steps = item.steps, !steps.isEmpty {
      parts.append(Text("^[\(steps.count) step](inflect: true)"))
    } else if let installs = item.installs, installs > 0 {
      parts.append(MarketText.installs(installs))
    } else if item.visibility == .onlyMe {
      parts.append(Text("Only me"))
    }
    return parts
  }

  /// A workflow's steps in order, those that wait for the user in amber.
  private var steps: Text? {
    guard item.kind == "workflow", let names = item.steps, !names.isEmpty else { return nil }
    return CommunityRow.steps(names, waits: Set(item.waits ?? []))
  }

  static func steps(_ names: [String], waits: Set<String>) -> Text {
    var line = Text(verbatim: "")
    for (index, name) in names.enumerated() {
      if index > 0 { line = Text("\(line)\(Text(verbatim: " · ").foregroundStyle(Palette.faint))") }
      // A step's name never breaks in the middle.
      let word = Text(verbatim: name.replacingOccurrences(of: " ", with: "\u{00A0}"))
      line = Text("\(line)\(waits.contains(name) ? word.fontWeight(.medium).foregroundStyle(Palette.warning) : word)")
    }
    return line
  }
}

/// What ends a listing's row: Install, Add, Set up or Connect, Update once a newer version is
/// out, or the installed mark.
struct CommunityAction: View {
  let model: MarketplaceModel
  let item: CommunityItem
  @Binding var sheet: MarketSheet?

  var body: some View {
    if model.busy.contains("community:\(item.id)") || model.busy.contains("skill:\(CommunityIds.kept(item.id))")
      || model.busy.contains(CommunityIds.kept(item.id))
    {
      DotMatrix(phase: .chase, size: 16, tint: Palette.ink3).frame(width: 30, height: 30)
    } else if model.installedHere(item.id, kind: item.kind) {
      if item.kind != "mcp-server", model.communityUpdate(item.id, kind: item.kind) != nil {
        Button("Update") { Task { await update() } }.marketAction()
      } else {
        MarketDone()
      }
    } else {
      switch item.kind {
      case "skill":
        Button("Install") { sheet = .communitySkill(CommunityPick(item)) }.marketAction()
      case "workflow":
        Button("Add") { Task { await model.addCommunityWorkflow(item.id, name: item.name) } }.marketAction()
      case "agent-plugin":
        Button("Install") { sheet = .pluginInstall(.kettu(id: item.id), title: item.name) }.marketAction()
      case "theme":
        Button("Install") {
          Task {
            _ = await model.installMarketplaceTheme(listingId: item.id, name: item.name, update: false, use: true)
          }
        }.marketAction()
      case "plugin":
        EmptyView()
      default:
        ServerListingAction(model: model, item: item, sheet: $sheet)
      }
    }
  }

  private func update() async {
    switch item.kind {
    case "skill":
      if let kept = model.keptCommunitySkill(item.id) { await model.updateCommunitySkill(kept) }
    case "workflow":
      await model.addCommunityWorkflow(item.id, name: item.name, update: true)
    case "agent-plugin":
      if let plugin = model.kettuPlugins.plugin(ofListing: item.id) { await model.checkPluginUpdate(plugin) }
    case "theme":
      _ = await model.installMarketplaceTheme(listingId: item.id, name: item.name, update: true, use: false)
    default:
      break
    }
  }
}

/// A server listing's action, once its page says how it installs: Install for one that asks
/// nothing, Set up for one that asks for values, Connect for one that signs in; a bundle opens its
/// page.
private struct ServerListingAction: View {
  let model: MarketplaceModel
  let item: CommunityItem
  @Binding var sheet: MarketSheet?

  var body: some View {
    Group {
      switch model.listings[item.id] {
      case .read(.listed(_, let server?, _))?:
        if server.spec.oauthFlow != nil {
          Button("Connect") { sheet = model.connect(server) }.marketAction()
        } else if !server.spec.inputs.isEmpty {
          Button("Set up") { sheet = .install(server) }.marketAction()
        } else {
          Button("Install") { Task { await install(server) } }.marketAction()
        }
      default:
        // A bundle, or a listing not read yet, installs from its page.
        Text("Install").font(Typography.buttonSmall).foregroundStyle(Palette.ink)
          .padding(.horizontal, 11).frame(minHeight: 30)
          .background { Color.clear.raised(.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous)) }
          .accessibilityHidden(true)
      }
    }
    .task { await model.loadListing(item.id) }
  }

  private func install(_ server: CatalogServer) async {
    if await model.installServer(server, agents: .all, values: [:]) {
      await model.loadCommunityInstalled(refresh: true)
    }
  }
}

// MARK: The directory's sections

/// The Kettu Marketplace's groups under a tab: the account's own Only me listings, then everyone's
/// by installs, paged.
struct CommunitySections: View {
  let model: MarketplaceModel
  let scope: CommunityScope
  @Binding var sheet: MarketSheet?
  /// The rows shown; the rest fold into the row that shows more, as the other groups do.
  @State private var shown = Self.first

  private static let first = 4
  private static let step = 20

  var body: some View {
    content.onChange(of: scope) { shown = Self.first }
  }

  @ViewBuilder private var content: some View {
    let pages = model.communityPages[scope]
    if let pages, pages.read {
      let yours = pages.yours
      let items = pages.items
      if !yours.isEmpty {
        Section {
          ForEach(yours) { link($0) }
        } header: {
          MarketCountHeader(title: Text("Yours"), count: yours.count)
        }
      }
      if !items.isEmpty || pages.error != nil {
        Section {
          ForEach(items.prefix(shown)) { link($0) }
          if items.count > shown || pages.next != nil || pages.moreError != nil {
            more(pages, rest: Array(items.dropFirst(shown)))
          }
          if let error = pages.error {
            Text("Couldn't read the Kettu Marketplace: \(error)")
              .font(Typography.scaled(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
          }
        } header: {
          MarketCountHeader(title: Text("Tutti Marketplace"), count: items.count, more: pages.next != nil)
        }
      }
    } else if scope.query == nil {
      Section {
        FormLoadingRow()
      } header: {
        Text("Tutti Marketplace")
      }
    }
  }

  private func link(_ item: CommunityItem) -> some View {
    let title = item.shownName(locale: WorkflowLocale.code)
    return NavigationLink {
      CommunityItemPage(model: model, listingId: item.id, name: title)
    } label: {
      CommunityRow(model: model, item: item, sheet: $sheet)
    }
    .navigationLinkIndicatorVisibility(.hidden)
    .marketRowInsets()
  }

  /// The folded rows' tiles and "SQL formatter, Commit coach and more"; a tap shows the next rows,
  /// reading the next page when too few are read, turning while it does.
  @ViewBuilder private func more(_ pages: CommunityPages, rest: [CommunityItem]) -> some View {
    let open = pages.next != nil
    let texts: [Text] =
      if let error = pages.moreError {
        [Text("Couldn't read more: \(error)")]
      } else {
        MarketFold.words(
          rest.prefix(2).map { $0.shownName(locale: WorkflowLocale.code) }, total: rest.count, open: open)
      }
    MarketFold(
      tiles: rest.prefix(3).map {
        .community(kind: $0.kind, slug: $0.slug, name: $0.shownName(locale: WorkflowLocale.code), icon: $0.icon)
      }, texts: texts, busy: pages.loading
    ) {
      withAnimation(.snappy) { shown += Self.step }
      if open, rest.count < Self.step { Task { await model.loadMoreCommunity(scope) } }
    }
  }
}

// MARK: A listing's page

/// A listing of the Kettu Marketplace: unified 72pt hero with Install CTA, three-column facts strip,
/// `Before you install` transparency card, type-specific sections (skill files, workflow steps,
/// plugin items or MCP tools) and publisher links.
struct CommunityItemPage: View {
  let model: MarketplaceModel
  let listingId: String
  let name: String
  /// As others see it, from the owner's own page: nothing installed here, Install and Report off.
  var preview = false
  @State private var sheet: MarketSheet?
  @State private var preparing = false
  @State private var blocked: BundlePlan?
  @State private var confirming = false
  @State private var uninstalling = false
  @State private var skillFiles: SkillFilesResult?
  @State private var openServerManage = false
  @State private var themeConflict: ThemeConflictState?
  @State private var themes = ThemeStore.shared

  private var host: HostModel { model.host }

  var body: some View {
    Form {
      if preview { previewBar }
      switch model.listings[listingId] {
      case .read(.listed(let listing, let server, let bundle))?:
        listed(listing, server: server, bundle: bundle)
      case .read(.takenDown)?:
        gone(
          title: Text("Taken down"),
          text: keptName.map {
            Text(
              "\($0) was taken down from the Kettu Marketplace. What you installed stays until you remove it, without updates."
            )
          } ?? Text("This was taken down from the Tutti Marketplace."))
      case .read(.gone)?:
        gone(
          title: Text("No longer listed"),
          text: keptName.map {
            Text("\($0) is no longer in the Kettu Marketplace. What you installed stays, without updates.")
          } ?? Text("This is no longer in the Tutti Marketplace."))
      case .failed(let message)?:
        Section {
          Banner(tone: .warn, icon: .alert) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Couldn't read this listing").fontWeight(.medium)
              Text(verbatim: message)
            }
          }
          .formBareRow()
          Button("Try again") { Task { await model.loadListing(listingId, fresh: true) } }
        }
      case nil:
        FormLoadingRow().padding(.vertical, 40).formBareRow()
      }
    }
    .deskForm()
    .contentMargins(.top, -10, for: .scrollContent)
    .navigationTitle(Text(verbatim: ""))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if case .read(.listed(let listing, _, _))? = model.listings[listingId] {
        ToolbarItem(placement: .topBarTrailing) {
          moreMenu(listing)
        }
      }
    }
    .navigationDestination(isPresented: $openServerManage) {
      if let kept = model.keptCommunityServer(listingId) {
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
    .confirmationDialog(
      Text("Remove \(name)?"), isPresented: $confirming, titleVisibility: .visible
    ) {
      Button("Remove", role: .destructive) { Task { await remove() } }
    } message: {
      Text("New sessions start without it, and its files and keys are deleted from \(host.displayName).")
    }
    .confirmationDialog(
      Text("Uninstall \(name)?"), isPresented: $uninstalling, titleVisibility: .visible
    ) {
      Button("Uninstall", role: .destructive) {
        if let plugin = model.kettuPlugins.plugin(ofListing: listingId) { Task { await model.uninstallPlugin(plugin) } }
      }
    } message: {
      Text("It leaves with everything it brought: its skills, MCP servers, commands, roles and Workflows.")
    }
    .alert(
      String(localized: "Replace existing theme?"),
      isPresented: Binding(get: { themeConflict != nil }, set: { if !$0 { themeConflict = nil } }),
      presenting: themeConflict
    ) { item in
      Button("Cancel", role: .cancel) { themeConflict = nil }
      Button("Replace", role: .destructive) {
        Task { await model.replaceThemeConflict(token: item.token, name: item.name) }
      }
    } message: { item in
      Text("A theme named \"\(item.installedName)\" is already installed. Replace it with \"\(item.name)\"?")
    }
    .task {
      await model.loadListing(listingId, fresh: true)
      if case .read(.listed(let listing, _, _))? = model.listings[listingId] {
        if listing.kind == "workflow" { await model.loadListingFlow(listingId) }
        if listing.kind == "agent-plugin" { await model.kettuPlugins.follow() }
        if listing.kind == "skill", let kept = model.keptCommunitySkill(listing.id) {
          skillFiles = await model.loadSkillFiles(id: kept.id, kind: "installed")
        }
      }
    }
  }

  private func moreMenu(_ listing: MarketListing) -> some View {
    Menu {
      if !preview {
        if let kept = model.keptCommunityServer(listing.id) {
          Button {
            openServerManage = true
          } label: {
            Label("Manage on \(host.displayName)", image: .sliders)
          }
          serverMenu(kept)
        } else if let kept = model.keptCommunitySkill(listing.id) {
          Button {
            sheet = .skillAgents(kept)
          } label: {
            Label("Choose agents…", image: .users)
          }
          Divider()
          Button(role: .destructive) {
            confirming = true
          } label: {
            Label("Remove", image: .trash)
          }
          .destructiveMenuIcon()
        } else if let plugin = model.kettuPlugins.plugin(ofListing: listing.id) {
          Button {
            Task { await model.checkPluginUpdate(plugin) }
          } label: {
            Label("Check for updates", image: .refresh)
          }
          Divider()
          Button(role: .destructive) {
            uninstalling = true
          } label: {
            Label("Uninstall", image: .trash)
          }
          .destructiveMenuIcon()
        } else if listing.kind == "theme", let installedTheme = themes.installedTheme(forListingId: listing.id) {
          if themes.selectedId != installedTheme.id {
            Button {
              themes.select(id: installedTheme.id, host: host, crossFade: true)
            } label: {
              Label("Use this theme", image: .check)
            }
          }
          if installedTheme.isRemovable {
            Divider()
            Button(role: .destructive) {
              confirming = true
            } label: {
              Label("Remove", image: .trash)
            }
            .destructiveMenuIcon()
          }
        } else if listing.kind == "workflow", model.listingWorkflow(listing.id) == nil {
          Button {
            Task { _ = await model.addCommunityWorkflow(listing.id, name: listing.name, approve: false) }
          } label: {
            Label("Add without approving", image: .plus)
          }
        }
      }
      if !listing.mine || preview {
        Button {
          sheet = .report(listingId: listing.id, name: listing.name)
        } label: {
          Label("Report a problem", image: .flag)
        }
        .disabled(preview)
      }
    } label: {
      Image(icon: .more)
    }
    .menuOrder(.fixed)
    .accessibilityLabel(Text("More options"))
  }

  private var keptName: String? {
    if let skill = model.keptCommunitySkill(listingId) { return MarketText.title(skill.name) }
    if let server = model.keptCommunityServer(listingId) { return server.title }
    if let theme = themes.installedTheme(forListingId: listingId) { return theme.theme.name }
    return model.kettuPlugins.plugin(ofListing: listingId).map(model.pluginName)
  }

  private var previewBar: some View {
    Section {
      Banner(tone: .neutral, icon: .eye) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Viewing as others").fontWeight(.medium)
          Text("This is how your listing looks to other people. Install and Report a problem are off here.")
        }
      }
      .formBareRow()
    }
  }

  private func gone(title: Text, text: Text) -> some View {
    Group {
      Section {
        Banner(tone: .warn, icon: .alert) {
          VStack(alignment: .leading, spacing: 2) {
            title.fontWeight(.medium)
            text
          }
        }
        .formBareRow()
      }
      if !preview,
        model.keptCommunitySkill(listingId) != nil || model.keptCommunityServer(listingId) != nil
          || themes.installedTheme(forListingId: listingId) != nil
      {
        Section {
          DestructiveRow(title: Text("Remove…")) { confirming = true }
        }
      }
    }
  }

  // MARK: Listed

  @ViewBuilder private func listed(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?) -> some View {
    head(listing, server: server, bundle: bundle)
    factsSection(listing, server: server, bundle: bundle)
    if listing.kind == "theme" {
      ThemeListingDetailSections(model: model, listing: listing)
    } else {
      beforeInstallSection(listing, server: server, bundle: bundle)
    }
    if let plan = blocked { blockedSection(plan) }
    if !preview { installedControls(listing) }
    if listing.kind == "agent-plugin" { pluginBody(listing) }
    if listing.kind == "workflow" { flow(listing) }
    if listing.kind == "skill" {
      Section {
        Text(
          "Your agents automatically load \(listing.shownName(locale: WorkflowLocale.code)) whenever your request matches what it helps with."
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
    }
    if listing.kind != "agent-plugin" { adds(listing) }
    aboutAndReportSection(listing)
  }

  private func head(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?) -> some View {
    let locale = WorkflowLocale.code
    let title = listing.shownName(locale: locale)
    let official = listing.official == true
    let about = listing.about?.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedIcon =
      listing.resolvedIcon
      ?? model.kettuPlugins.plugin(ofListing: listing.id)?.contents.icon
      ?? model.communityPages.values.lazy.flatMap(\.items).first(where: { $0.id == listing.id })?.icon
    let kindLabel: String =
      if bundle != nil {
        String(localized: "MCP bundle")
      } else {
        switch listing.kind {
        case "skill": String(localized: "Skill")
        case "workflow": String(localized: "Workflow")
        case "agent-plugin", "plugin": String(localized: "Plugin")
        case "theme": String(localized: "Theme")
        default: String(localized: "MCP server")
        }
      }
    let installsLabel: String? =
      if !official, listing.visibility != .onlyMe, listing.installs > 0 {
        listing.installs < 1000
          ? String(localized: "\(listing.installs) installs")
          : String(localized: "\(listing.installs.formatted(.number.notation(.compactName))) installs")
      } else {
        nil
      }
    return Section {
      MarketItemHero(
        art: .community(kind: listing.kind, slug: listing.slug, name: title, icon: resolvedIcon),
        title: title,
        publisher: official ? "Tutti" : "@\(listing.handle)",
        verified: official,
        kindLabel: kindLabel,
        installsText: installsLabel,
        description: about?.isEmpty == false ? about : listing.shownDescription(locale: locale),
        host: host,
        installed: !preview && model.installedHere(listing.id, kind: listing.kind)
      ) {
        heroPrimaryAction(listing, server: server, bundle: bundle)
      }
    }
  }

  private func factsSection(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?) -> some View {
    Section {
      if listing.kind == "theme" {
        let summary = listing.theme ?? MarketThemeSummary()
        MarketFactsStrip(columns: [
          .init("Modes", text: ThemePresentation.modesDescription(for: summary.modes)),
          .init(
            "Parts",
            text: summary.parts.isEmpty ? "-" : String(localized: "^[\(summary.parts.count) part](inflect: true)")),
          .init("Version", value: Text(verbatim: listing.version).monospacedDigit()),
        ])
      } else if listing.kind == "workflow" {
        let names = workflowNames(listing)
        let stepsCount: Int = {
          if case .flow(let wf, _)? = model.listingFlows[listing.id] { return wf.steps.count }
          return names.steps.count
        }()
        let waitsCount: Int = {
          if case .flow(let wf, _)? = model.listingFlows[listing.id] { return WorkflowShape(workflow: wf).waits }
          return names.waits.count
        }()
        MarketFactsStrip(columns: [
          .init("Steps", text: stepsCount > 0 ? "\(stepsCount)" : "—"),
          .init(
            "You decide",
            text: waitsCount > 0
              ? String(localized: "^[\(waitsCount) step](inflect: true)") : String(localized: "Auto")),
          .init("Version", value: Text(verbatim: listing.version).monospacedDigit()),
        ])
      } else {
        let works = worksWith(listing)
        let runsText: String = {
          switch listing.kind {
          case "skill": return String(localized: "Instructions")
          case "agent-plugin":
            return (listing.adds ?? []).contains { $0.label == "script" }
              ? String(localized: "In Tutti") : String(localized: "Package")
          default:
            if bundle != nil { return String(localized: "Local") }
            if let spec = model.keptCommunityServer(listing.id)?.spec ?? server?.spec {
              return spec.isRemote ? String(localized: "Remote") : String(localized: "Local")
            }
            return String(localized: "Local")
          }
        }()
        MarketFactsStrip(columns: [
          .init(
            "Works with",
            value: MarketAgentMarks(
              agentIds: works,
              size: 13,
              text: listing.harness.map { Text(verbatim: host.harnessName($0)) } ?? Text("All your agents"))),
          .init("Runs", text: runsText),
          .init("Version", value: Text(verbatim: listing.version).monospacedDigit()),
        ])
      }
    }
  }

  @ViewBuilder private func beforeInstallSection(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?)
    -> some View
  {
    if listing.kind == "mcp-server", let spec = model.keptCommunityServer(listing.id)?.spec ?? server?.spec {
      MarketServerBeforeInstallSection(
        host: host, title: listing.name, publisher: listing.official == true ? "Tutti" : "@\(listing.handle)",
        spec: spec, website: server?.website)
    } else if listing.kind == "mcp-server", let bundle {
      Section {
        MarketBeforeInstallRow(
          icon: .package,
          title: Text("Runs locally on \(host.displayName)"),
          detail: bundleDetail(bundle)
        )
      } header: {
        Text("Before you install")
      }
    } else if listing.kind == "skill" {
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
      } header: {
        Text("Before you install")
      }
    } else if listing.kind == "workflow" {
      let names = workflowNames(listing)
      Section {
        MarketBeforeInstallRow(
          icon: .flow,
          title: names.waits.isEmpty
            ? Text("Runs automatically through all steps")
            : Text("Pauses for your review at \(names.waits.formatted(.list(type: .and)))"),
          detail: Text("Appears in the Workflow menu when starting a new task on \(host.displayName).")
        )
      } header: {
        Text("Before you install")
      }
    } else if listing.kind == "agent-plugin" {
      let hasScript = (listing.adds ?? []).contains { $0.label == "script" }
      Section {
        MarketBeforeInstallRow(
          icon: hasScript ? .terminal : .puzzle,
          title: hasScript ? Text("Runs a plugin script on \(host.displayName)") : Text("No background script"),
          detail: Text("You'll review its exact permissions before anything is installed.")
        )
      } header: {
        Text("Before you install")
      }
    }
  }

  private func bundleDetail(_ bundle: BundleRef) -> Text {
    switch bundle {
    case .upload(let size):
      Text("Package size \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))")
    case .url(let url):
      Text("Downloaded from \(URL(string: url)?.host() ?? url)")
    }
  }

  @ViewBuilder private func heroPrimaryAction(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?)
    -> some View
  {
    let busy = model.busy.contains("community:\(listing.id)")
    if preview {
      MarketBlueCapsuleButton(title: Text("Install"), disabled: true) {}
    } else {
      switch listing.kind {
      case "skill":
        if let kept = model.keptCommunitySkill(listing.id) {
          if let version = model.update(forKept: kept.id, version: kept.version) {
            MarketBlueCapsuleButton(title: Text("Update to \(version)"), busy: busy) {
              Task { await model.updateCommunitySkill(kept) }
            }
          } else {
            MarketGrayCapsuleButton(title: Text("Installed"), icon: .check, tint: Palette.ink2) {
              sheet = .skillAgents(kept)
            }
          }
        } else {
          MarketBlueCapsuleButton(
            title: Text("Install"), busy: model.busy.contains("skill:\(CommunityIds.kept(listing.id))")
          ) {
            Task {
              let ok = await model.installCommunitySkill(listing.id, agents: .all) {
                if let kept = model.keptCommunitySkill(listing.id) { sheet = .skillAgents(kept) }
              }
              if ok, let kept = model.keptCommunitySkill(listing.id) {
                skillFiles = await model.loadSkillFiles(id: kept.id, kind: "installed")
              }
            }
          }
        }
      case "workflow":
        if let entry = model.listingWorkflow(listing.id) {
          let installed: String? = if case .community(_, let version, _, _)? = entry.origin { version } else { nil }
          if let version = model.communityInstalled?.standings[listing.id]?.update(from: installed) {
            MarketBlueCapsuleButton(title: Text("Update to \(version)"), busy: busy) {
              Task { _ = await model.addCommunityWorkflow(listing.id, name: listing.name, update: true, approve: true) }
            }
          } else {
            NavigationLink(value: AppRoute.workflow(hostId: host.id, workflowId: entry.id)) {
              HStack(spacing: 6) {
                Image(icon: .check).font(Typography.icon(16, .semibold))
                Text(entry.usable ? "Installed" : "Open to approve")
              }
              .font(Typography.scaled(16, .medium, relativeTo: .body))
              .foregroundStyle(Palette.ink2)
              .frame(maxWidth: .infinity, minHeight: 48)
              .background(Palette.subtle, in: Capsule())
            }
            .buttonStyle(.plain)
          }
        } else {
          MarketBlueCapsuleButton(title: Text("Install & approve"), busy: busy) {
            Task { _ = await model.addCommunityWorkflow(listing.id, name: listing.name, approve: true) }
          }
        }
      case "agent-plugin":
        if let plugin = model.kettuPlugins.plugin(ofListing: listing.id) {
          if let newer = model.communityInstalled?.standings[listing.id]?.update(from: plugin.contents.version) {
            MarketBlueCapsuleButton(title: Text("Update to \(newer)"), busy: busy) {
              Task { await model.checkPluginUpdate(plugin) }
            }
          } else {
            MarketGrayCapsuleButton(title: Text("Installed"), icon: .check, tint: Palette.ink2) {
              Task { await model.setPluginOn(plugin, !plugin.enabled) }
            }
          }
        } else {
          MarketBlueCapsuleButton(title: Text("Install"), busy: model.busy.contains("plugin:\(listing.id)")) {
            sheet = .pluginInstall(.kettu(id: listing.id), title: listing.name)
          }
        }
      case "theme":
        let themeBusy = busy || themes.installingListingId == listing.id
        if let installedTheme = themes.installedTheme(forListingId: listing.id) {
          let isActive = themes.selectedId == installedTheme.id && themes.brokenActiveTheme == nil
          if let newer = model.communityUpdate(listing.id, kind: "theme") {
            MarketBlueCapsuleButton(title: Text("Update to \(newer)"), busy: themeBusy) {
              Task {
                if let hit = await model.installMarketplaceTheme(
                  listingId: listing.id, name: listing.name, update: true, use: isActive)
                {
                  themeConflict = hit
                }
              }
            }
          } else if isActive {
            MarketGrayCapsuleButton(
              title: Text("Active on this \(UIDevice.current.model)"),
              icon: .check,
              tint: Palette.ink2,
              disabled: true
            ) {}
          } else {
            MarketBlueCapsuleButton(title: Text("Use this theme"), icon: .paint) {
              themes.select(id: installedTheme.id, host: host, crossFade: true)
              model.show(
                String(localized: "Switched to \(installedTheme.theme.name) on this \(UIDevice.current.model)."))
            }
          }
        } else {
          MarketBlueCapsuleButton(title: Text("Install & Use"), busy: themeBusy) {
            Task {
              if let hit = await model.installMarketplaceTheme(
                listingId: listing.id, name: listing.name, update: false, use: true)
              {
                themeConflict = hit
              }
            }
          }
        }
      case "plugin":
        MarketGrayCapsuleButton(title: Text("Managed by its agent"), tint: Palette.ink3, disabled: true) {}
      default:
        if let kept = model.keptCommunityServer(listing.id) {
          if let version = model.update(forKept: kept.id, version: kept.version) {
            MarketBlueCapsuleButton(title: Text("Update to \(version)"), busy: preparing) {
              if bundle != nil, server == nil {
                Task { await prepare(listing, kept: kept) }
              } else if let server {
                Task { await model.updateCommunityServer(kept, to: server) }
              }
            }
          } else {
            MarketGrayCapsuleButton(title: Text("Installed"), icon: .check, tint: Palette.ink2) {
              openServerManage = true
            }
          }
        } else if bundle != nil, server == nil {
          MarketBlueCapsuleButton(
            title: preparing ? Text("Checking") : Text("Install"), busy: preparing, disabled: blocked != nil
          ) {
            Task { await prepare(listing, kept: nil) }
          }
        } else if let server {
          MarketBlueCapsuleButton(title: Text("Install"), busy: model.busy.contains(server.id)) {
            if server.spec.oauthFlow != nil || !server.spec.inputs.isEmpty {
              sheet = .install(server)
            } else {
              Task {
                let ok = await model.installServer(server, agents: .all, values: [:]) {
                  if let kept = model.keptCommunityServer(listing.id) { sheet = .serverAgents(kept) }
                }
                if ok { await model.loadCommunityInstalled(refresh: true) }
              }
            }
          }
        }
      }
    }
  }

  @ViewBuilder private func installedControls(_ listing: MarketListing) -> some View {
    if let kept = model.keptCommunitySkill(listing.id) {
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
    } else if let kept = model.keptCommunityServer(listing.id) {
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
  }

  private func aboutAndReportSection(_ listing: MarketListing) -> some View {
    let publisherTitle = listing.official == true ? "Tutti" : "@\(listing.handle)"
    return Section {
      NavigationLink {
        MarketPublicPublisherPage(
          model: model,
          handle: listing.handle,
          displayName: publisherTitle,
          verified: listing.official == true)
      } label: {
        LabeledContent {
          HStack(spacing: 4) {
            Text(verbatim: publisherTitle)
            if listing.official == true { MarketVerified(size: 14) }
          }
        } label: {
          Label("Publisher", image: .user)
        }
      }
      if let day = MarketDay.text(listing.updatedAt) {
        LabeledContent("Updated", value: day)
      }
      if !listing.mine || preview {
        Button {
          sheet = .report(listingId: listing.id, name: listing.name)
        } label: {
          Label("Report a problem", image: .flag)
        }
        .disabled(preview)
      }
    } header: {
      Text("About")
    }
  }

  private func fact(_ name: Text, _ value: some View) -> MarketFactGrid.Fact {
    MarketFactGrid.Fact(name: name, value: AnyView(value))
  }

  private func facts(_ listing: MarketListing, bundle: BundleRef?) -> [MarketFactGrid.Fact] {
    let works = worksWith(listing)
    var facts = [
      fact(
        Text("Works with"),
        MarketAgentMarks(
          agentIds: works,
          text: listing.harness.map { Text(verbatim: host.harnessName($0)) } ?? Text("Every agent")))
    ]
    if let bundle {
      let package: Text =
        switch bundle {
        case .upload(let size): Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        case .url(let url): Text("from \(URL(string: url)?.host() ?? url)")
        }
      facts.append(fact(Text("Package"), package))
    } else {
      facts.append(fact(Text("Installs"), installs(listing)))
    }
    facts.append(fact(Text("Version"), Text(verbatim: listing.version).monospacedDigit()))
    facts.append(fact(Text("Updated"), Text(verbatim: MarketDay.text(listing.updatedAt) ?? "—")))
    if listing.kind == "agent-plugin" {
      let script = (listing.adds ?? []).contains { $0.label == "script" }
      facts.append(fact(Text("Runs a script"), script ? Text("Yes") : Text("No")))
    }
    return facts
  }

  private func installs(_ listing: MarketListing) -> Text {
    listing.visibility == .onlyMe ? Text("Only me") : Text(verbatim: UsageFormat.count(listing.installs))
  }

  /// Who runs its steps, how many wait for the user, how often work goes back, the version.
  private func workflowFacts(_ listing: MarketListing) -> [(Text, Text)] {
    var facts: [(Text, Text)] = [(Text("Steps run by"), Text("Claude Code and Codex agents"))]
    let names = workflowNames(listing)
    if case .flow(let workflow, _)? = model.listingFlows[listing.id] {
      let shape = WorkflowShape(workflow: workflow)
      facts.append((Text("Steps"), stepsLine(workflow.steps.count, waits: shape.waits)))
      if !shape.backs.isEmpty {
        facts.append((Text("Sends back"), Text("Up to \(workflow.sendBackLimit) times each")))
      }
    } else if !names.steps.isEmpty {
      facts.append((Text("Steps"), stepsLine(names.steps.count, waits: names.waits.count)))
    }
    let date = MarketDay.text(listing.updatedAt).map { " · \($0)" } ?? ""
    facts.append((Text("Version"), Text(verbatim: listing.version + date).monospacedDigit()))
    facts.append((Text("Installs"), installs(listing)))
    return facts
  }

  private func stepsLine(_ count: Int, waits: Int) -> Text {
    waits > 0
      ? Text("\(Text(verbatim: "\(count) · "))\(Text("\(waits) wait for you"))") : Text(verbatim: "\(count)")
  }

  /// The step names the listing gives, and those that wait for the user.
  private func workflowNames(_ listing: MarketListing) -> (steps: [String], waits: [String]) {
    let groups = listing.adds ?? []
    return (
      groups.first { $0.label == "steps" }?.items ?? [], groups.first { $0.label == "waits" }?.items ?? []
    )
  }

  private func worksWith(_ listing: MarketListing) -> [String] {
    if let harness = listing.harness { return [harness] }
    return MarketAgentMarks.harnesses(model.agents.map(\.id))
  }

  // MARK: Here

  /// Which agents get a skill or server installed from it.
  @ViewBuilder private func agents(_ listing: MarketListing) -> some View {
    if let kept = model.keptCommunitySkill(listing.id) {
      MarketChooseAgents(model: model, agents: kept.agents, skills: true) { next in
        Task { await model.changeSkill(kept.id) { $0.agents = next } }
      }
    } else if let kept = model.keptCommunityServer(listing.id) {
      MarketChooseAgents(model: model, agents: kept.agents) { next in
        Task { await model.changeServer(kept.id) { $0.agents = next } }
      }
    }
  }

  // MARK: The bar

  @ViewBuilder private func bar(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?) -> some View {
    let busy = model.busy.contains("community:\(listing.id)")
    if preview {
      MarketBar {
        MarketBarAction(title: listing.kind == "skill" || listing.kind == "workflow" ? Text("Add") : Text("Install")) {}
          .disabled(true)
      }
    } else {
      switch listing.kind {
      case "skill": skillBar(listing, busy: busy)
      case "workflow": CommunityWorkflowBar(model: model, listing: listing)
      case "agent-plugin": pluginBar(listing, busy: busy)
      case "plugin": legacyPluginBar
      default: serverBar(listing, server: server, bundle: bundle)
      }
    }
  }

  @ViewBuilder private func skillBar(_ listing: MarketListing, busy: Bool) -> some View {
    if let kept = model.keptCommunitySkill(listing.id) {
      if let version = model.update(forKept: kept.id, version: kept.version) {
        MarketBar {
          MarketBarAction(title: Text("Update to \(version)"), busy: busy) {
            Task { await model.updateCommunitySkill(kept) }
          }
          removeMore
        }
      } else {
        MarketInstalledBar(
          note: Text("Version \(kept.version ?? listing.version)"),
          on: Binding(get: { kept.on }, set: { on in Task { await model.changeSkill(kept.id) { $0.on = on } } }),
          switchLabel: Text("\(listing.name) on")
        ) {
          Button {
            sheet = .skillAgents(kept)
          } label: {
            Label("Choose agents…", image: .users)
          }
          Divider()
          Button(role: .destructive) {
            confirming = true
          } label: {
            Label("Remove…", image: .trash)
          }
          .destructiveMenuIcon()
        }
      }
    } else {
      MarketBar {
        MarketBarAction(title: Text("Install"), busy: model.busy.contains("skill:\(CommunityIds.kept(listing.id))")) {
          sheet = .communitySkill(CommunityPick(listing))
        }
      }
    }
  }

  private var removeMore: some View {
    MarketBarMore {
      Button(role: .destructive) {
        confirming = true
      } label: {
        Label("Remove…", image: .trash)
      }
      .destructiveMenuIcon()
    }
  }

  @ViewBuilder private func pluginBar(_ listing: MarketListing, busy: Bool) -> some View {
    if let plugin = model.kettuPlugins.plugin(ofListing: listing.id) {
      PluginBar(
        model: model, plugin: plugin,
        newer: model.communityInstalled?.standings[listing.id]?.update(from: plugin.contents.version), sheet: $sheet,
        uninstalling: $uninstalling)
    } else {
      MarketBar {
        MarketBarAction(title: Text("Install"), busy: model.busy.contains("plugin:\(listing.id)")) {
          sheet = .pluginInstall(.kettu(id: listing.id), title: listing.name)
        }
      }
    }
  }

  /// A plugin of a harness's own marketplace, which only that harness installs.
  private var legacyPluginBar: some View {
    MarketBar {
      MarketBarAction(title: Text("Managed by its agent"), prominent: false) {}.disabled(true)
    }
  }

  @ViewBuilder private func serverBar(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?) -> some View
  {
    if let kept = model.keptCommunityServer(listing.id) {
      if let version = model.update(forKept: kept.id, version: kept.version) {
        MarketBar {
          MarketBarAction(title: Text("Update to \(version)"), busy: preparing) {
            if bundle != nil, server == nil {
              Task { await prepare(listing, kept: kept) }
            } else if let server {
              Task { await model.updateCommunityServer(kept, to: server) }
            }
          }
          MarketBarMore { serverMenu(kept) }
        }
      } else {
        MarketInstalledBar(
          note: serverState(kept),
          on: Binding(get: { kept.on }, set: { on in Task { await model.changeServer(kept.id) { $0.on = on } } }),
          switchLabel: Text("\(listing.name) on")
        ) {
          serverMenu(kept)
        }
      }
    } else if bundle != nil, server == nil {
      MarketBar {
        MarketBarAction(title: preparing ? Text("Checking") : Text("Install"), busy: preparing) {
          Task { await prepare(listing, kept: nil) }
        }
        .disabled(blocked != nil)
      }
    } else if let server {
      MarketBar {
        if server.spec.oauthFlow != nil {
          MarketBarAction(title: Text("Connect")) { sheet = model.connect(server) }
        } else {
          MarketBarAction(title: Text("Install"), busy: model.busy.contains(server.id)) { sheet = .install(server) }
        }
      }
    }
  }

  @ViewBuilder private func serverMenu(_ kept: MarketServer) -> some View {
    if !kept.spec.inputs.isEmpty {
      Button {
        sheet = .keys(kept)
      } label: {
        Label("Change keys…", image: .key)
      }
    }
    Button {
      sheet = .serverAgents(kept)
    } label: {
      Label("Choose agents…", image: .users)
    }
    if kept.spec.oauthFlow != nil {
      Button {
        sheet = .connect(nil, kept)
      } label: {
        Label("Reconnect…", image: .refresh)
      }
    }
    Divider()
    Button(role: .destructive) {
      confirming = true
    } label: {
      Label("Remove…", image: .trash)
    }
    .destructiveMenuIcon()
  }

  private func serverState(_ server: MarketServer) -> Text {
    if !server.on { return Text("Off") }
    if server.spec.oauthFlow != nil {
      switch model.connections[server.id] {
      case .connected(let account?)?: return Text("Connected as \(account)")
      case .connected?: return Text("Connected")
      case .needsReconnect?: return Text("Needs reconnecting")
      default: break
      }
    }
    return marketAgentWords(server.agents, model: model)
  }

  private func blockedSection(_ plan: BundlePlan) -> some View {
    Section {
      Banner(tone: .warn, icon: .alert) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Can't install \(plan.name) here").fontWeight(.medium)
          Text(verbatim: plan.blocked ?? "")
        }
      }
      .formBareRow()
      if plan.type == "python" || plan.type == "uv", let url = URL(string: "https://docs.astral.sh/uv/") {
        OutLink(title: Text("Get uv"), icon: .download, url: url)
      }
    } footer: {
      FormFootnoteMark {
        Text("Nothing was written to \(host.displayName)'s settings; the download is deleted.")
      }
    }
  }

  /// Install or Update of a bundle; the sheet asks for its values when it needs them.
  private func prepare(_ listing: MarketListing, kept: MarketServer?) async {
    guard !preparing else { return }
    preparing = true
    defer { preparing = false }
    switch await model.prepareBundle(listing.id, name: listing.name, kept: kept) {
    case .done: blocked = nil
    case .ask(let plan):
      blocked = nil
      sheet = .bundle(plan, kept: kept)
    case .blocked(let plan): blocked = plan
    }
  }

  private func remove() async {
    if let skill = model.keptCommunitySkill(listingId) {
      await model.removeSkill(skill)
    } else if let server = model.keptCommunityServer(listingId) {
      await model.uninstallServer(server)
    } else if let theme = themes.installedTheme(forListingId: listingId), theme.isRemovable {
      do {
        try await themes.remove(theme: theme, on: host)
        model.show(String(localized: "Removed \"\(theme.theme.name)\"."))
      } catch {
        model.show(error.localizedDescription, ok: false)
      }
    }
    await model.loadCommunityInstalled(refresh: true)
  }

  // MARK: Parts

  /// A workflow's flow before it is added, with All N steps opening it top to bottom.
  @ViewBuilder private func flow(_ listing: MarketListing) -> some View {
    let names = workflowNames(listing)
    if let flow = model.listingFlows[listing.id] {
      Section {
        MarketFlowCard(flow: flow, names: names.steps, waits: names.waits)
        if case .flow(let workflow, _) = flow {
          MarketFlowNotes(workflow: workflow).padding(.top, 10)
        }
      } header: {
        if case .flow(let workflow, let version) = flow {
          MarketCountHeader(
            title: Text("How it runs"),
            trailing: AnyView(
              NavigationLink {
                MarketWorkflowSteps(workflow: workflow, version: version, title: model.serverTitle) {
                  CommunityWorkflowBar(model: model, listing: listing)
                }
              } label: {
                HStack(spacing: 2) {
                  Text("All \(workflow.steps.count) steps")
                  Image(icon: .chevronRight).font(Typography.icon(14))
                }
                .fontWeight(.regular)
                .foregroundStyle(Palette.primaryInk)
              }
              .buttonStyle(.plain)))
        } else {
          Text("How it runs")
        }
      }
    } else {
      FormLoadingRow().padding(.vertical, 20).formBareRow()
    }
  }

  /// 已安装云端插件直接复用 `PluginHomeSections` 单一家园；未安装时预览清单项与权限说明。
  @ViewBuilder private func pluginBody(_ listing: MarketListing) -> some View {
    if let plugin = model.kettuPlugins.plugin(ofListing: listing.id), !preview {
      PluginHomeSections(model: model, plugin: plugin, sheet: $sheet, uninstalling: $uninstalling)
    } else {
      PluginItemsSection(rows: PluginItemRow.rows(adds: listing.adds))
      PluginListedRuns(script: (listing.adds ?? []).contains { $0.label == "script" })
    }
  }

  @ViewBuilder private func adds(_ listing: MarketListing) -> some View {
    let groups = (listing.adds ?? []).filter { !$0.items.isEmpty }
    if listing.kind == "workflow" {
      let tools = groups.filter { $0.label == "servers" || $0.label == "skills" }.flatMap(\.items)
      if !tools.isEmpty {
        Section {
          TwoLineLabel(
            title: Text("Needs installed"),
            note: Text(verbatim: tools.joined(separator: ", ")).font(Typography.mono(12.5, relativeTo: .footnote)),
            icon: .mcp)
        } footer: {
          FormFootnoteMark {
            Text(
              "It can start a task once you approve it and every MCP server and Skill it names is installed in Kettu on \(host.displayName)."
            )
          }
        }
      }
    } else if listing.kind != "mcp-server" {
      let shown = groups.filter { ["skills", "commands", "agents", "hooks", "servers"].contains($0.label) }
      if shown.contains(where: { $0.label == "hooks" }) {
        Section {
          Banner(tone: .warn, icon: .alert) {
            Text("It has hooks: they run commands on \(host.displayName) by themselves, outside the agent's sandbox.")
          }
          .formBareRow()
        }
      }
      if !shown.isEmpty {
        Section {
          ForEach(shown, id: \.label) { group in
            VStack(alignment: .leading, spacing: 6) {
              Text(addsName(group.label)).font(Typography.facts).foregroundStyle(Palette.ink3)
              MarketChips(names: group.items)
            }
            .padding(.vertical, 2)
          }
        } header: {
          model.installedHere(listing.id, kind: listing.kind) ? Text("Adds") : Text("Will add")
        }
      }
    }
  }

  private func addsName(_ label: String) -> String {
    switch label {
    case "skills": String(localized: "Skills")
    case "commands": String(localized: "Commands")
    case "agents": String(localized: "Subagents")
    case "hooks": String(localized: "Hooks")
    default: String(localized: "MCP servers")
    }
  }
}

/// A workflow listing's bar: Add, Update to a newer version, or Added with the library's workflow
/// a tap away.
struct CommunityWorkflowBar: View {
  let model: MarketplaceModel
  let listing: MarketListing

  var body: some View {
    let busy = model.busy.contains("community:\(listing.id)")
    MarketBar {
      if let entry = model.listingWorkflow(listing.id) {
        let installed: String? = if case .community(_, let version, _, _)? = entry.origin { version } else { nil }
        if let version = model.communityInstalled?.standings[listing.id]?.update(from: installed) {
          MarketBarAction(title: Text("Update to \(version)"), busy: busy) {
            Task { await model.addCommunityWorkflow(listing.id, name: listing.name, update: true) }
          }
        } else {
          MarketInstalledState(
            title: Text("Added"),
            note: entry.usable ? Text("Version \(installed ?? listing.version)") : Text("Waits for your approval"))
          NavigationLink(value: AppRoute.workflow(hostId: model.host.id, workflowId: entry.id)) {
            Text("Open")
          }
          .buttonStyle(.secondary(.regular))
        }
      } else {
        MarketBarAction(title: Text("Install & approve"), busy: busy) {
          Task { await model.addCommunityWorkflow(listing.id, name: listing.name, approve: true) }
        }
        MarketBarMore {
          Button {
            Task { await model.addCommunityWorkflow(listing.id, name: listing.name, approve: false) }
          } label: {
            Label("Add without approving", image: .download)
          }
        }
      }
    }
  }
}

/// Dates the Marketplace's service writes, in ISO 8601 with or without fractions of a second.
enum MarketDates {
  static func parse(_ text: String) -> Date? {
    (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
      ?? (try? Date(text, strategy: .iso8601))
  }
}

// MARK: Sheets

/// Install a skill from a listing: which agents get it.
struct CommunitySkillSheet: View {
  let model: MarketplaceModel
  let pick: CommunityPick
  @State private var chosen: Set<String> = []
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(title: String(localized: "Install \(pick.name)"))
      MarketSheetCard {
        HStack(spacing: 12) {
          MarketTile(art: .community(kind: pick.kind, slug: "", name: pick.name))
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: pick.name).fontWeight(.medium)
            Text(
              verbatim: ["@\(pick.handle)", String(localized: "Community"), pick.version].compactMap(\.self).joined(
                separator: " · ")
            )
            .font(.subheadline).foregroundStyle(.secondary)
          }
          Spacer(minLength: 0)
        }
        .frame(minHeight: 60)
      }
      .padding(.bottom, 10)
      AgentChecks(model: model, chosen: $chosen, forSkills: true)
      Text(
        "Kettu downloads it from the Kettu Marketplace, checks every file, keeps it on \(model.host.displayName) and hands it to these agents when a session starts."
      )
      .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
      SheetButton(title: Text("Install"), busy: model.busy.contains("skill:\(CommunityIds.kept(pick.id))")) {
        Task {
          let agents = AgentChecks.choice(chosen, model: model, forSkills: true)
          if await model.installCommunitySkill(pick.id, agents: agents) { dismiss() }
        }
      }
      .disabled(chosen.isEmpty)
    }
    .onAppear { chosen = Set(model.agents.filter { MarketplaceModel.takesSkills($0.id) }.map(\.id)) }
  }
}

/// Report a problem with a listing: the user's words alone go, with the computer's account.
struct ReportSheet: View {
  let model: MarketplaceModel
  let listingId: String
  let name: String
  @State private var message = ""
  @State private var busy = false
  @State private var failure: String?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(
        title: String(localized: "Report \(name)"),
        note: String(
          localized: "Tell the Tutti Marketplace what's wrong with it. Only your message goes, with your account."))
      MarketSheetCard {
        TextField(
          "It does more than it says, it doesn't work, it copies someone else's…", text: $message, axis: .vertical
        )
        .lineLimit(4...8)
        .padding(.vertical, 12)
      }
      if let failure {
        Text(verbatim: failure).font(.footnote).foregroundStyle(Palette.dangerStrong).padding(.top, 8)
      }
      SheetButton(title: Text("Send report"), busy: busy) {
        busy = true
        failure = nil
        Task {
          defer { busy = false }
          do {
            try await model.reportCommunity(listingId, message: message.trimmingCharacters(in: .whitespacesAndNewlines))
            dismiss()
          } catch {
            failure = error.localizedDescription
          }
        }
      }
      .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
  }
}

/// A bundle's Install or Update: what it runs, then a field for each value its manifest asks
/// for, a folder as text the computer completes. For an update, a value left empty keeps the one
/// set before.
struct BundleSheet: View {
  let model: MarketplaceModel
  let plan: BundlePlan
  let kept: MarketServer?
  @State private var values: [String: String] = [:]
  @State private var busy = false
  @State private var done = false
  @Environment(\.dismiss) private var dismiss

  private var host: HostModel { model.host }
  private var keys: [String] { kept.map { model.keys[$0.id] ?? [] } ?? [] }
  /// A text field's row (`.field`): 44 high, 12 in.
  fileprivate static let field = EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)

  private func keptValue(_ input: BundleInput) -> Bool { input.env.map(keys.contains) ?? false }

  private var missing: Bool {
    plan.inputs.contains { input in
      input.required && (values[input.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty && !keptValue(input)
    }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          MarketRow(
            tile: MarketTile(
              art: listing.map {
                .community(kind: $0.kind, slug: $0.slug, name: $0.name, icon: $0.resolvedIcon)
              } ?? .glyph(MarketTileArt.server),
              size: .list),
            title: plan.name, tight: true
          ) {
            MarketFacts(
              kind: MarketKind(text: String(localized: "MCP bundle"), icon: .package),
              parts: (listing.map { [Text(verbatim: "@\($0.handle)")] } ?? [])
                + [kept?.version.map { Text("\($0) → \(plan.version)") } ?? Text(verbatim: plan.version)])
          } trailing: {
            EmptyView()
          }
          .marketRowInsets(tight: true)
          .listRowSeparator(.hidden, edges: .bottom)
          Label {
            Self.twoLines(Text("Downloaded and checked"), checked.font(Typography.facts))
          } icon: {
            Image(icon: .shieldCheck).foregroundStyle(Palette.success)
          }
        }
        Section {
          Label {
            Self.twoLines(
              Text(verbatim: plan.type == "node" ? String(localized: "Tutti’s Node.js") : runtimeName),
              Text(verbatim: runsLine).font(Typography.mono(12.5, relativeTo: .footnote)))
          } icon: {
            Image(icon: .play)
          }
        } header: {
          Text("Will run")
        } footer: {
          FormFootnoteMark {
            Text("On \(host.displayName), for the agents you give it to, from the next session.")
          }
        }
        ForEach(Array(Self.groups(plan.inputs).enumerated()), id: \.offset) { _, group in
          if group.count == 1, !Self.inline(group[0]) {
            field(group[0])
          } else {
            Section {
              ForEach(group, id: \.key) { control($0) }
            }
          }
        }
      }
      .formPage(kept == nil ? Text("Install \(plan.name)") : Text("Update \(plan.name)"))
      .toolbar {
        ToolbarItem(placement: .principal) {
          VStack(spacing: 1) {
            Group {
              if kept == nil { Text("Install \(plan.name)") } else { Text("Update \(plan.name)") }
            }
            .font(Typography.navTitle).foregroundStyle(Palette.ink).lineLimit(1)
            HStack(spacing: 4) {
              HostIcon(host.info, size: 11, relativeTo: .caption)
              Text(verbatim: host.displayName).lineLimit(1)
            }
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
          }
          .accessibilityElement(children: .combine)
        }
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          if busy {
            DotMatrix(phase: .chase, size: 16, tint: Palette.ink3)
          } else {
            Button(action: commit) {
              Group { if kept == nil { Text("Install") } else { Text("Update") } }
                .foregroundStyle(missing ? Palette.faint : Palette.primaryInk)
            }
            .disabled(missing)
          }
        }
      }
    }
    .onAppear(perform: fill)
    .onDisappear {
      if !done { model.cancelBundle(plan) }
    }
  }

  /// The listing the plan came from, read when it was opened, with its bundle.
  private var source: (listing: MarketListing, bundle: BundleRef)? {
    model.listings.values.lazy.compactMap { read -> (MarketListing, BundleRef)? in
      if case .read(.listed(let listing, _, let bundle?)) = read, listing.name == plan.name { return (listing, bundle) }
      return nil
    }.first
  }
  private var listing: MarketListing? { source?.listing }

  private var checked: Text {
    if case .upload(let size)? = source?.bundle, size > 0 {
      let bytes = Int64(size).formatted(.byteCount(style: .file))
      return Text("SHA-256 matches · \(bytes) · nothing runs yet")
    }
    return Text("SHA-256 matches · nothing runs yet")
  }

  /// A title over its note, with the room `.frow .lbl small` gives them.
  private static func twoLines(_ title: Text, _ note: Text) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      title
      note.foregroundStyle(Palette.ink3)
    }
    .padding(.vertical, 2)
  }

  /// A number or a switch without a note, which shares a card with its neighbours (`.frow.noicon`).
  private static func inline(_ input: BundleInput) -> Bool {
    (input.type == "number" || input.type == "boolean") && (input.description ?? "").isEmpty
  }

  /// The inputs in the manifest's order, neighbouring numbers and switches on one card.
  private static func groups(_ inputs: [BundleInput]) -> [[BundleInput]] {
    var out: [[BundleInput]] = []
    for input in inputs {
      if inline(input), let last = out.last, let first = last.first, inline(first) {
        out[out.count - 1].append(input)
      } else {
        out.append([input])
      }
    }
    return out
  }

  /// A number with its stepper, or a switch.
  @ViewBuilder private func control(_ input: BundleInput) -> some View {
    if input.type == "boolean" {
      Toggle(
        input.title,
        isOn: Binding(get: { values[input.key] == "true" }, set: { values[input.key] = $0 ? "true" : "false" }))
    } else {
      let number = Double(values[input.key] ?? "") ?? input.min ?? 0
      Stepper(
        value: Binding(get: { number }, set: { values[input.key] = String(Int($0)) }),
        in: (input.min ?? 0)...(input.max ?? 1_000_000)
      ) {
        LabeledContent(input.title) { Text(values[input.key] ?? "").monospacedDigit() }
      }
    }
  }

  private var runtimeName: String {
    switch plan.type {
    case "python": String(localized: "Python")
    case "uv": String(localized: "uv")
    default: String(localized: "Its program")
    }
  }

  private var runsLine: String {
    plan.type == "node" && plan.runs.hasPrefix("node ") ? String(plan.runs.dropFirst(5)) : plan.runs
  }

  private func fill() {
    var start: [String: String] = [:]
    for input in plan.inputs {
      let value =
        plan.previous?[input.key] ?? (input.secret || kept != nil ? nil : input.default)
        ?? (input.type == "boolean" ? "false" : nil)
      if let value { start[input.key] = value }
    }
    values = start
  }

  private func binding(_ key: String) -> Binding<String> {
    Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
  }

  @ViewBuilder private func field(_ input: BundleInput) -> some View {
    let hint: String? =
      input.description?.isEmpty == false
      ? input.description
      : keptValue(input) || (kept != nil && !input.secret)
        ? String(localized: "Leave empty to keep the value you set before.")
        : input.secret
          ? String(
            localized:
              "Sent to \(host.displayName) over the encrypted channel and kept in its keychain. Not kept on this iPhone, and not shown again."
          )
          : input.type == "directory"
            ? String(localized: "A folder on \(host.displayName). Folders complete as you type.") : nil
    switch input.type {
    case "boolean":
      Section {
        Toggle(
          input.title,
          isOn: Binding(get: { values[input.key] == "true" }, set: { values[input.key] = $0 ? "true" : "false" }))
      } footer: {
        FormFootnoteMark {
          if let hint { Text(hint).tracking(-0.15) }
        }
      }
    case "number":
      Section {
        let number = Double(values[input.key] ?? "") ?? input.min ?? 0
        Stepper(
          value: Binding(get: { number }, set: { values[input.key] = String(Int($0)) }),
          in: (input.min ?? 0)...(input.max ?? 1_000_000)
        ) {
          LabeledContent(input.title) { Text(values[input.key] ?? "").monospacedDigit() }
        }
      } footer: {
        FormFootnoteMark {
          if let hint { Text(hint).tracking(-0.15) }
        }
      }
    default:
      Section {
        if input.secret {
          HStack(spacing: 8) {
            Image(icon: .lock).font(Typography.icon(16)).foregroundStyle(Palette.iconInk)
            SecureField(
              keptValue(input) ? String(localized: "Set · type to replace") : input.title, text: binding(input.key))
          }
          .formRowInsets(Self.field)
        } else if input.type == "directory" {
          HostPathField(host: host, text: binding(input.key), placeholder: input.title)
        } else {
          TextField(input.title, text: binding(input.key), axis: input.multiple ? .vertical : .horizontal)
            .font(Typography.mono(14.5, relativeTo: .body))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .formRowInsets(Self.field)
        }
      } header: {
        HStack {
          Text(input.title)
          Spacer()
          if input.secret {
            Text("Secret").fontWeight(.regular).foregroundStyle(Palette.faint)
          } else if input.required && !keptValue(input) {
            Text("Required").fontWeight(.regular).foregroundStyle(Palette.faint)
          }
        }
      } footer: {
        FormFootnoteMark {
          if let hint { Text(hint).tracking(-0.15) }
        }
      }
    }
  }

  private func commit() {
    busy = true
    Task {
      defer { busy = false }
      if await model.commitBundle(plan, values: values, updating: kept) {
        done = true
        dismiss()
      }
    }
  }
}

/// A path on the computer, typed with the computer's own folders offered as it is typed.
private struct HostPathField: View {
  let host: HostModel
  @Binding var text: String
  let placeholder: String
  @State private var offers: [String] = []
  /// The typed path is a folder the computer has.
  @State private var found = false

  var body: some View {
    HStack(spacing: 8) {
      Image(icon: .folder).font(Typography.icon(16)).foregroundStyle(Palette.iconInk)
      TextField(placeholder, text: $text)
        .font(Typography.mono(14.5, relativeTo: .body))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      if found {
        Image(icon: .check).font(Typography.icon(17)).foregroundStyle(Palette.success)
          .accessibilityLabel(Text("Folder found"))
      }
    }
    .formRowInsets(BundleSheet.field)
    .task(id: text) { await complete() }
    ForEach(offers, id: \.self) { path in
      Button {
        text = path
      } label: {
        Label {
          Text(verbatim: path).font(Typography.mono(13.5, relativeTo: .footnote)).lineLimit(1).truncationMode(.head)
        } icon: {
          ProjectFolderMark(size: 18)
        }
      }
      .foregroundStyle(.primary)
    }
  }

  private func complete() async {
    let typed = text.trimmingCharacters(in: .whitespaces)
    guard !typed.isEmpty else {
      offers = []
      found = false
      return
    }
    try? await Task.sleep(for: .milliseconds(250))
    guard !Task.isCancelled, let read = try? await host.client.completePath(typed) else { return }
    let separator: Character = read.folder.contains("\\") && !read.folder.contains("/") ? "\\" : "/"
    let lastPart = typed.split(separator: separator, omittingEmptySubsequences: false).last.map(String.init) ?? ""
    let typedFolder = typed.hasSuffix(String(separator)) ? typed : String(typed.dropLast(lastPart.count))
    found = read.exact?.kind == "folder"
    offers = read.entries.filter { $0.kind == "folder" && !$0.name.hasPrefix(".") }.prefix(4).map {
      typedFolder + $0.name + String(separator)
    }
    .filter { $0 != typed && $0 != typed + String(separator) }
  }
}
