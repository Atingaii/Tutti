import KettuKit
import SwiftUI

/// A listing's page as the computer last read it.
enum ListingRead: Equatable {
  case read(CommunityListing)
  case failed(String)
}

/// A workflow listing's flow before it is added: the workflow its file reads, or only the step
/// names the listing gives when the computer can't read the file.
enum ListingFlow: Equatable {
  case flow(Workflow, version: String)
  case names
}

/// A server just added by hand, and how the computer found it signs in.
struct AddedServer: Identifiable, Equatable {
  var server: MarketServer
  /// `browser` or `device`; nil when it needs no sign-in Kettu can do.
  var flow: String?
  /// Why the sign-in could not be checked, when it could not.
  var unchecked: String?
  var id: String { server.id }
}

/// Where a bundle's Install or Update goes next.
enum BundleStep {
  case done
  case ask(BundlePlan)
  case blocked(BundlePlan)
}

/// What the Kettu Marketplace and Published do, with the computer's own Kettu account: the
/// directory paged by kind, installing and updating what it lists, the bundles of MCP servers,
/// and what the account published.
extension MarketplaceModel {
  /// Builds the cloud directory query scope from the active Discover filter and search text.
  func communityScope(kind: String? = nil, query overrideQuery: String? = nil, publisher: String? = nil)
    -> CommunityScope
  {
    let text = (overrideQuery ?? query).trimmingCharacters(in: .whitespaces)
    return CommunityScope(
      kind: kind ?? discoverFilter.communityKind,
      query: text.isEmpty ? nil : String(text.prefix(100)),
      category: nil,
      publisher: publisher,
      sort: .popular)
  }

  /// Reads the first page of a scope once; failures stay retryable and keep prior items on refresh.
  func loadCommunity(_ scope: CommunityScope, refresh: Bool = false) async {
    var start = communityPages[scope] ?? CommunityPages()
    guard let token = start.beginLoad(refresh: refresh) else { return }
    communityPages[scope] = start
    do {
      let page = try await host.client.marketCommunity(
        query: scope.query, kind: scope.kind, category: scope.category, publisher: scope.publisher,
        sort: scope.sort, refresh: refresh)
      var pages = communityPages[scope] ?? start
      pages.finishLoad(token: token, page: page)
      communityPages[scope] = pages
    } catch is CancellationError {
      var pages = communityPages[scope] ?? start
      pages.cancelLoad(token: token)
      communityPages[scope] = pages
    } catch {
      var pages = communityPages[scope] ?? start
      if Task.isCancelled {
        pages.cancelLoad(token: token)
      } else {
        pages.failLoad(token: token, error: error.localizedDescription)
      }
      communityPages[scope] = pages
    }
  }

  /// The next page of a scope, after the ones read.
  func loadMoreCommunity(_ scope: CommunityScope) async {
    guard var start = communityPages[scope], let (token, cursor) = start.beginMore() else { return }
    communityPages[scope] = start
    do {
      let page = try await host.client.marketCommunity(
        query: scope.query, kind: scope.kind, category: scope.category, publisher: scope.publisher,
        sort: scope.sort, cursor: cursor)
      guard var pages = communityPages[scope] else { return }
      pages.finishMore(token: token, page: page)
      communityPages[scope] = pages
    } catch is CancellationError {
      guard var pages = communityPages[scope] else { return }
      pages.cancelMore(token: token)
      communityPages[scope] = pages
    } catch {
      guard var pages = communityPages[scope] else { return }
      if Task.isCancelled {
        pages.cancelMore(token: token)
      } else {
        pages.failMore(token: token, error: error.localizedDescription)
      }
      communityPages[scope] = pages
    }
  }

  /// Reads every scope shown again, skipping the host's cache and keeping prior items if a refresh fails.
  func refreshCommunity() async {
    let plan = CommunityPages.refreshPlan(existing: communityPages.keys, active: communityScope())
    for scope in plan.drop { communityPages.removeValue(forKey: scope) }
    for scope in plan.refresh { await loadCommunity(scope, refresh: true) }
    await loadCommunityInstalled(refresh: true)
  }

