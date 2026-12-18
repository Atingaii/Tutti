import Charts
import KettuKit
import SwiftUI

// Published: what the computer's Kettu account published to the Kettu Marketplace, the drafts
// that wait for the user, publishing a folder of the computer, and a listing's own page.

enum PublishLimits {
  static let name = 80
  static let line = 120
  static let about = 4000
  static let handle = /^[a-z0-9](?:[a-z0-9-]{0,30}[a-z0-9])?$/
}

extension MarketPublishEntry.Visibility {
  /// Who sees a listing of one's own, as the listing's page and Published's rows name it.
  var stateTitle: String {
    switch self {
    case .everyone: String(localized: "Published")
    case .onlyMe: String(localized: "Only me")
    case .unlisted: String(localized: "Unlisted")
    }
  }

  var hint: String {
    switch self {
    case .everyone:
      String(
        localized:
          "Public in the Marketplace. New submissions and updates go through review before going live.")
    case .onlyMe:
      String(
        localized:
          "Not listed. Installs on the computers signed in to your account, and counts against your cloud storage.")
    case .unlisted: String(localized: "Out of the Marketplace. People who have it keep it and its updates.")
    }
  }
}

extension MarketplaceModel {
  /// Only the computer's owner publishes from it, with its account.
  var canPublish: Bool { host.info.sharedBy == nil }

  /// A New session on the computer whose message asks the agent to publish.
  @MainActor func askToPublish(_ app: AppModel, prompt: String, folder: String?) {
    let project = folder.flatMap { folder in
      host.projects.filter { !$0.missing && (folder == $0.path || folder.hasPrefix($0.path + "/")) }
        .max { $0.path.count < $1.path.count }?.path
    }
    app.startNewSession(NewSessionTarget(hostId: host.id, projectPath: project, draft: prompt))
  }
}

/// Session titles in Published's lines: a link to the session while the computer lists it.
private enum SessionLinks {
  static let scheme = "kettu-session"
  /// Stands for the title in a sentence localized around it.
  static let marker = "\u{FFFC}"

  /// A localized sentence with the session's title where `marker` stands.
  @MainActor static func text(_ template: String, title: String, sessionId: String?, host: HostModel)
    -> AttributedString
  {
    var link = AttributedString(title)
    if let sessionId, host.summaries[sessionId] != nil, let url = URL(string: "\(scheme):\(sessionId)") {
      link.link = url
    }
    let parts = template.components(separatedBy: marker)
    return AttributedString(parts.first ?? "") + link + AttributedString(parts.dropFirst().joined())
  }

  /// Opens a session link, leaving every other link to the system.
  @MainActor static func action(_ app: AppModel, hostId: String) -> OpenURLAction {
    OpenURLAction { url in
      guard url.scheme == scheme else { return .systemAction }
      app.open(.session(SessionRef(hostId: hostId, sessionId: String(url.absoluteString.dropFirst(scheme.count + 1)))))
      return .handled
    }
  }
}

// MARK: The tab

