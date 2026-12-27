import KettuKit
import SwiftUI

// The Kettu Marketplace on a computer: its listings as rows, a listing's page with Install or the
// controls of what is installed, Update to a newer version, an MCP bundle's install, and a report.
// The computer reads it with its own Kettu account.

extension CommunityItem {
  /// "@lena", or "@amigo · you" for the account's own.
  @MainActor func byline(mine: Bool) -> String {
    mine ? String(localized: "@\(handle) · you") : "@\(handle)"
  }
}

// MARK: A listing's page

/// A listing of the Kettu Marketplace: what it is, which computers have it, what it brings and
/// asks for, and who publishes it.
struct CommunityItemPage: View {
  /// The computer it is read through, which `Install` puts it on first.
  let model: MarketplaceModel
  let listingId: String
  let name: String
  /// As others see it, from the owner's own page: nothing installed here, Install and Report off.
  var preview = false
  @Environment(AppModel.self) private var app
  @State private var open: MarketOpen?
  @State private var page: MarketPagePick?
  @State private var preparing = false
  @State private var blocked: BundlePlan?
  @State private var removing: HostModel?
  @State private var skillFiles: SkillFilesResult?
  @State private var themeConflict: ThemeConflictState?
  @State private var themes = ThemeStore.shared

  private var host: HostModel { model.host }

  /// Sheets about the computer the page reads through.
  private var sheet: Binding<MarketSheet?> {
    Binding(get: { open?.sheet }, set: { open = $0.map { MarketOpen(model: model, sheet: $0) } })
  }

  // MARK: Where it is

  private var models: [MarketplaceModel] { app.hosts.map(MarketplaceModel.of) }

  private var kind: String {
    if case .read(.listed(let listing, _, _))? = model.listings[listingId] { return listing.kind }
    return models.contains { $0.keptCommunitySkill(listingId) != nil } ? "skill" : "mcp-server"
  }

  private func has(_ model: MarketplaceModel) -> Bool { model.installedHere(listingId, kind: kind) }

  private var holders: [MarketplaceModel] {
    preview ? [] : models.filter { $0.host.state.isConnected && has($0) }
  }