  func loadCommunityInstalled(refresh: Bool = false) async {
    if let read = try? await host.client.communityInstalled(refresh: refresh) { communityInstalled = read }
  }

  /// A listing's page; `fresh` reads it again even when it was read before.
  func loadListing(_ id: String, fresh: Bool = false) async {
    if !fresh, case .read? = listings[id] { return }
    do {
      listings[id] = .read(try await host.client.communityListing(id))
    } catch {
      listings[id] = .failed(error.localizedDescription)
    }
  }

  /// A workflow listing's flow; a computer older than the call, or a file it refuses, leaves the
  /// listing's step names to draw.
  func loadListingFlow(_ id: String) async {
    if case .flow? = listingFlows[id] { return }
    do {
      let read = try await host.client.communityWorkflow(id)
      listingFlows[id] = read.workflow.map { .flow($0, version: read.version) } ?? .names
    } catch {
      listingFlows[id] = .names
    }
  }

  // MARK: What this computer has of a listing

  func keptCommunitySkill(_ listingId: String) -> MarketSkill? { keptSkill(CommunityIds.kept(listingId)) }

  /// 查找社区 MCP 条目对应的已装服务器（优先按 `kettu:<id>` 精确匹配，其次按已读取的 spec 同源指纹匹配）。
  func keptCommunityServer(_ listingId: String) -> MarketServer? {
    if let exact = keptServer(CommunityIds.kept(listingId)) { return exact }
    if case .read(.listed(_, let server?, _))? = listings[listingId] {
      return keptServer(matching: server)
    }
    return nil
  }

  /// The workflow the library has of a listing.
  func listingWorkflow(_ listingId: String) -> WorkflowEntry? {
    WorkflowLibrary.of(host).entries.first {
      if case .community(let id, _, _, _)? = $0.origin { return id == listingId }
      return false
    }
  }

  func installedHere(_ listingId: String, kind: String) -> Bool {
    switch kind {
    case "skill": keptCommunitySkill(listingId) != nil
    case "workflow": listingWorkflow(listingId) != nil
    case "agent-plugin": kettuPlugins.plugin(ofListing: listingId) != nil
    case "theme": ThemeStore.shared.installedTheme(forListingId: listingId) != nil
    default: keptCommunityServer(listingId) != nil
    }
  }

  /// The version an installed listing can update to; nil while it is current or not here.
  func communityUpdate(_ listingId: String, kind: String) -> String? {
    let installed: String?
    switch kind {
    case "skill":
      guard let kept = keptCommunitySkill(listingId) else { return nil }
      installed = kept.version
    case "workflow":
      guard case .community(_, let version, _, _)? = listingWorkflow(listingId)?.origin else { return nil }
      installed = version
    case "agent-plugin":
      guard let plugin = kettuPlugins.plugin(ofListing: listingId) else { return nil }
      installed = plugin.contents.version
    case "theme":
      guard let theme = ThemeStore.shared.installedTheme(forListingId: listingId) else { return nil }
      installed = theme.marketplace?.version ?? theme.theme.version
    default:
      guard let kept = keptCommunityServer(listingId) else { return nil }
      installed = kept.version
    }
    return communityInstalled?.standings[listingId]?.update(from: installed)
  }