/// Published's groups: who the account publishes as with its totals, what needs the user, and
/// every listing of the account's own.
struct PublishedSections: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?
  @Environment(AppModel.self) private var app

  private var host: HostModel { model.host }

  var body: some View {
    if !model.accountLoaded {
      FormLoadingRow().padding(.vertical, 40).formBareRow()
    } else if model.account == nil {
      signedOutGuide
    } else if let published = model.published {
      if published.account == nil {
        signedOutGuide
      } else {
        content(published)
      }
    } else if let error = model.publishedError {
      readFailed(error)
    } else {
      FormLoadingRow().padding(.vertical, 40).formBareRow()
    }
  }

  /// 未登录时保留 Published 空间入口并展示引导卡，清晰说明如何开启发布能力。
  private var signedOutGuide: some View {
    Section {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 10) {
          MarketTile(art: .glyph(.upload), size: .list)
          VStack(alignment: .leading, spacing: 2) {
            Text("Sign in to publish").font(.headline)
            Text("Sign in to Kettu on \(host.displayName) to publish and manage your listings.")
              .font(.subheadline).foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      .padding(.vertical, 4)
      TwoLineLabel(
        title: Text("Public or Only me"),
        note: Text("Public listings go through Tutti review before listing. Only me syncs across your computers."),
        icon: .globe)
      TwoLineLabel(
        title: Text("Plugins, Skills, MCP and Workflows"),
        note: Text("Publish folders containing plugin.json, SKILL.md, workflow.yaml, or server.json."),
        icon: .package)
      TwoLineLabel(
        title: Text("Track versions and review status"),
        note: Text("See Published, In review, Not approved, and Only me listings in one place."),
        icon: .shieldCheck)
      Button {
        Task { await model.loadAccount() }
      } label: {
        Label("Check sign-in status", image: .refresh)
      }
    }
  }

  @ViewBuilder private func content(_ published: MarketPublished) -> some View {
    if let note = accountNote(published) { MarketNote(text: Text(note)) }
    if !model.canPublish {
      MarketNote(text: Text("Only \(host.displayName)'s owner can publish from it."))
    }
    if let error = published.error ?? model.publishedError { readFailed(error) }
    let listings = published.mine?.listings ?? []
    if let mine = published.mine, listings.isEmpty, published.drafts.isEmpty {
      if let account = published.account { publisherCard(account, mine: mine) }
      empty
    } else {
      if let mine = published.mine, let account = published.account { publisherCard(account, mine: mine) }
      let drafts = published.drafts.filter { matches([$0.manifest.name, $0.manifest.slug, $0.manifest.description]) }
      let reviews = listings.filter { matches([$0.name, $0.slug, $0.description, "@\($0.handle)/\($0.slug)"]) }
        .flatMap { listing in
          listing.reviewVersions.map { (id: "\(listing.id)@\($0.version)", listing: listing, version: $0) }
        }
      if !drafts.isEmpty || !reviews.isEmpty {
        Section {
          ForEach(reviews, id: \.id) { review in
            ReviewRow(
              model: model, listing: review.listing, version: review.version,
              icon: published.icons?[review.listing.id] ?? review.listing.icon?.url)
          }
          ForEach(drafts) { draft in
            NeedRow(
              model: model, draft: draft, listing: listings.first { $0.id == draft.listingId }, sheet: $sheet)
          }
        } header: {
          CountedHeader(title: Text("Needs you"), count: drafts.count + reviews.count)
        }
      }
      if published.mine != nil { listed(listings, published: published) }
    }
  }

  private func matches(_ parts: [String?]) -> Bool {
    let query = model.query.trimmingCharacters(in: .whitespaces).lowercased()
    return query.isEmpty || parts.compactMap(\.self).contains { $0.lowercased().contains(query) }
  }

  /// When this iPhone is signed in to another account than the computer, the one used.
  private func accountNote(_ published: MarketPublished) -> String? {
    guard let hostEmail = published.account?.email, let phone = app.account.account?.profile.email,
      phone.caseInsensitiveCompare(hostEmail) != .orderedSame
    else { return nil }
    return String(localized: "Publishing uses \(host.displayName)'s Kettu account, \(hostEmail), not this iPhone's.")
  }

  private func readFailed(_ error: String) -> some View {
    Section {
      Text("Couldn't read what you published: \(error)").font(.subheadline).foregroundStyle(.secondary)
      Button("Try again") { Task { await model.loadPublished() } }
    }
  }

  // MARK: Publisher

  private func publisherCard(_ account: MarketAccount, mine: MarketMine) -> some View {
    let counted = mine.listings.filter { $0.visibility != .onlyMe }
    let installs = counted.reduce(0) { $0 + $1.installs.total }
    let week = counted.reduce(0) { $0 + $1.installs.week }
    let name = account.name?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? account.email
    return Section {
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          AccountAvatar(name: name, size: 36)
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: name).font(Typography.scaled(16.5, .semibold, relativeTo: .headline))
              .tracking(-0.165).foregroundStyle(Palette.ink).lineLimit(1)
            Group {
              if let publisher = mine.publisher {
                Text("\(Text(verbatim: "@\(publisher.handle)")) · Since \(since(publisher.since))").lineLimit(1)
              } else {
                Text("You choose your publisher name at your first publish")
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
            .font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          if model.canPublish, mine.publisher != nil {
            Button("Edit profile") { sheet = .profile(mine.publisher?.handle ?? "") }
              .marketAction()
          }
        }
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.top, 15)
        HStack(spacing: 0) {
          figure(UsageFormat.count(mine.listings.count), Text("Published"))
          figure(UsageFormat.count(installs), Text("Installs"))
          figure("+\(UsageFormat.count(week))", Text("Last 7 days"))
        }
        .padding(.top, 14)
      }
      .formRowInsets(EdgeInsets(top: 16, leading: 14, bottom: 15.5, trailing: 14))
    }
  }

  private func since(_ date: String) -> String {
    MarketDates.parse(date)?.formatted(.dateTime.month(.abbreviated).year()) ?? ""
  }

  /// One of the card's totals (`.pub-nums`).
  private func figure(_ value: String, _ label: Text) -> some View {
    VStack(spacing: 7) {
      Text(verbatim: value).font(Typography.scaled(20, .semibold, relativeTo: .title3)).tracking(-0.4)
        .monospacedDigit().foregroundStyle(Palette.ink)
      label.font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .combine)
  }

  // MARK: Listings

  @ViewBuilder private func listed(_ listings: [MineListing], published: MarketPublished) -> some View {
    let shown = listings.filter { matches([$0.name, $0.slug, $0.description, "@\($0.handle)/\($0.slug)"]) }
    Section {
      if shown.isEmpty {
        Text("Nothing you published matches “\(model.query)”.").font(.subheadline).foregroundStyle(.secondary)
      }
      ForEach(shown) { listing in
        NavigationLink {
          MineListingPage(model: model, listingId: listing.id)
        } label: {
          MineRow(
            listing: listing, refused: published.refused(listing.id) != nil,
            icon: published.icons?[listing.id] ?? listing.icon?.url)
        }
        .navigationLinkIndicatorVisibility(.hidden)
        .marketRowInsets(tight: true)
      }
    } header: {
      MarketCountHeader(title: Text("Published"), count: listings.count)
    } footer: {
      FormFootnoteMark {
        Text(
          "Agents publish with the Marketplace tools on Kettu’s built-in server, and every time waits for you in the session. \(Text("[See the tools](kettu-tab:installed)").foregroundStyle(Palette.primaryInk))"
        )
        .environment(
          \.openURL,
          OpenURLAction { url in
            guard url.scheme == "kettu-tab" else { return .systemAction }
            model.space = .installed
            model.installedFilter = .mcp
            return .handled
          })
      }
    }
  }

  private var empty: some View {
    Section {
      VStack(alignment: .leading, spacing: 8) {
        Text("Share what you made for agents").font(.headline)
        Text(
          "Ask an agent to publish a skill, a plugin or an MCP server. It checks the folder with Tutti's built-in tools, and nothing goes out until you confirm in the session."
        )
        .font(.subheadline).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.vertical, 4)
      if model.canPublish {
        Button {
          model.askToPublish(app, prompt: Self.askPrompt, folder: nil)
        } label: {
          Label("Start a session", image: .chat)
        }
        Button {
          sheet = .publishFolder
        } label: {
          Label("Publish a folder yourself", image: .folder)
        }
      }
      TwoLineLabel(
        title: Text("Everyone, or only you"),
        note: Text("Only you: on every computer signed in to your account, nowhere else."), icon: .globe)
      TwoLineLabel(
        title: Text("Checked before it's listed"),
        note: Text("Its manifest, secrets left in the files, and what it runs."), icon: .shieldCheck)
      TwoLineLabel(
        title: Text("Versions"),
        note: Text("Each new version goes to the people who have it, at their next update."), icon: .tag)
    }
  }

  static var askPrompt: String {
    String(
      localized:
        "Check the skill, plugin or MCP server in this project and publish it to the Tutti Marketplace.")
  }
}

extension String {
  fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// A listing in Published (`.mrow.tight`): 展示云端图标、类型与清晰状态（Published / In review / Not approved / Only me）。
private struct MineRow: View {
  let listing: MineListing
  let refused: Bool
  var icon: String?

  var body: some View {
    MarketRow(
      tile: MarketTile(
        art: .community(kind: listing.kind, slug: listing.slug, name: listing.name, icon: icon), size: .list),
      title: listing.name, tight: true, tags: [MarketKind.of(kind: listing.kind)]
    ) {
      HStack(spacing: 5) {
        statusBadge
        if let current = listing.current {
          Text(verbatim: "·").foregroundStyle(Palette.faint)
          Text(verbatim: current).monospacedDigit()
        }
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .tracking(-0.125)
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
    } trailing: {
      Group {
        if listing.visibility == .onlyMe {
          Text("Only me").font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.trailing).fixedSize()
        } else {
          VStack(alignment: .trailing, spacing: 1) {
            Text(verbatim: UsageFormat.count(listing.installs.total))
              .font(Typography.scaled(15, .medium, relativeTo: .subheadline)).monospacedDigit()
              .foregroundStyle(Palette.ink)
            Text("+\(listing.installs.week) this week").font(Typography.scaled(12, relativeTo: .caption))
              .monospacedDigit().foregroundStyle(Palette.ink3)
          }
          .fixedSize()
        }
      }
    }
    .opacity(listing.visibility == .unlisted ? 0.55 : 1)
  }