  private var absent: [MarketplaceModel] { models.filter { $0.host.state.isConnected && !has($0) } }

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
              "\($0) was taken down from the Tutti Marketplace. What you installed stays until you remove it, without updates."
            )
          } ?? Text("This was taken down from the Tutti Marketplace."))
      case .read(.gone)?:
        gone(
          title: Text("No longer listed"),
          text: keptName.map {
            Text("\($0) is no longer in the Tutti Marketplace. What you installed stays, without updates.")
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
        places
        removal
      case nil:
        FormLoadingRow().padding(.vertical, 40).formBareRow()
      }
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
      Text("Remove \(name) from \(removing?.displayName ?? "")?"),
      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible,
      presenting: removing
    ) { host in
      Button("Remove", role: .destructive) { Task { await remove(from: .of(host)) } }
    } message: { host in
      if let plugin = MarketplaceModel.of(host).kettuPlugins.plugin(ofListing: listingId) {
        MarketplaceModel.uninstallMessage(for: plugin)
      } else {
        Text("New sessions there start without it, and its files and keys are deleted.")
      }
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
      if case .read(.listed(let listing, _, _))? = model.listings[listingId], listing.kind == "workflow" {
        await model.loadListingFlow(listingId)
      }
    }
    .task(id: holders.map(\.host.id)) {
      if let model = holders.first, let kept = model.keptCommunitySkill(listingId) {
        skillFiles = await model.loadSkillFiles(id: kept.id, kind: "installed")
      }
    }
  }

  private var keptName: String? {
    for model in holders {
      if let skill = model.keptCommunitySkill(listingId) { return MarketText.title(skill.name) }
      if let server = model.keptCommunityServer(listingId) { return server.title }
      if let plugin = model.kettuPlugins.plugin(ofListing: listingId) { return model.pluginName(plugin) }
    }
    return themes.installedTheme(forListingId: listingId)?.theme.name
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

  @ViewBuilder private func gone(title: Text, text: Text) -> some View {
    Section {
      Banner(tone: .warn, icon: .alert) {
        VStack(alignment: .leading, spacing: 2) {
          title.fontWeight(.medium)
          text
        }
      }
      .formBareRow()
    }
    places
    removal
  }

  // MARK: Listed

  @ViewBuilder private func listed(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?) -> some View {
    head(listing, server: server, bundle: bundle)
    if let plan = blocked { blockedSection(plan) }
    if !preview, listing.kind != "theme" { places }
    switch listing.kind {
    case "theme": ThemeListingDetailSections(model: model, listing: listing, preview: preview)
    case "agent-plugin": pluginBody(listing)
    case "workflow":
      flow(listing)
      adds(listing)
    case "skill":
      Section {
        MarketBeforeInstallRow(
          icon: .sparkles, title: Text("Instructions your agents read"),
          detail: Text("They load it when what you ask matches what it helps with. Nothing runs in the background."))
      } header: {
        Text("What it does")
      }
      if let skillFiles { MarketSkillFilesSection(files: skillFiles) }
      adds(listing)
    default:
      if let spec = holders.lazy.compactMap({ $0.keptCommunityServer(listing.id) }).first?.spec ?? server?.spec {
        MarketServerNeedsSection(
          host: holders.first?.host ?? host, title: listing.name, spec: spec, website: server?.website)
      } else if let bundle {
        Section {
          MarketBeforeInstallRow(icon: .package, title: Text("Runs on your computer"), detail: bundleDetail(bundle))
        } header: {
          Text("What it needs")
        }
      }
      adds(listing)
    }
    about(listing)
    if !preview { removal }
  }

  private var places: some View {
    MarketPlacesSection { model in
      if preview { return MarketPlace() }
      if let kept = model.keptCommunitySkill(listingId) {
        return model.place(kept) { open = MarketOpen(model: model, sheet: .skillAgents($0)) }
      }
      if let kept = model.keptCommunityServer(listingId) {
        return model.place(kept) { page = MarketPagePick(hostId: model.host.id, id: $0.id) }
      }
      if let plugin = model.kettuPlugins.plugin(ofListing: listingId) {
        return model.place(plugin) { app.open(.plugin(hostId: model.host.id, pluginId: $0.id)) }
      }
      if let entry = model.listingWorkflow(listingId) {
        return MarketPlace(
          state: .here(
            on: entry.isEnabled,
            note: entry.block.map { Text($0.label) } ?? (entry.isEnabled ? Text("Ready") : Text("Off"))),
          set: entry.usable
            ? { on in Task { try? await WorkflowLibrary.of(model.host).setEnabled(entry.id, enabled: on) } } : nil,
          open: { app.open(.workflow(hostId: model.host.id, workflowId: entry.id)) })
      }
      return MarketPlace()
    }
  }

  private func head(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?) -> some View {
    let locale = WorkflowLocale.code
    let title = listing.shownName(locale: locale)
    let official = listing.official == true
    let about = listing.about?.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedIcon =
      listing.resolvedIcon
      ?? holders.lazy.compactMap { $0.kettuPlugins.plugin(ofListing: listing.id)?.contents.icon }.first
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
    return Section {
      MarketHero(
        art: .community(kind: listing.kind, slug: listing.slug, name: title, icon: resolvedIcon),
        title: title, kind: kindLabel, publisher: official ? "Tutti" : "@\(listing.handle)", verified: official,
        about: about?.isEmpty == false ? about : listing.shownDescription(locale: locale)
      ) {
        if preview {
          MarketHeroButton(title: Text("Install"), disabled: true) {}
        } else {
          primary(listing, server: server, bundle: bundle)
        }
      }
    }
  }

  // MARK: The one thing to do

  @ViewBuilder private func primary(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?) -> some View {
    if listing.kind == "theme" {
      themeAction(listing)
    } else if listing.kind == "plugin" {
      Text("Managed by its agent").font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
    } else if let newer = holders.lazy.compactMap({ $0.communityUpdate(listing.id, kind: listing.kind) }).first {
      MarketHeroButton(title: Text("Update"), busy: working(listing)) {
        Task { await update(listing, server: server, bundle: bundle) }
      }
      .accessibilityLabel(Text("Update to \(newer)"))
    } else if let signIn = holders.first(where: needsSignIn), let kept = signIn.keptCommunityServer(listing.id) {
      MarketHeroButton(title: Text("Sign in")) { open = MarketOpen(model: signIn, sheet: .connect(nil, kept)) }
    } else if !absent.isEmpty {
      MarketHeroButton(
        title: holders.isEmpty ? Text("Install") : Text("Install on more"), busy: working(listing),
        disabled: blocked != nil, quiet: !holders.isEmpty
      ) { install(listing, server: server, bundle: bundle) }
    }
  }

  private func needsSignIn(_ model: MarketplaceModel) -> Bool {
    guard let kept = model.keptCommunityServer(listingId), kept.on else { return false }
    return McpLibrary.of(model.host).state(of: kept, connection: model.connections[kept.id]) == .needsSignIn
  }

  private func working(_ listing: MarketListing) -> Bool {
    let keys = ["community:\(listing.id)", "skill:\(CommunityIds.kept(listing.id))", CommunityIds.kept(listing.id)]
    return preparing || models.contains { model in keys.contains(where: model.busy.contains) }
  }

  private func install(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?) {
    let lead = absent.contains { $0 === model } ? model : absent.first ?? model
    let name = listing.shownName(locale: WorkflowLocale.code)
    let start = { (thing: MarketThing) in
      thing.start(lead: lead, on: models) { open = MarketOpen(model: lead, sheet: $0) }
    }
    switch listing.kind {
    case "skill": start(.listedSkill(id: listing.id, name: name))
    case "workflow": start(.workflow(id: listing.id, name: name))
    case "agent-plugin":
      open = MarketOpen(model: lead, sheet: .pluginInstall(.kettu(id: listing.id), title: name))
    default:
      if let server {
        start(.server(server))
      } else if bundle != nil {
        Task { await prepare(listing, on: lead, kept: nil) }
      }
    }
  }

  private func update(_ listing: MarketListing, server: CatalogServer?, bundle: BundleRef?) async {
    for model in holders where model.communityUpdate(listing.id, kind: listing.kind) != nil {
      switch listing.kind {
      case "skill":
        if let kept = model.keptCommunitySkill(listing.id) { await model.updateCommunitySkill(kept) }
      case "workflow":
        _ = await model.addCommunityWorkflow(listing.id, name: listing.name, update: true, approve: true)
      case "agent-plugin":
        if let plugin = model.kettuPlugins.plugin(ofListing: listing.id) { await model.checkPluginUpdate(plugin) }
      default:
        guard let kept = model.keptCommunityServer(listing.id) else { continue }
        if let server {
          await model.updateCommunityServer(kept, to: server)
        } else if bundle != nil {
          await prepare(listing, on: model, kept: kept)
        }
      }
    }
  }

  @ViewBuilder private func themeAction(_ listing: MarketListing) -> some View {
    let busy = model.busy.contains("community:\(listing.id)") || themes.installingListingId == listing.id
    if let installed = themes.installedTheme(forListingId: listing.id) {
      let active = themes.selectedId == installed.id && themes.brokenActiveTheme == nil
      if model.communityUpdate(listing.id, kind: "theme") != nil {
        MarketHeroButton(title: Text("Update"), busy: busy) { installTheme(listing, update: true, use: active) }
      } else if active {
        MarketHeroButton(title: Text("In use"), disabled: true, quiet: true) {}
      } else {
        MarketHeroButton(title: Text("Use")) {
          themes.select(id: installed.id, host: host, crossFade: true)
          model.show(String(localized: "Switched to \(installed.theme.name) on this \(UIDevice.current.model)."))
        }
      }
    } else {
      MarketHeroButton(title: Text("Install"), busy: busy) { installTheme(listing, update: false, use: true) }
    }
  }

  private func installTheme(_ listing: MarketListing, update: Bool, use: Bool) {
    Task {
      if let hit = await model.installMarketplaceTheme(
        listingId: listing.id, name: listing.name, update: update, use: use)
      {
        themeConflict = hit
      }
    }
  }

  // MARK: About

  private func about(_ listing: MarketListing) -> some View {
    let publisher = listing.official == true ? "Tutti" : "@\(listing.handle)"
    let day = MarketDay.text(listing.updatedAt)
    return Section {
      LabeledContent("Version") {
        Text(verbatim: [listing.version, day].compactMap(\.self).joined(separator: " · ")).monospacedDigit()
      }
      if listing.visibility == .onlyMe {
        LabeledContent("Visible to") { Text("Only me") }
      } else if listing.installs > 0 {
        LabeledContent("Installed") {
          Text("\(listing.installs.formatted(.number.notation(.compactName))) times")
        }
      }
      NavigationLink {
        MarketPublicPublisherPage(
          model: model, handle: listing.handle, displayName: publisher, verified: listing.official == true)
      } label: {
        LabeledContent("Publisher") { Text(verbatim: publisher) }
      }
      if listing.kind != "theme", !holders.isEmpty {
        MarketActionRow(title: Text("Check for updates"), busy: checking) { Task { await check(listing) } }
      }
      if listing.kind == "theme", let installed = themes.installedTheme(forListingId: listing.id) {
        MarketActionRow(title: Text("Check for updates"), busy: checking) {
          Task {
            await model.checkSingleThemeUpdate(
              listingId: listing.id, name: installed.theme.name,
              installedVersion: installed.marketplace?.version ?? installed.theme.version)
          }
        }
        if themes.hasCustomOptions(for: installed) {
          MarketActionRow(title: Text("Reset options")) { themes.resetOptions(for: installed, host: host) }
        }
      }
      if !listing.mine || preview {
        Button {
          open = MarketOpen(model: model, sheet: .report(listingId: listing.id, name: listing.name))
        } label: {
          HStack {
            Text("Report…").foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(preview)
      }
    } header: {
      Text("About")
    }
  }

  private var checking: Bool {
    models.contains { model in model.busy.contains { $0.hasPrefix("check:") } }
  }

  private func check(_ listing: MarketListing) async {
    for model in holders {
      if let kept = model.keptCommunityServer(listing.id) {
        await model.checkSingleServerUpdate(kept)
      } else if let kept = model.keptCommunitySkill(listing.id) {
        await model.checkSingleSkillUpdate(kept)
      } else if let plugin = model.kettuPlugins.plugin(ofListing: listing.id) {
        await model.checkPluginUpdate(plugin)
      } else if let entry = model.listingWorkflow(listing.id) {
        let version: String? = if case .community(_, let version, _, _)? = entry.origin { version } else { nil }
        await model.checkSingleWorkflowUpdate(
          listingId: listing.id, name: entry.shownName, installedVersion: version)
      }
    }
  }

  private var shareLink: URL? {
    guard case .read(.listed(_, let server, _))? = model.listings[listingId] else { return nil }
    let link = server?.repository ?? server?.website
    return link.flatMap(URL.init(string:))
  }

  // MARK: Removing

  @ViewBuilder private var removal: some View {
    if let theme = themes.installedTheme(forListingId: listingId), kind == "theme" {
      if theme.isRemovable {
        Section { MarketRemoveRow(title: Text("Remove…")) { removing = host } }
      }
    } else if !holders.isEmpty {
      Section {
        ForEach(holders.filter { $0.listingWorkflow(listingId) == nil }, id: \.host.id) { model in
          MarketRemoveRow(title: Text("Remove from \(model.host.displayName)…")) { removing = model.host }
        }
      }
    }
  }

  private func remove(from model: MarketplaceModel) async {
    if let skill = model.keptCommunitySkill(listingId) {
      await model.removeSkill(skill)
    } else if let server = model.keptCommunityServer(listingId) {
      await model.uninstallServer(server)
    } else if let plugin = model.kettuPlugins.plugin(ofListing: listingId) {
      await model.uninstallPlugin(plugin)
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

  // MARK: A bundle

  private func bundleDetail(_ bundle: BundleRef) -> Text {
    switch bundle {
    case .upload(let size):
      Text("Package size \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))")
    case .url(let url):
      Text("Downloaded from \(URL(string: url)?.host() ?? url)")
    }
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
  private func prepare(_ listing: MarketListing, on model: MarketplaceModel, kept: MarketServer?) async {
    guard !preparing else { return }
    preparing = true
    defer { preparing = false }
    switch await model.prepareBundle(listing.id, name: listing.name, kept: kept) {
    case .done: blocked = nil
    case .ask(let plan):
      blocked = nil
      open = MarketOpen(model: model, sheet: .bundle(plan, kept: kept))
    case .blocked(let plan): blocked = plan
    }
  }

  /// The step names the listing gives, and those that wait for the user.
  private func workflowNames(_ listing: MarketListing) -> (steps: [String], waits: [String]) {
    let groups = listing.adds ?? []
    return (
      groups.first { $0.label == "steps" }?.items ?? [], groups.first { $0.label == "waits" }?.items ?? []
    )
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
    if let holder = holders.first, let plugin = holder.kettuPlugins.plugin(ofListing: listing.id) {
      PluginHomeSections(
        model: holder, plugin: plugin,
        sheet: Binding(
          get: { open?.sheet }, set: { open = $0.map { MarketOpen(model: holder, sheet: $0) } }))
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
              "It can start a task once you approve it and every MCP server and Skill it names is installed in Tutti on \(host.displayName)."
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
          [
            .row(String(localized: "Add without approving"), icon: .download) {
              Task { await model.addCommunityWorkflow(listing.id, name: listing.name, approve: false) }
            }
          ]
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

/// Report a problem with a listing: the user's words alone go, with the computer's account.
struct ReportSheet: View {
  let model: MarketplaceModel
  let listingId: String
  let name: String
  @State private var message = ""
  @State private var busy = false
  @State private var failure: String?
  @Environment(\.putAway) private var putAway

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
            putAway()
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
      .formPage(kept == nil ? Text("Install \(plan.name)") : Text("Update \(plan.name)"), computer: host)
      .toolbar {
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