  /// Installs or updates a Marketplace theme via `themes.installMarketplace`.
  /// Returns a conflict prompt state when another theme already uses the same name.
  @discardableResult
  func installMarketplaceTheme(
    listingId: String,
    name: String,
    update: Bool = false,
    use: Bool = true
  ) async -> ThemeConflictState? {
    let key = "community:\(listingId)"
    guard !busy.contains(key) else { return nil }
    busy.insert(key)
    defer { busy.remove(key) }
    do {
      let response = try await ThemeStore.shared.installMarketplace(
        listingId: listingId, on: host, update: update, use: use)
      switch response.status {
      case "installed":
        await loadCommunityInstalled(refresh: true)
        show(
          update
            ? String(localized: "Updated \(name).")
            : String(localized: "Installed \(name)."))
        return nil
      case "conflict":
        if let token = response.token {
          return ThemeConflictState(
            token: token,
            name: response.name ?? name,
            installedName: response.installedName ?? name)
        }
        show(String(localized: "Couldn't install \(name)."), ok: false)
        return nil
      default:
        let detail = response.error.map(ThemeStore.describeError) ?? String(localized: "Install failed.")
        show(
          update
            ? String(localized: "Couldn't update \(name): \(detail)")
            : String(localized: "Couldn't install \(name): \(detail)"),
          ok: false)
        return nil
      }
    } catch {
      show(
        update
          ? String(localized: "Couldn't update \(name): \(error.localizedDescription)")
          : String(localized: "Couldn't install \(name): \(error.localizedDescription)"),
        ok: false)
      return nil
    }
  }

  /// Confirms replacing an existing theme after a name conflict.
  func replaceThemeConflict(token: String, name: String) async {
    do {
      let response = try await ThemeStore.shared.replaceConflict(token: token, on: host, activate: true)
      if response.status == "installed" {
        await loadCommunityInstalled(refresh: true)
        show(String(localized: "Installed \(name)."))
      } else {
        let detail = response.error.map(ThemeStore.describeError) ?? String(localized: "Replace failed.")
        show(String(localized: "Couldn't replace \(name): \(detail)"), ok: false)
      }
    } catch {
      show(String(localized: "Couldn't replace \(name): \(error.localizedDescription)"), ok: false)
    }
  }

  /// The version a kept skill or server from a listing can update to.
  func update(forKept id: String, version: String?) -> String? {
    guard let listing = CommunityIds.listing(of: id) else { return nil }
    return communityInstalled?.standings[listing]?.update(from: version)
  }

  // MARK: Single-item cache-bypassing update checks

  /// Bypasses cache to check whether an installed Marketplace theme has an update.
  func checkSingleThemeUpdate(listingId: String, name: String, installedVersion: String?) async {
    let key = "check:theme:\(listingId)"
    guard !busy.contains(key) else { return }
    busy.insert(key)
    defer { busy.remove(key) }
    do {
      let read = try await host.client.communityInstalled(refresh: true)
      communityInstalled = read
      await loadListing(listingId, fresh: true)
      await ThemeStore.shared.refresh(from: host)
      let current =
        ThemeStore.shared.installedTheme(forListingId: listingId)?.marketplace?.version
        ?? installedVersion
      reportStandingUpdate(standing: read.standings[listingId], name: name, installedVersion: current)
    } catch {
      show(String(localized: "Couldn't check \(name) for an update: \(error.localizedDescription)"), ok: false)
    }
  }

  /// Bypasses cache to check whether an installed skill (Marketplace or catalog/GitHub) has an update.
  func checkSingleSkillUpdate(_ kept: MarketSkill) async {
    let key = "check:skill:\(kept.id)"
    guard !busy.contains(key) else { return }
    busy.insert(key)
    defer { busy.remove(key) }
    let name = MarketText.title(kept.name)
    do {
      if let listingId = CommunityIds.listing(of: kept.id) {
        let read = try await host.client.communityInstalled(refresh: true)
        communityInstalled = read
        await loadListing(listingId, fresh: true)
        if let result = try? await host.client.checkSkillUpdates(ids: [kept.id]) {
          setSkillUpdate(result.updates[kept.id], for: kept.id)
        }
        if let version = read.standings[listingId]?.update(from: kept.version) {
          show(String(localized: "\(name) \(version) is available."))
          return
        }
        if let info = skillUpdates[kept.id], info.hasUpdate {
          if let latest = info.latest, !latest.isEmpty {
            show(String(localized: "\(name) \(latest) is available."))
          } else {
            show(String(localized: "An update is available for \(name)."))
          }
          return
        }
        reportStandingUpdate(standing: read.standings[listingId], name: name, installedVersion: kept.version)
      } else {
        let result = try await host.client.checkSkillUpdates(ids: [kept.id])
        let info = result.updates[kept.id]
        setSkillUpdate(info, for: kept.id)
        await loadSkills(refresh: true)
        if let error = info?.error, !error.isEmpty {
          show(String(localized: "Couldn't check \(name) for an update: \(error)"), ok: false)
        } else if let info, info.hasUpdate {
          if let latest = info.latest, !latest.isEmpty {
            show(String(localized: "\(name) \(latest) is available."))
          } else {
            show(String(localized: "An update is available for \(name)."))
          }
        } else {
          show(String(localized: "\(name) is up to date."))
        }
      }
    } catch {
      show(String(localized: "Couldn't check \(name) for an update: \(error.localizedDescription)"), ok: false)
    }
  }