  /// 清晰区分 Published / In review (held) / Not approved / Only me / Unlisted / Taken down 状态。
  @ViewBuilder private var statusBadge: some View {
    if listing.takenDown != nil {
      HStack(spacing: 4) {
        Image(icon: .alert).font(Typography.icon(13))
        Text("Taken down")
      }
      .foregroundStyle(Palette.dangerStrong)
    } else if refused || listing.reviewVersions.first?.status == .refused {
      HStack(spacing: 4) {
        Circle().fill(Palette.dangerStrong).frame(width: 6, height: 6)
        Text("Not approved")
      }
      .foregroundStyle(Palette.dangerStrong)
    } else if listing.reviewVersions.first?.status == .held
      || (listing.current == nil && listing.versions.contains(where: { $0.status == .held }))
    {
      HStack(spacing: 4) {
        Circle().fill(Palette.warning).frame(width: 6, height: 6)
        Text("In review")
      }
      .foregroundStyle(Palette.warning)
    } else if listing.visibility == .onlyMe {
      HStack(spacing: 4) {
        Image(icon: .lock).font(Typography.icon(12))
        Text("Only me")
      }
      .foregroundStyle(Palette.ink3)
    } else if listing.visibility == .unlisted {
      HStack(spacing: 4) {
        Image(icon: .eyeOff).font(Typography.icon(12))
        Text("Unlisted")
      }
      .foregroundStyle(Palette.ink3)
    } else {
      HStack(spacing: 4) {
        Circle().fill(Palette.success).frame(width: 6, height: 6)
        Text("Published")
      }
      .foregroundStyle(Palette.success)
    }
  }
}

/// A version that waits for review or was not approved; its listing's page tells more of it.
private struct ReviewRow: View {
  let model: MarketplaceModel
  let listing: MineListing
  let version: MineVersion
  var icon: String?

  var body: some View {
    NavigationLink {
      MineListingPage(model: model, listingId: listing.id)
    } label: {
      HStack(alignment: .top, spacing: 12) {
        MarketTile(
          art: .community(kind: listing.kind, slug: listing.slug, name: listing.name, icon: icon), size: .list)
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(verbatim: "\(listing.name) \(version.version)")
              .font(Typography.scaled(15.5, .medium, relativeTo: .callout)).foregroundStyle(Palette.ink).lineLimit(1)
            ReviewPill(held: version.status == .held).fixedSize()
          }
          line.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink2).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 5)
          if let current = listing.current {
            Text("\(current) stays listed.").font(Typography.scaled(13.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3).padding(.top, 2)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
      }
    }
    .navigationLinkIndicatorVisibility(.hidden)
    .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
  }

  private var line: Text {
    if version.status == .held { return Text("\(version.version) is in review and isn't listed publicly yet.") }
    if let reason = version.refusal?.reason { return Text("\(version.version) wasn't approved: \(reason)") }
    return Text("\(version.version) wasn't approved.")
  }
}

/// A version's review state: In review (held) or Not approved.
private struct ReviewPill: View {
  let held: Bool

  var body: some View {
    if held {
      Pill(Text("In review"), tone: .warn)
    } else {
      Pill(Text("Not approved"), tone: .bad, icon: .alert)
    }
  }
}

/// A draft that waits: put off or left unanswered in a session, or a version the service refused.
private struct NeedRow: View {
  let model: MarketplaceModel
  let draft: PublishDraft
  let listing: MineListing?
  @Binding var sheet: MarketSheet?
  @Environment(AppModel.self) private var app
  @State private var busy = false
  @State private var confirming = false

  private var host: HostModel { model.host }

  var body: some View {
    let manifest = draft.manifest
    HStack(alignment: .top, spacing: 12) {
      MarketTile(art: .community(kind: manifest.kind, slug: manifest.slug), size: .list)
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
          Text(verbatim: "\(manifest.name) \(manifest.version)")
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout)).foregroundStyle(Palette.ink).lineLimit(1)
          Group {
            if draft.refused {
              Text("Failed the check").foregroundStyle(Palette.dangerStrong)
            } else {
              Text("Not published").foregroundStyle(Palette.warning)
            }
          }
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption)).lineLimit(1).fixedSize()
        }
        line.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink2).lineSpacing(2)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 5)
          .environment(\.openURL, SessionLinks.action(app, hostId: host.id))
        if model.canPublish {
          HStack(spacing: 8) {
            if draft.refused {
              Button("Check again") { sheet = .publishCheck(path: draft.path, draftId: draft.id) }
                .buttonStyle(.secondary(.small))
              Button("Withdraw \(manifest.version)", role: .destructive) { confirming = true }
                .buttonStyle(.danger(.small))
            } else {
              Button("Review and publish") { sheet = .publishCheck(path: draft.path, draftId: draft.id) }
                .buttonStyle(.primary(.small))
              Button("Discard") { discard() }.buttonStyle(.secondary(.small))
            }
            if busy { DotMatrix(phase: .chase, size: 14, tint: Palette.ink3) }
          }
          .disabled(busy)
          .padding(.top, 10)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
    .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
    .alert(Text("Withdraw \(manifest.version)?"), isPresented: $confirming) {
      Button("Cancel", role: .cancel) {}
      Button("Withdraw", role: .destructive) { discard() }
    } message: {
      if let current = listing?.current {
        Text("It isn't published, and \(current) stays listed.")
      }
    }
  }

  private var line: Text {
    let manifest = draft.manifest
    if draft.refused {
      let problem = draft.problems.first.map { problem in
        problem.path.map { "\($0): \(problem.message)" } ?? problem.message
      }
      let stays = listing?.current.map { String(localized: "\($0) stays listed.") }
      return Text(verbatim: [draft.error, problem, stays].compactMap(\.self).joined(separator: " "))
    }
    let agentId = manifest.agent ?? draft.agentId
    if agentId != nil, let title = draft.sessionTitle {
      let agent = host.harnessName(agentId)
      let template = String(localized: "\(agent) asked in \(SessionLinks.marker); it wasn't published.")
      return Text(SessionLinks.text(template, title: title, sessionId: draft.sessionId, host: host))
    }
    if agentId != nil {
      return Text("\(host.harnessName(agentId)) asked; it wasn't published.")
    }
    return Text("From \(InstalledList.homeShort(draft.path)); it wasn't published.")
  }

  private func discard() {
    busy = true
    Task {
      await model.discardDraft(draft)
      busy = false
    }
  }
}