  /// Bypasses cache to check whether an installed Marketplace workflow has an update.
  func checkSingleWorkflowUpdate(listingId: String, name: String, installedVersion: String?) async {
    let key = "check:workflow:\(listingId)"
    guard !busy.contains(key) else { return }
    busy.insert(key)
    defer { busy.remove(key) }
    do {
      let read = try await host.client.communityInstalled(refresh: true)
      communityInstalled = read
      await loadListing(listingId, fresh: true)
      await WorkflowLibrary.of(host).load()
      let current: String? =
        if case .community(_, let version, _, _)? = listingWorkflow(listingId)?.origin {
          version
        } else {
          installedVersion
        }
      reportStandingUpdate(standing: read.standings[listingId], name: name, installedVersion: current)
    } catch {
      show(String(localized: "Couldn't check \(name) for an update: \(error.localizedDescription)"), ok: false)
    }
  }

  /// Bypasses cache to check whether an installed MCP server has an update.
  func checkSingleServerUpdate(_ kept: MarketServer) async {
    let key = "check:server:\(kept.id)"
    guard !busy.contains(key) else { return }
    busy.insert(key)
    defer { busy.remove(key) }
    let name = kept.title
    do {
      if let listingId = CommunityIds.listing(of: kept.id) {
        let read = try await host.client.communityInstalled(refresh: true)
        communityInstalled = read
        await loadListing(listingId, fresh: true)
        reportStandingUpdate(standing: read.standings[listingId], name: name, installedVersion: kept.version)
      } else {
        await loadCatalog(refresh: true)
        await loadKept()
        show(String(localized: "\(name) is up to date."))
      }
    } catch {
      show(String(localized: "Couldn't check \(name) for an update: \(error.localizedDescription)"), ok: false)
    }
  }

  private func reportStandingUpdate(standing: CommunityStanding?, name: String, installedVersion: String?) {
    if let newer = standing?.update(from: installedVersion) {
      show(String(localized: "\(name) \(newer) is available."))
      return
    }
    switch standing {
    case .takenDown?, .gone?:
      show(String(localized: "\(name) is no longer listed in the Marketplace."))
    case .unknown(let reason)? where !reason.isEmpty:
      show(String(localized: "Couldn't check \(name) for an update: \(reason)"), ok: false)
    default:
      show(String(localized: "\(name) is up to date."))
    }
  }

  // MARK: Installing from it

  /// The host downloads and checks the listing's skill, then Kettu keeps it for `agents`.
  @discardableResult
  func installCommunitySkill(
    _ listingId: String, agents: MarketAgents, onChange: (@MainActor () -> Void)? = nil
  ) async -> Bool {
    let done = await installSkill(
      .kettu(id: listingId), agents: agents, key: "skill:\(CommunityIds.kept(listingId))", onChange: onChange)
    if done { await loadCommunityInstalled(refresh: true) }
    return done
  }