/// The toolbar's Publish: ask an agent in a New session on the computer, or check a folder of it.
struct PublishMenu: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?
  @Environment(AppModel.self) private var app

  var body: some View {
    Menu {
      Button {
        model.askToPublish(app, prompt: PublishedSections.askPrompt, folder: nil)
      } label: {
        Label {
          Text("Ask an agent")
          Text("Start a session that publishes a folder")
        } icon: {
          Image(icon: .chat)
        }
      }
      Button {
        sheet = .publishFolder
      } label: {
        Label {
          Text("From a folder…")
          Text("Tutti checks it and asks you to confirm")
        } icon: {
          Image(icon: .folder)
        }
      }
    } label: {
      Text("Publish")
    }
    .disabled(!model.host.state.isConnected || !model.canPublish || model.account == nil)
  }
}

// MARK: Publishing a folder

/// 电脑端文件夹选择器：自动识别 `plugin.json`、`SKILL.md`、`workflow.yaml` 与 `server.json` 清单。
struct PublishFolderSheet: View {
  let model: MarketplaceModel

  var body: some View {
    HostFolderBrowser(
      host: model.host, action: "Check", verb: "Checks",
      note: Text("Kettu checks the folder on \(model.host.displayName). Nothing is uploaded until you confirm."),
      mark: { listing in
        let names = Set(listing.entries.map(\.name))
        if names.contains("plugin.json") { return "Plugin" }
        if names.contains("SKILL.md") { return "Skill" }
        if names.contains("workflow.yaml") { return "Workflow" }
        if names.contains("server.json") { return "MCP server" }
        return nil
      },
      next: { path, close in
        AnyView(PublishCheckPage(model: model, path: path, draftId: nil, close: close))
      },
      choose: { _ in })
  }
}

/// A checked folder, or a draft to review, confirmed on the same card a session shows.
struct PublishCheckSheet: View {
  let model: MarketplaceModel
  let path: String
  let draftId: String?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      PublishCheckPage(model: model, path: path, draftId: draftId) { dismiss() }
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close", image: .close) { dismiss() }
          }
        }
    }
  }
}

/// The problems a refusal names, in its message.
private struct PublishRefusal: LocalizedError {
  let message: String
  let problems: [MarketPublishEntry.Problem]

  var errorDescription: String? {
    ([message] + problems.map { problem in problem.path.map { "\($0): \(problem.message)" } ?? problem.message })
      .joined(separator: "\n")
  }
}

private struct PublishCheckPage: View {
  let model: MarketplaceModel
  let path: String
  let draftId: String?
  let close: () -> Void
  @State private var plan: PublishPlan?
  @State private var failure: String?
  @State private var attempt = 0

  private var host: HostModel { model.host }

  /// The agent that asked for a draft under review; a folder just checked has none.
  private var draftAgent: String? {
    guard let draftId, let agentId = model.published?.drafts.first(where: { $0.id == draftId })?.agentId else {
      return nil
    }
    return host.agentName(agentId)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if let plan {
          if let ask = plan.ask, plan.problems.isEmpty {
            Label {
              Text(
                "Checked \(Text(verbatim: InstalledList.homeShort(path)).font(Typography.mono(14, relativeTo: .subheadline))) on \(host.displayName)"
              )
            } icon: {
              Image(icon: .checkCircle).foregroundStyle(Palette.ok)
            }
            .font(.subheadline).foregroundStyle(.secondary)
            PublishCard(
              entry: ask, host: host, agentName: draftAgent,
              publisherHandle: model.published?.mine?.publisher?.handle,
              laterTitle: draftId == nil ? String(localized: "Cancel") : nil
            ) { decision, visibility, notes, handle in
              if decision == .later {
                close()
                return
              }
              do {
                try await model.publishFolder(
                  path, draftId: draftId, visibility: visibility, notes: notes, handle: handle, name: ask.item.name,
                  version: ask.version)
                close()
              } catch let error as HostRequestError where !error.problems.isEmpty {
                throw PublishRefusal(message: error.localizedDescription, problems: error.problems)
              }
            }
          } else {
            problems(plan)
          }
        } else if let failure {
          Label {
            VStack(alignment: .leading, spacing: 4) {
              Text("Couldn't publish: \(failure)").fixedSize(horizontal: false, vertical: true)
              Button("Check again") { attempt += 1 }.font(.subheadline.weight(.medium))
            }
          } icon: {
            Image(icon: .alert).foregroundStyle(Palette.warning)
          }
        } else {
          VStack(spacing: 10) {
            DotMatrix(phase: .chase, size: 22, tint: Palette.ink3)
            Text("Checking \(InstalledList.homeShort(path))…").font(.subheadline).foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity)
          .padding(.top, 60)
        }
      }
      .padding(16)
    }
    .background(Palette.desk)
    .navigationTitle(draftId == nil ? Text("Publish from a folder") : Text("Review and publish"))
    .navigationBarTitleDisplayMode(.inline)
    .task(id: attempt) {
      plan = nil
      failure = nil
      do {
        plan = try await host.client.checkFolder(path, draftId: draftId)
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  @ViewBuilder private func problems(_ plan: PublishPlan) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      if plan.ask == nil {
        Text("Nothing to publish here").font(.headline)
        Text(
          "Tutti publishes a folder with a plugin.json, a SKILL.md, a workflow.yaml, or a server.json."
        )
        .font(.subheadline).foregroundStyle(.secondary)
      } else {
        Text("Fix these first, then check again:").font(.headline)
      }
      ForEach(Array(plan.problems.enumerated()), id: \.offset) { _, problem in
        VStack(alignment: .leading, spacing: 2) {
          if let path = problem.path {
            Text(verbatim: path).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(.secondary)
          }
          Text(verbatim: problem.message).font(.subheadline)
        }
      }
      Button("Check again") { attempt += 1 }
        .buttonStyle(.primary(.small))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .kitCard()
  }
}

// MARK: Sheets

/// The publisher name that goes on everything the account publishes.
struct ProfileSheet: View {
  let model: MarketplaceModel
  let current: String
  @State private var handle = ""
  @State private var busy = false
  @State private var failure: String?
  @Environment(\.dismiss) private var dismiss

  private var valid: Bool {
    (try? PublishLimits.handle.wholeMatch(in: handle.trimmingCharacters(in: .whitespaces))) != nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(
        title: String(localized: "Edit your publisher profile"),
        note: String(
          localized: "Your publisher name shows on everything you publish. What people installed keeps working."))
      MarketSheetCard {
        HStack(spacing: 2) {
          Text(verbatim: "@").foregroundStyle(.tertiary)
          TextField("name", text: $handle)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: handle) { _, next in
              if next.lowercased() != next { handle = next.lowercased() }
              failure = nil
            }
        }
        .font(Typography.mono(15, relativeTo: .body))
        .frame(minHeight: 46)
      }
      Text(
        failure
          ?? String(
            localized:
              "1 to 32 lowercase letters, digits and hyphens, starting and ending with a letter or digit.")
      )
      .font(.footnote).foregroundStyle(failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Palette.dangerStrong))
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 8)
      SheetButton(title: Text("Save"), busy: busy) {
        busy = true
        Task {
          defer { busy = false }
          do {
            try await model.setPublisher(handle.trimmingCharacters(in: .whitespaces))
            dismiss()
          } catch {
            failure = error.localizedDescription
          }
        }
      }
      .disabled(!valid || handle == current)
    }
    .onAppear { handle = current }
  }
}

/// A listing's details as people see them; its files change only with a new version.
struct EditListingSheet: View {
  let model: MarketplaceModel
  let listing: MineListing
  @State private var name = ""
  @State private var line = ""
  @State private var about = ""
  @State private var visibility = MarketPublishEntry.Visibility.everyone
  @State private var busy = false
  @State private var failure: String?
  @Environment(\.dismiss) private var dismiss

  private var nameOk: Bool {
    let value = name.trimmingCharacters(in: .whitespaces)
    return !value.isEmpty && value.count <= PublishLimits.name && !value.contains("\n")
  }