  /// A skill from a listing at the listing's version, keeping its agents and switch.
  func updateCommunitySkill(_ kept: MarketSkill) async {
    guard let listing = CommunityIds.listing(of: kept.id), !busy.contains("community:\(listing)") else { return }
    busy.insert("community:\(listing)")
    defer { busy.remove("community:\(listing)") }
    do {
      var skill = try await host.client.addSkill(.kettu(id: listing))
      skill.agents = kept.agents
      skill.on = kept.on
      let updated = skill
      try await editSkills { $0.map { $0.id == kept.id ? updated : $0 } }
      await loadCommunityInstalled(refresh: true)
      show(String(localized: "\(MarketText.title(skill.name)) updated to \(skill.version ?? "")."))
    } catch {
      show(
        String(localized: "Couldn't update \(MarketText.title(kept.name)): \(error.localizedDescription)"), ok: false)
    }
  }

  /// 将社区 Workflow 安装到宿主库，支持一步安装并批准（兼容旧宿主回退）。
  @discardableResult
  func addCommunityWorkflow(
    _ listingId: String, name: String, update: Bool = false, approve: Bool = false
  ) async -> WorkflowEntry? {
    let key = "community:\(listingId)"
    guard !busy.contains(key) else { return nil }
    busy.insert(key)
    defer { busy.remove(key) }
    do {
      let entry = try await host.client.addCommunityWorkflow(listingId, approve: approve ? true : nil)
      WorkflowLibrary.of(host).keep(entry)
      await loadCommunityInstalled(refresh: true)
      if entry.usable {
        show(
          update
            ? String(localized: "\(entry.shownName) updated and ready to use.")
            : String(localized: "Added \(entry.shownName). Ready to start tasks."))
      } else if update, case .community(_, let version, _, _)? = entry.origin {
        show(String(localized: "\(entry.shownName) updated to \(version). Approve the new version to use it."))
      } else {
        show(String(localized: "Added \(entry.shownName). Approve it to start tasks with it."))
      }
      return entry
    } catch {
      show(
        update
          ? String(localized: "Couldn't update \(name): \(error.localizedDescription)")
          : String(localized: "Couldn't install \(name): \(error.localizedDescription)"), ok: false)
      return nil
    }
  }

  /// A kept server from a listing, moved to what the listing now runs, keeping its choices; values
  /// for its environment go to the key store.
  func updateCommunityServer(_ kept: MarketServer, to server: CatalogServer, values: [String: String] = [:]) async {
    do {
      try await editServers { list in
        list.map {
          guard $0.id == kept.id else { return $0 }
          var next = $0
          next.title = server.title
          next.version = server.version
          next.spec = server.spec
          return next
        }
      }
      await loadCommunityInstalled(refresh: true)
      let filled = values.filter { !$0.value.isEmpty }
      if !filled.isEmpty { keys = try await host.client.setMarketKeys(serverId: kept.id, values: filled) }
      show(String(localized: "\(server.title) updated to \(server.version)."))
    } catch {
      show(String(localized: "Couldn't update \(kept.title): \(error.localizedDescription)"), ok: false)
    }
  }

  func reportCommunity(_ listingId: String, message: String) async throws {
    try await host.client.reportCommunity(listingId, message: message)
    show(String(localized: "Report sent to the Tutti Marketplace."))
  }

  // MARK: MCP bundles

  /// Installs a staged bundle with the values filled in: the host moves it into place and gives
  /// the server to keep, whose environment values go to the key store.
  @discardableResult
  func commitBundle(_ plan: BundlePlan, values: [String: String], updating kept: MarketServer?) async -> Bool {
    guard let token = plan.token else { return false }
    let (args, env) = plan.split(values)
    let server: CatalogServer
    do {
      server = try await host.client.bundleCommit(token: token, values: args)
    } catch {
      show(
        kept == nil
          ? String(localized: "Couldn't install \(plan.name): \(error.localizedDescription)")
          : String(localized: "Couldn't update \(plan.name): \(error.localizedDescription)"), ok: false)
      return false
    }
    if let kept {
      await updateCommunityServer(kept, to: server, values: env)
      return true
    }
    let done = await installServer(server, agents: .all, values: env)
    if done { await loadCommunityInstalled(refresh: true) }
    return done
  }