  private var lineOk: Bool {
    let value = line.trimmingCharacters(in: .whitespaces)
    return !value.isEmpty && value.count <= PublishLimits.line && !value.contains("\n")
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Name", text: $name)
        } header: {
          Text("Name")
        } footer: {
          FormFootnoteMark {
            if !nameOk {
              Text("One line of at most \(PublishLimits.name) characters.").foregroundStyle(Palette.dangerStrong)
            }
          }
        }
        Section {
          TextField("One line", text: $line, axis: .vertical).lineLimit(1...3)
        } header: {
          Text("One line")
        } footer: {
          FormFootnoteMark {
            if !lineOk {
              Text("One line of at most \(PublishLimits.line) characters.").foregroundStyle(Palette.dangerStrong)
            }
          }
        }
        Section {
          TextField("About", text: $about, axis: .vertical).lineLimit(4...12)
        } header: {
          Text("About")
        } footer: {
          FormFootnoteMark {
            Text("Shown on its page. Leave it empty to show none.")
          }
        }
        Section {
          Segmented(selection: $visibility, options: [.everyone, .onlyMe, .unlisted]) { Text($0.title) }
            .disabled(listing.takenDown != nil)
        } header: {
          Text("Visible to")
        } footer: {
          FormFootnoteMark {
            Text(visibility.hint)
          }
        }
        if let failure {
          Text(verbatim: failure).foregroundStyle(Palette.dangerStrong)
        }
      }
      .formPage(Text("Edit \(listing.name)"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", image: .close) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          if busy {
            DotMatrix(phase: .chase, size: 16, tint: Palette.ink3)
          } else {
            Button("Save", image: .check, action: save)
              .disabled(!nameOk || !lineOk || change.isEmpty)
          }
        }
      }
    }
    .onAppear {
      name = listing.name
      line = listing.description
      about = listing.about ?? ""
      visibility = listing.visibility
    }
  }

  private var change: ListingChange {
    let name = name.trimmingCharacters(in: .whitespaces)
    let line = line.trimmingCharacters(in: .whitespaces)
    let about = about.trimmingCharacters(in: .whitespacesAndNewlines)
    return ListingChange(
      name: name == listing.name ? nil : name, description: line == listing.description ? nil : line,
      about: about == (listing.about ?? "") ? nil : about,
      visibility: visibility == listing.visibility ? nil : visibility)
  }

  private func save() {
    busy = true
    failure = nil
    Task {
      defer { busy = false }
      do {
        try await model.updateListing(listing, change)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// What a version uploaded, as installs download it.
struct VersionFilesSheet: View {
  let model: MarketplaceModel
  let listing: MineListing
  let version: String
  @State private var read: MarketVersionFiles?
  @State private var failure: String?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        if let read {
          if read.files.isEmpty {
            Text("This version uploaded no files: it points to its server.").foregroundStyle(.secondary)
          } else {
            Section {
              ForEach(read.files, id: \.path) { file in
                LabeledContent {
                  Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                    .monospacedDigit()
                } label: {
                  Text(verbatim: file.path).font(Typography.mono(13.5, relativeTo: .footnote)).lineLimit(2)
                    .truncationMode(.middle)
                }
              }
            } footer: {
              FormFootnoteMark {
                Text("What this version uploaded, as installs download it.")
              }
            }
          }
        } else if let failure {
          Text(verbatim: failure).foregroundStyle(.secondary)
        } else {
          FormLoadingRow()
        }
      }
      .formPage(Text("Files of \(listing.name) \(version)"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", image: .close) { dismiss() }
        }
      }
    }
    .task {
      do {
        read = try await model.host.client.versionFiles(listing.id, version: version)
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

// MARK: One's own listing

/// A listing of one's own: its state, New version, installs by day with the days versions came
/// out, its versions with the checks on the current one, and what can be done with it.
struct MineListingPage: View {
  let model: MarketplaceModel
  let listingId: String
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var sheet: MarketSheet?
  @State private var unlisting = false
  @State private var deleting = false
  @State private var withdrawing: String?
  @State private var preview = false

  private var host: HostModel { model.host }

  var body: some View {
    let published = model.published
    Group {
      if let listing = published?.mine?.listings.first(where: { $0.id == listingId }), let published {
        page(listing, published: published)
      } else if published != nil {
        ContentUnavailableView(
          "This isn't one of yours", image: .folderSearch, description: Text("It may have been deleted."))
      } else {
        DotMatrix(phase: .chase, size: 22, tint: Palette.ink3)
      }
    }
    .sheet(item: $sheet) { MarketSheetView(model: model, sheet: $0) }
    .overlay(alignment: .bottom) {
      if let toast = model.toast, sheet == nil {
        MarketToastView(toast: toast) { model.toast = nil }
          .padding(.bottom, 8)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .id(toast.id)
      }
    }
    .animation(.snappy, value: model.toast)
    .navigationDestination(isPresented: $preview) {
      CommunityItemPage(model: model, listingId: listingId, name: "", preview: true)
    }
    .environment(\.openURL, SessionLinks.action(app, hostId: host.id))
  }

  private func page(_ listing: MineListing, published: MarketPublished) -> some View {
    let counted = listing.visibility != .onlyMe
    let current = listing.versions.first { $0.version == listing.current }
    let origin = published.origins[listing.id]
    return Form {
      MarketHeadCard(
        art: .community(
          kind: listing.kind, slug: listing.slug, name: listing.name,
          icon: published.icons?[listing.id] ?? listing.icon?.url),
        title: listing.name,
        kind: MarketKind.of(kind: listing.kind),
        line: listing.takenDown == nil ? listing.description : nil
      ) {
        HStack(spacing: 5) {
          MarketByLine(parts: [Text(verbatim: "@\(listing.handle)"), Text("you"), Text("Community")])
            .layoutPriority(1)
          state(listing)
        }
      } facts: {
        MarketFactGrid(columns: 3, facts: facts(listing, current: current))
      }
      if let taken = listing.takenDown {
        Section {
          Banner(tone: .bad, icon: .alert) {
            Text(
              "Kettu took it down: \(taken.reason) It's out of the Marketplace and takes no new versions; you can still change it, withdraw a version or delete it."
            )
          }
          .formBareRow()
        }
      }
      if counted {
        Section {
          InstallsChart(listing: listing)
            .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 10, trailing: 14))
        } header: {
          CountedHeader(title: Text("Installs, last 30 days"), count: InstallsChart.total(listing))
        } footer: {
          FormFootnoteMark {
            Text("Installs are only a number; Tutti doesn’t tell you who installed it.")
          }
        }
      }
      Section {
        ForEach(listing.versions, id: \.version) { version in
          versionRow(version, listing: listing, origin: origin)
        }
      } header: {
        CountedHeader(title: Text("Versions"), count: listing.versions.count)
      }
      if let current, !current.checks.isEmpty || current.files > 0 {
        Section("Checks on \(current.version)") {
          checks(current, listing: listing)
        }
      }
      Section {
        if let origin {
          LabeledContent {
            Text(verbatim: InstalledList.homeShort(origin.path)).font(Typography.mono(13.5, relativeTo: .footnote))
              .lineLimit(1).truncationMode(.head)
          } label: {
            Label("Folder", image: .folder)
          }
        }
        LabeledContent {
          HStack(spacing: 4) {
            ForEach(worksWith(listing), id: \.self) { AgentMark($0, size: 15) }
          }
        } label: {
          Label(listing.kind == "workflow" ? "Steps run by" : "Works with", image: .users)
        }
      }
    }
    .deskForm()
    .contentMargins(.top, -16, for: .scrollContent)
    .navigationTitle(Text(verbatim: ""))
    .navigationBarTitleDisplayMode(.inline)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      MarketBar {
        if listing.takenDown == nil, model.canPublish {
          Menu {
            newVersionItems(listing, origin: origin)
          } label: {
            Text("New version…").frame(maxWidth: .infinity)
          }
          .menuOrder(.fixed)
          .buttonStyle(.primary(.large, fill: true))
        } else {
          Spacer()
        }
        MarketBarMore { more(listing) }
          .accessibilityLabel(Text("More for \(listing.name)"))
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .alert(Text("Unlist \(listing.name)?"), isPresented: $unlisting) {
      Button("Cancel", role: .cancel) {}
      Button("Unlist", role: .destructive) {
        Task { try? await model.updateListing(listing, ListingChange(visibility: .unlisted)) }
      }
    } message: {
      Text(unlistBody(listing.installs.total))
    }
    .alert(Text("Delete \(listing.name)?"), isPresented: $deleting) {
      Button("Cancel", role: .cancel) {}
      Button("Delete", role: .destructive) {
        Task {
          do {
            try await model.deleteListing(listing)
            dismiss()
          } catch {
            model.show(error.localizedDescription, ok: false)
          }
        }
      }
    } message: {
      Text(
        "It leaves the Marketplace for good and can't be downloaded again; its files are deleted. Everyone who installed it keeps their copy."
      )
    }
    .alert(
      Text("Withdraw \(withdrawing ?? "")?"),
      isPresented: Binding(get: { withdrawing != nil }, set: { if !$0 { withdrawing = nil } })
    ) {
      Button("Cancel", role: .cancel) {}
      Button("Withdraw", role: .destructive) {
        guard let version = withdrawing else { return }
        Task {
          do {
            try await model.withdrawVersion(listing, version)
          } catch {
            model.show(error.localizedDescription, ok: false)
          }
        }
      }
    } message: {
      Text("Its files are deleted, and people who have it move to \(listing.current ?? "") at their next update.")
    }
  }

  /// Installs, the current version and who sees it (`.kv2.three`).
  private func facts(_ listing: MineListing, current: MineVersion?) -> [MarketFactGrid.Fact] {
    let installs: some View = Group {
      if listing.visibility == .onlyMe {
        Text("Your computers")
      } else {
        HStack(spacing: 5) {
          Text(verbatim: UsageFormat.count(listing.installs.total)).monospacedDigit()
          Text("+\(listing.installs.week) this week").font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        }
      }
    }
    let version: some View = HStack(spacing: 5) {
      Text(verbatim: listing.current ?? "–").monospacedDigit()
      if let day = current.flatMap({ day($0.publishedAt) }) {
        Text(verbatim: day).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
      }
    }
    let visible: some View = HStack(spacing: 5) {
      if listing.takenDown != nil {
        Text("Taken down").foregroundStyle(Palette.dangerStrong)
      } else {
        Image(icon: listing.visibility.symbol).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
        Text(listing.visibility.title)
      }
    }
    return [
      MarketFactGrid.Fact(name: Text("Installs"), value: AnyView(installs)),
      MarketFactGrid.Fact(name: Text("Version"), value: AnyView(version)),
      MarketFactGrid.Fact(name: Text("Visible to"), value: AnyView(visible)),
    ]
  }

  private func unlistBody(_ count: Int) -> String {
    switch count {
    case 0: String(localized: "It leaves the Marketplace and gets no new installs. Nobody has installed it yet.")
    case 1:
      String(
        localized:
          "It leaves the Marketplace and gets no new installs. The person who has it keeps it and its updates.")
    default:
      String(
        localized:
          "It leaves the Marketplace and gets no new installs. The \(count) people who have it keep it and its updates."
      )
    }
  }

  private func state(_ listing: MineListing) -> some View {
    let (title, tone): (String, Tone) =
      if listing.takenDown != nil {
        (String(localized: "Taken down"), .bad)
      } else if listing.current == nil, listing.versions.contains(where: { $0.status == .held }) {
        (String(localized: "In review"), .warn)
      } else if listing.current == nil, listing.versions.contains(where: { $0.status == .refused }) {
        (String(localized: "Not approved"), .bad)
      } else {
        switch listing.visibility {
        case .everyone: (listing.visibility.stateTitle, .ok)
        case .onlyMe: (listing.visibility.stateTitle, .blue)
        case .unlisted: (listing.visibility.stateTitle, .neutral)
        }
      }
    return Pill(Text(title), tone: tone)
  }

  private func day(_ date: String) -> String? {
    MarketDates.parse(date)?.formatted(.dateTime.month(.abbreviated).day())
  }

  private func worksWith(_ listing: MineListing) -> [String] {
    if listing.kind == "workflow" { return ["claude-code", "codex"] }
    if let harness = listing.harness { return [harness] }
    return ["claude-code", "codex", "opencode", "pi"]
  }

  @ViewBuilder private func newVersionItems(_ listing: MineListing, origin: PublishOrigin?) -> some View {
    Button {
      let prompt =
        origin.map {
          String(
            localized:
              "Publish a new version of \(listing.name) from \(InstalledList.homeShort($0.path)) to the Kettu Marketplace, with short notes on what changed."
          )
        }
        ?? String(
          localized:
            "Publish a new version of \(listing.name) to the Kettu Marketplace, with short notes on what changed.")
      model.askToPublish(app, prompt: prompt, folder: origin?.path)
    } label: {
      Label {
        Text("Ask an agent")
        Text("Start a session that publishes a folder")
      } icon: {
        Image(icon: .chat)
      }
    }
    if let origin {
      Button {
        sheet = .publishFlow(path: origin.path, draftId: nil)
      } label: {
        Label {
          Text("From \(InstalledList.homeShort(origin.path))")
          Text("The folder it was last published from")
        } icon: {
          Image(icon: .folder)
        }
      }
    }
    Button {
      sheet = .publishFlow(path: nil, draftId: nil)
    } label: {
      Label {
        Text("From a folder…")
        Text("Tutti checks it and asks you to confirm")
      } icon: {
        Image(icon: .folderAdd)
      }
    }
  }

  @ViewBuilder private func more(_ listing: MineListing) -> some View {
    if model.canPublish {
      Button {
        sheet = .editListing(listing)
      } label: {
        Label("Edit details…", image: .edit)
      }
    }
    Button {
      preview = true
    } label: {
      Label("View as others", image: .eye)
    }
    .disabled(listing.visibility == .onlyMe || listing.takenDown != nil)
    if model.canPublish {
      Divider()
      if listing.visibility == .unlisted {
        Button {
          Task { await model.relist(listing) }
        } label: {
          Label("List again", image: .undo)
        }
        .disabled(listing.takenDown != nil)
      } else if listing.visibility == .everyone, listing.takenDown == nil {
        Button {
          unlisting = true
        } label: {
          Label("Unlist…", image: .eyeOff)
        }
      }
      Button(role: .destructive) {
        deleting = true
      } label: {
        Label("Delete…", image: .trash)
      }
      .destructiveMenuIcon()
    }
  }

  /// A version (`.vrow`): its number, Current, the day; its notes; who published it. A tap opens
  /// what can be done with it.
  private func versionRow(_ version: MineVersion, listing: MineListing, origin: PublishOrigin?) -> some View {
    let isCurrent = version.version == listing.current
    let sessionId = origin?.sessions[version.version]
    return Menu {
      if version.status == .refused, model.canPublish {
        Button {
          let reason = version.refusal?.reason ?? String(localized: "it wasn't approved")
          let prompt = String(
            localized:
              "Fix the review feedback for \(listing.name) \(version.version) (\(reason)) and publish an updated version to the Kettu Marketplace."
          )
          model.askToPublish(app, prompt: prompt, folder: origin?.path)
        } label: {
          Label("Fix in a session", image: .chat)
        }
      }
      Button {
        sheet = .files(listing, version.version)
      } label: {
        Label("View files", image: .copy)
      }
      if let sessionId, host.summaries[sessionId] != nil {
        Button {
          app.open(.session(SessionRef(hostId: host.id, sessionId: sessionId)))
        } label: {
          Label("Open the session", image: .chat)
        }
      }
      if !isCurrent, version.live, model.canPublish {
        Button(role: .destructive) {
          withdrawing = version.version
        } label: {
          Label("Withdraw \(version.version)…", image: .undo)
        }
        .destructiveMenuIcon()
      }
    } label: {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 7) {
          Text(verbatim: version.version).font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .monospacedDigit().foregroundStyle(Palette.ink)
          if isCurrent { Pill(Text("Current"), tone: .ok) }
          if version.status == .held || version.status == .refused {
            ReviewPill(held: version.status == .held)
          }
          if version.status == .withdrawn { Pill(Text("Withdrawn")) }
          Spacer(minLength: 4)
          if let day = day(version.publishedAt) {
            Text(verbatim: day).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
          }
        }
        if version.status == .held {
          Text("Not listed until it's been reviewed.").font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3).padding(.top, 3)
        }
        if version.status == .refused, let refusal = version.refusal {
          Text(verbatim: refusal.reason).font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.dangerStrong).fixedSize(horizontal: false, vertical: true).padding(.top, 3)
        }
        Text(version.notes.isEmpty ? String(localized: "No notes") : version.notes)
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(version.notes.isEmpty ? Palette.ink3 : Palette.ink2)
          .lineSpacing(2)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 3)
        byLine(version, sessionId: sessionId, origin: origin, latest: listing.versions.first?.version)
          .padding(.top, 4)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
      .opacity(version.status == .withdrawn || version.status == .unknown ? 0.55 : 1)
    }
    .menuOrder(.fixed)
    .tint(Palette.ink)
    .buttonStyle(.plain)
    .formRowInsets(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14))
    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    .accessibilityHint(Text("Shows what you can do with \(version.version)"))
  }

  /// Who published a version (`.vrow-3`): the agent's mark and its session, or the folder.
  private func byLine(_ version: MineVersion, sessionId: String?, origin: PublishOrigin?, latest: String?)
    -> some View
  {
    HStack(spacing: 5) {
      if let agent = version.agent {
        AgentMark(agent, size: 13)
      } else {
        Image(icon: .folder).font(Typography.icon(13))
      }
      if version.agent != nil || version.session != nil {
        by(version, sessionId: sessionId).lineLimit(1)
      } else if let origin, version.version == latest {
        // The folder is known only for the last publish.
        Text(
          "From a folder, \(Text(verbatim: InstalledList.homeShort(origin.path)).font(Typography.mono(12, relativeTo: .caption)))"
        )
        .lineLimit(1).truncationMode(.middle)
      } else {
        Text("From a folder")
      }
    }
    .font(Typography.scaled(12.5, relativeTo: .caption))
    .foregroundStyle(Palette.ink3)
  }

  private func by(_ version: MineVersion, sessionId: String?) -> Text {
    let agent = version.agent.map { host.harnessName($0) }
    switch (agent, version.session) {
    case (let agent?, let session?):
      let template = String(localized: "\(agent) in \(SessionLinks.marker)")
      return Text(SessionLinks.text(template, title: session, sessionId: sessionId, host: host))
    case (let agent?, nil): return Text("Published by \(agent)")
    case (nil, let session?):
      let template = String(localized: "Published in \(SessionLinks.marker)")
      return Text(SessionLinks.text(template, title: session, sessionId: sessionId, host: host))
    default: return Text("Published by you")
    }
  }

  private func checks(_ version: MineVersion, listing: MineListing) -> some View {
    var rows: [(String, Bool)] = version.checks.map { check in
      let skipped = check.result == "skipped"
      let title: String =
        switch check.check {
        case "paths": String(localized: "File paths")
        case "skill": check.target ?? "SKILL.md"
        case "plugin": "plugin.json"
        case "secrets": String(localized: "No secrets")
        case "package": check.target ?? String(localized: "Package")
        case "remote": check.target ?? String(localized: "Remote")
        default: check.target ?? check.check
        }
      return (skipped ? String(localized: "\(title) · skipped: \(check.note ?? "")") : title, skipped)
    }
    if version.files > 0 {
      rows.append(
        (
          String(
            localized:
              "\(version.files) files, \(ByteCountFormatter.string(fromByteCount: Int64(version.bytes), countStyle: .file))"
          ), false
        ))
    }
    return LazyVGrid(
      columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 8
    ) {
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        HStack(alignment: .firstTextBaseline, spacing: 5) {
          Image(icon: row.1 ? .minusCircle : .check)
            .font(.caption.weight(.bold))
            .foregroundStyle(row.1 ? AnyShapeStyle(.secondary) : AnyShapeStyle(Palette.ok))
          Text(verbatim: row.0).font(.subheadline).lineLimit(2)
        }
      }
    }
    .padding(.vertical, 4)
  }
}

/// Installs each day over the last 30 (`.card.bars`): a bar a day, an empty day a short track,
/// the days versions came out marked with a dashed line; a tap on a bar says its day and count.
private struct InstallsChart: View {
  let listing: MineListing
  @State private var selected: Int?

  private static let length = 30
  private static let dayLength: Double = 86_400

  private static func days(_ listing: MineListing) -> [Int] {
    let read = listing.installs.days.suffix(length)
    return Array(repeating: 0, count: length - read.count) + read
  }

  /// Installs over the 30 days, for the group's count.
  static func total(_ listing: MineListing) -> Int { days(listing).reduce(0) { $0 + max($1, 0) } }

  private static func utcDay(_ date: Date) -> Int { Int((date.timeIntervalSince1970 / dayLength).rounded(.down)) }

  /// Each day a version came out on, by its place in the 30, the highest version of a day winning.
  private var releases: [(index: Int, version: String)] {
    let today = Self.utcDay(.now)
    var marks: [Int: String] = [:]
    for version in listing.versions.reversed() {
      // A version held or not approved was not published.
      guard version.status == .live || version.status == .withdrawn,
        let at = MarketDates.parse(version.publishedAt)
      else { continue }
      let index = Self.length - 1 - (today - Self.utcDay(at))
      if index >= 0 && index < Self.length { marks[index] = version.version }
    }
    return marks.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
  }