  /// Install or Update of a bundle listing: the computer downloads, checks and stages it. One that
  /// asks nothing, or an update whose values are all kept, installs at once; otherwise the plan
  /// goes to the sheet, or says why it can't install here.
  func prepareBundle(_ listingId: String, name: String, kept: MarketServer?) async -> BundleStep {
    let key = "community:\(listingId)"
    guard !busy.contains(key) else { return .done }
    busy.insert(key)
    defer { busy.remove(key) }
    let plan: BundlePlan
    do {
      plan = try await host.client.bundlePrepare(listingId)
    } catch {
      show(
        kept == nil
          ? String(localized: "Couldn't install \(name): \(error.localizedDescription)")
          : String(localized: "Couldn't update \(name): \(error.localizedDescription)"), ok: false)
      return .done
    }
    if plan.blocked != nil { return .blocked(plan) }
    let keys = kept.map { self.keys[$0.id] ?? [] } ?? []
    let values = plan.previous ?? [:]
    let asks = plan.inputs.contains { input in
      if let env = input.env { return input.required && !keys.contains(env) }
      return input.required && (values[input.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        && input.default == nil
    }
    if kept != nil ? !asks : plan.inputs.isEmpty {
      await commitBundle(plan, values: values, updating: kept)
      return .done
    }
    return .ask(plan)
  }

  /// Update of a kept server from a listing: to what the listing now runs, or through its bundle.
  func updateCommunityServer(_ kept: MarketServer) async -> BundleStep {
    guard let listingId = CommunityIds.listing(of: kept.id) else { return .done }
    await loadListing(listingId, fresh: true)
    switch listings[listingId] {
    case .read(.listed(_, let server?, _))?:
      await updateCommunityServer(kept, to: server)
      return .done
    case .read(.listed(_, nil, _?))?:
      return await prepareBundle(listingId, name: kept.title, kept: kept)
    case .failed(let message)?:
      show(String(localized: "Couldn't update \(kept.title): \(message)"), ok: false)
      return .done
    default:
      return .done
    }
  }

  /// Removes what was staged and not installed.
  func cancelBundle(_ plan: BundlePlan?) {
    guard let token = plan?.token else { return }
    let client = host.client
    Task { try? await client.bundleCancel(token) }
  }

  // MARK: Published

  /// 读取宿主 Kettu 账号及已发布列表；未登录时始终保留 Published 空间入口并展示登录引导卡。
  func loadAccount(refresh: Bool = true) async {
    guard let token = accountState.beginLoad(refresh: refresh) else { return }
    do {
      let read = try await host.client.marketAccount()
      guard accountState.finishLoad(token: token, account: read) else { return }
      if read == nil {
        published = nil
        publishedError = nil
      } else {
        await loadPublished()
      }
    } catch is CancellationError {
      accountState.cancelLoad(token: token)
    } catch {
      if Task.isCancelled {
        accountState.cancelLoad(token: token)
      } else {
        accountState.failLoad(token: token, error: error.localizedDescription)
      }
    }
  }

  func loadPublished() async {
    do {
      let read = try await host.client.marketPublished()
      published = read
      publishedError = nil
      if read.account == nil { account = nil }
    } catch is CancellationError {
      return
    } catch {
      if Task.isCancelled { return }
      publishedError = error.localizedDescription
    }
  }

  func discardDraft(_ draft: PublishDraft) async {
    do {
      try await host.client.discardPublishDraft(draft.id)
      show(String(localized: "Discarded the draft of \(draft.manifest.name)."))
      await loadPublished()
    } catch {
      show(error.localizedDescription, ok: false)
    }
  }

  func setPublisher(_ handle: String) async throws {
    let publisher = try await host.client.setPublisher(handle)
    show(String(localized: "Your publisher name is @\(publisher.handle)."))
    await loadPublished()
  }

  func updateListing(_ listing: MineListing, _ change: ListingChange) async throws {
    let saved = try await host.client.updateListing(listing.id, change: change)
    switch change.visibility {
    case .unlisted?: show(String(localized: "Unlisted \(saved.name)."))
    case .everyone? where listing.visibility == .unlisted: show(String(localized: "\(saved.name) is listed again."))
    default: show(String(localized: "Saved \(saved.name)."))
    }
    await loadPublished()
  }

  /// List again: back into the directory, as before it was unlisted.
  func relist(_ listing: MineListing) async {
    do {
      try await updateListing(listing, ListingChange(visibility: .everyone))
    } catch {
      show(error.localizedDescription, ok: false)
    }
  }

  func withdrawVersion(_ listing: MineListing, _ version: String) async throws {
    _ = try await host.client.withdrawVersion(listing.id, version: version)
    show(String(localized: "Withdrew \(version) of \(listing.name)."))
    await loadPublished()
  }

  func deleteListing(_ listing: MineListing) async throws {
    try await host.client.deleteListing(listing.id)
    show(String(localized: "Deleted \(listing.name)."))
    await loadPublished()
  }

  /// Publishes a checked folder once confirmed; the sheet keeps a refusal's problems.
  func publishFolder(
    _ path: String, draftId: String?, visibility: ListingVisibility?, notes: String?, handle: String?, name: String,
    version: String?
  ) async throws {
    let result = try await host.client.publishFolder(
      path, draftId: draftId, visibility: visibility, notes: notes, handle: handle)
    if let held = result.held {
      show(String(localized: "\(name) \(held) is waiting for review"), waiting: true)
    } else {
      show(String(localized: "Published \(name) \(version ?? "")."))
    }
    await loadPublished()
  }

  // MARK: Adding your own

  /// A server added by hand: a URL is first asked how it signs in, with the headers typed. Its
  /// secrets go to the key store. One that signs in starts its Connect, and stays kept if that
  /// does not finish, since the user typed it in.
  func addServer(
    name: String, spec: JSONValue, secrets: [String: String], headers: [(name: String, value: String)],
    agents: MarketAgents = .all
  ) async throws {
    var spec = spec
    var flow: String?
    var unchecked: String?
    if spec["type"]?.stringValue == "http", spec["transport"]?.stringValue == "streamable-http",
      let url = spec["url"]?.stringValue
    {
      do {
        flow = try await host.client.detectSignIn(url: url, headers: headers)
        if let flow, case .object(var fields) = spec {
          fields["oauth"] = ["flow": .string(flow)]
          spec = .object(fields)
        }
      } catch {
        unchecked = error.localizedDescription
      }
    }
    let entry = MarketServer(
      id: "manual:\(UUID().uuidString.lowercased())", name: name, title: name, source: "manual", version: nil,
      spec: McpSpec(json: spec), agents: agents, on: true)
    try await editServers { $0 + [entry] }
    if !secrets.isEmpty {
      do {
        keys = try await host.client.setMarketKeys(serverId: entry.id, values: secrets)
      } catch {
        show(
          String(localized: "\(name) is installed, but its keys weren't saved: \(error.localizedDescription)"),
          ok: false)
      }
    }
    added = AddedServer(server: entry, flow: flow, unchecked: unchecked)
    if flow == "device" {
      Task { await connect(nil, kept: entry, agents: agents) }
    } else if flow == nil, unchecked == nil, secrets.isEmpty || toast?.ok != false {
      ready(name, agents)
    }
  }

  /// Keeps a skill the computer already copied, such as one from a folder, for the agents chosen.
  @discardableResult
  func keepSkill(_ skill: MarketSkill, agents: MarketAgents) async -> Bool {
    var entry = skill
    entry.agents = agents
    entry.on = true
    do {
      let added = entry
      try await editSkills { $0.filter { $0.id != added.id } + [added] }
      ready(MarketText.title(entry.name), agents)
      return true
    } catch {
      show(String(localized: "Couldn't add the skill: \(error.localizedDescription)"), ok: false)
      return false
    }
  }
}