  private func date(_ index: Int) -> Date {
    Date(timeIntervalSince1970: Double(Self.utcDay(.now) - (Self.length - 1 - index)) * Self.dayLength)
  }

  var body: some View {
    let days = Self.days(listing)
    let top = max(days.max() ?? 0, 1)
    VStack(spacing: 6) {
      Chart {
        ForEach(Array(days.enumerated()), id: \.offset) { index, count in
          // An empty day is a 2-point track; a day with installs reaches 3/4 of the plot at the most.
          BarMark(
            x: .value("Day", index),
            yStart: .value("From", 0),
            yEnd: .value("Installs", count > 0 ? Double(count) / Double(top) : 0.027),
            width: .fixed(7)
          )
          .foregroundStyle(
            count == 0
              ? Palette.ringTrack
              : Palette.series[0].opacity(selected == nil || selected == index ? 1 : 0.4)
          )
          .cornerRadius(2)
        }
        ForEach(releases, id: \.index) { mark in
          RuleMark(x: .value("Day", mark.index), yStart: .value("From", 0), yEnd: .value("To", 1.15))
            .foregroundStyle(Palette.lineStrong)
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
            .annotation(position: .top, spacing: 1) {
              Text(verbatim: mark.version).font(Typography.mono(10.5, relativeTo: .caption2))
                .foregroundStyle(Palette.ink3)
            }
        }
      }
      .chartXScale(domain: -0.5...(Double(Self.length) - 0.5))
      .chartYScale(domain: 0...1.3)
      .chartXAxis(.hidden)
      .chartYAxis(.hidden)
      .chartPlotStyle { $0.padding(.zero) }
      // A tap keeps its day selected; the default selection lasts only while the finger is down.
      .chartGesture { proxy in
        SpatialTapGesture().onEnded { tap in
          guard let x = proxy.value(atX: tap.location.x, as: Double.self) else { return }
          let index = min(max(Int(x.rounded()), 0), Self.length - 1)
          selected = selected == index ? nil : index
        }
      }
      .frame(height: 96)
      .accessibilityLabel(Text("Installs each day over the last 30 days"))
      HStack {
        Text(date(0).formatted(.dateTime.month(.abbreviated).day()))
        Spacer()
        if let selected, days.indices.contains(selected) {
          Text("\(date(selected).formatted(.dateTime.month(.abbreviated).day())) · \(days[selected]) installs")
            .foregroundStyle(Palette.ink2).monospacedDigit()
          Spacer()
        }
        Text("Today")
      }
      .font(Typography.scaled(11.5, relativeTo: .caption2)).foregroundStyle(Palette.faint)
    }
  }
}
