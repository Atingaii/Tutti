import KettuKit
import SwiftUI

/// Standalone `Your page` pushed from the top-right avatar button in Marketplace:
/// centered profile header, 3-column stats card, `Needs you` with `Fix in a session`,
/// `Your listings` with `+ Publish`, and clear signed-out empty guide.
struct MarketYouPage: View {
  let model: MarketplaceModel
  @Environment(AppModel.self) private var app
  @State private var sheet: MarketSheet?
  @State private var openPublicProfile = false

  private var host: HostModel { model.host }

  private var publisherHandle: String? {
    model.published?.mine?.publisher?.handle
  }

  private var displayName: String {
    let raw = model.account?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let raw, !raw.isEmpty { return raw }
    return model.account?.email ?? String(localized: "Your account")
  }

  var body: some View {
    Form {
      if !model.accountLoaded {
        if let error = model.accountError {
          accountReadFailed(error)
        } else {
          Section {
            FormLoadingRow().padding(.vertical, 40).formBareRow()
          }
        }
      } else if model.account == nil || model.published?.account == nil {
        if let error = model.accountError { accountReadFailed(error) }
        signedOutBody
      } else if let published = model.published {
        if let error = model.accountError { accountReadFailed(error) }
        signedInBody(published)
      } else if let error = model.accountError {
        accountReadFailed(error)
      } else if let error = model.publishedError {
        Section {
          Text("Couldn't read your page: \(error)")
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink2)
          Button("Try again") { Task { await model.loadPublished() } }
        }
      } else {
        Section {
          FormLoadingRow().padding(.vertical, 40).formBareRow()
        }
      }
    }
    .deskForm()
    .contentMargins(.top, -10, for: .scrollContent)
    .kettuNavigationTitle(Text("Your page"), ground: Palette.desk)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let handle = publisherHandle, let url = URL(string: "https://kettu.sh/marketplace/@\(handle)") {
        ToolbarItem(placement: .topBarTrailing) {
          ShareLink(item: url) { Image(icon: .share) }
            .accessibilityLabel(Text("Share your page"))
        }
      }
    }
    .navigationDestination(isPresented: $openPublicProfile) {
      if let handle = publisherHandle {
        MarketPublicPublisherPage(
          model: model,
          handle: handle,
          displayName: displayName,
          verified: false,
          since: model.published?.mine?.publisher?.since)
      }
    }
    .marketSheets(model, $sheet)
    .marketToasts(quiet: sheet != nil)
    .refreshable { await model.loadAccount() }
    .task(id: host.state.isConnected) {
      guard host.state.isConnected, !model.accountLoaded || model.accountError != nil else { return }
      await model.loadAccount(refresh: false)
    }
  }

  private func accountReadFailed(_ error: String) -> some View {
    Section {
      Text("Couldn't check sign-in status: \(error)")
        .font(Typography.scaled(14, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
      Button("Try again") { Task { await model.loadAccount() } }
    }
  }

  // MARK: Signed-out guide

  @ViewBuilder private var signedOutBody: some View {
    Section {
      VStack(spacing: 12) {
        Circle()
          .fill(Palette.subtle)
          .frame(width: 72, height: 72)
          .overlay {
            Image(icon: .user)
              .font(Typography.icon(30, .medium))
              .foregroundStyle(Palette.ink2)
          }
        VStack(spacing: 5) {
          Text("Share what you make with Tutti")
            .font(Typography.scaled(21, .bold, relativeTo: .title3))
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.center)
          Text(
            "You don't need an account to browse or install. Sign in to Tutti on \(host.displayName) to publish your own skills, plugins, MCP servers, or workflows."
          )
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
        }
        MarketGrayCapsuleButton(title: Text("Check sign-in status"), icon: .refresh) {
          Task { await model.loadAccount() }
        }
        .padding(.top, 4)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 14)
      .padding(.horizontal, 6)
    }

    Section {
      MarketBeforeInstallRow(
        icon: .globe,
        title: Text("Everyone, or only you"),
        detail: Text("Publish publicly after review, or keep private copies synced across your own computers.")
      )
      MarketBeforeInstallRow(
        icon: .shieldCheck,
        title: Text("Checked before it goes live"),
        detail: Text("Tutti checks manifests, file paths and accidental secrets before uploading.")
      )
      MarketBeforeInstallRow(
        icon: .tag,
        title: Text("Versions & installs"),
        detail: Text("Track installs over time and ship updates straight from a session or folder.")
      )
    }
  }

  // MARK: Signed-in content

  @ViewBuilder private func signedInBody(_ published: MarketPublished) -> some View {
    if let note = accountMismatchNote(published) {
      Section {
        MarketNote(text: Text(verbatim: note))
      }
    }

    if let mine = published.mine {
      Section {
        profileHeader(mine: mine)
      }
      statsSection(mine: mine)
    }

    needsYouSection(published)

    listingsSection(published)
  }

  private var avatarURL: URL? {
    guard let localProfile = app.account.account?.profile,
      let hostEmail = model.account?.email,
      localProfile.email.caseInsensitiveCompare(hostEmail) == .orderedSame
    else { return nil }
    return localProfile.avatarURL
  }

  private func profileHeader(mine: MarketMine) -> some View {
    VStack(spacing: 10) {
      AccountAvatar(name: displayName, url: avatarURL, size: 76)
      VStack(spacing: 3) {
        Text(verbatim: displayName)
          .font(Typography.scaled(22, .bold, relativeTo: .title2))
          .foregroundStyle(Palette.ink)
        if let publisher = mine.publisher {
          let sinceText =
            MarketDates.parse(publisher.since)?.formatted(.dateTime.month(.abbreviated).year()) ?? ""
          Text(verbatim: sinceText.isEmpty ? "@\(publisher.handle)" : "@\(publisher.handle) · Since \(sinceText)")
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        } else {
          Text("Choose your publisher handle on your first publish")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        }
      }

      if model.canPublish, let publisher = mine.publisher {
        HStack(spacing: 10) {
          Button {
            sheet = .profile(publisher.handle)
          } label: {
            Text("Edit profile")
              .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .padding(.horizontal, 14)
              .frame(minHeight: 34)
              .background(Palette.subtle, in: Capsule())
          }
          .buttonStyle(.plain)

          Button {
            openPublicProfile = true
          } label: {
            HStack(spacing: 4) {
              Image(icon: .external).font(Typography.icon(13, .semibold))
              Text("View public page")
            }
            .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.control)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(Palette.primaryBg, in: Capsule())
          }
          .buttonStyle(.plain)
        }
        .padding(.top, 4)
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 10)
    .padding(.horizontal, 16)
    .marketEdgeRow()
  }

  private func statsSection(mine: MarketMine) -> some View {
    let publicListings = mine.listings.filter { $0.visibility != .onlyMe }
    let totalInstalls = publicListings.reduce(0) { $0 + $1.installs.total }
    let weekInstalls = publicListings.reduce(0) { $0 + $1.installs.week }

    return Section {
      HStack(spacing: 0) {
        statColumn(value: UsageFormat.count(mine.listings.count), label: Text("Listings"), green: false)
        Rectangle().fill(Palette.line).frame(width: 0.5).padding(.vertical, 8)
        statColumn(value: UsageFormat.count(totalInstalls), label: Text("Installs"), green: false)
        Rectangle().fill(Palette.line).frame(width: 0.5).padding(.vertical, 8)
        statColumn(
          value: weekInstalls > 0 ? "+\(UsageFormat.count(weekInstalls))" : "0",
          label: Text("This week"),
          green: weekInstalls > 0)
      }
      .padding(.vertical, 8)
    }
  }

  private func statColumn(value: String, label: Text, green: Bool) -> some View {
    VStack(spacing: 4) {
      Text(verbatim: value)
        .font(Typography.scaled(21, .bold, relativeTo: .title3))
        .monospacedDigit()
        .foregroundStyle(green ? Palette.online : Palette.ink)
      label
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
    }
    .frame(maxWidth: .infinity)
  }

  // MARK: Needs you (no left accent stripe)

  @ViewBuilder private func needsYouSection(_ published: MarketPublished) -> some View {
    let listings = published.mine?.listings ?? []
    let reviews = listings.flatMap { listing in
      listing.reviewVersions.map { (id: "\(listing.id)@\($0.version)", listing: listing, version: $0) }
    }
    let drafts = published.drafts
    let total = reviews.count + drafts.count

    if total > 0 {
      Section {
        ForEach(reviews, id: \.id) { review in
          youReviewRow(
            listing: review.listing,
            version: review.version,
            icon: published.icons?[review.listing.id] ?? review.listing.icon?.url,
            origin: published.origins[review.listing.id])
        }
        ForEach(drafts) { draft in
          youDraftRow(draft: draft, listing: listings.first { $0.id == draft.listingId })
        }
      } header: {
        MarketGroupHeader(title: Text("Needs you"), count: total) { EmptyView() }
      }
    }
  }

  private func youReviewRow(
    listing: MineListing, version: MineVersion, icon: String?, origin: PublishOrigin?
  ) -> some View {
    let refused = version.status == .refused
    return VStack(alignment: .leading, spacing: 10) {
      RowLink {
        MineListingPage(model: model, listingId: listing.id)
      } label: {
        HStack(alignment: .top, spacing: 12) {
          MarketTile(
            art: .community(kind: listing.kind, slug: listing.slug, name: listing.name, icon: icon),
            size: .discover)
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
              Text(verbatim: "\(listing.name) \(version.version)")
                .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Pill(
                refused ? Text("Changes requested") : Text("In review"),
                tone: refused ? .bad : .warn)
            }
            Text(
              refused
                ? (version.refusal?.reason ?? String(localized: "This version wasn't approved."))
                : String(localized: "In review and not listed publicly yet.")
            )
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }

      if refused && model.canPublish {
        HStack(spacing: 8) {
          Button {
            let reason = version.refusal?.reason ?? String(localized: "it wasn't approved")
            let prompt = String(
              localized:
                "Fix the review feedback for \(listing.name) \(version.version) (\(reason)) and publish an updated version to the Tutti Marketplace."
            )
            model.askToPublish(app, prompt: prompt, folder: origin?.path)
          } label: {
            Label("Fix in a session", image: .chat)
              .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
              .foregroundStyle(.white)
              .padding(.horizontal, 14)
              .frame(minHeight: 32)
              .background(Palette.control, in: Capsule())
          }
          .buttonStyle(.plain)
        }
        .padding(.leading, 56)
      }
    }
    .padding(.vertical, 4)
  }

  private func youDraftRow(draft: PublishDraft, listing: MineListing?) -> some View {
    let manifest = draft.manifest
    return VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 12) {
        MarketTile(art: .community(kind: manifest.kind, slug: manifest.slug, name: manifest.name), size: .discover)
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: "\(manifest.name) \(manifest.version)")
            .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          if draft.refused {
            let firstProblem = draft.problems.first.map { p in p.path.map { "\($0): \(p.message)" } ?? p.message }
            Text(verbatim: firstProblem ?? draft.error ?? String(localized: "Checks failed for this draft."))
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.dangerStrong)
              .fixedSize(horizontal: false, vertical: true)
          } else {
            Text("A new version is ready")
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      if model.canPublish {
        HStack(spacing: 8) {
          if draft.refused {
            Button {
              let issue = draft.problems.first?.message ?? draft.error ?? ""
              let prompt = String(
                localized: "Fix the check issue in \(manifest.name) (\(issue)) and publish it to the Tutti Marketplace."
              )
              model.askToPublish(app, prompt: prompt, folder: draft.path)
            } label: {
              Label("Fix in a session", image: .chat)
                .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 32)
                .background(Palette.control, in: Capsule())
            }
            .buttonStyle(.plain)
            MarketPillButton(title: "Check again") {
              sheet = .publishFlow(path: draft.path, draftId: draft.id)
            }
          } else {
            Button {
              sheet = .publishFlow(path: draft.path, draftId: draft.id)
            } label: {
              Text("Review and publish")
                .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 32)
                .background(Palette.control, in: Capsule())
            }
            .buttonStyle(.plain)
            MarketPillButton(title: "Discard") {
              Task { await model.discardDraft(draft) }
            }
          }
        }
        .padding(.leading, 56)
      }
    }
    .padding(.vertical, 4)
  }

  // MARK: Your listings

  @ViewBuilder private func listingsSection(_ published: MarketPublished) -> some View {
    let listings = published.mine?.listings ?? []
    Section {
      if listings.isEmpty {
        VStack(spacing: 10) {
          Text("No listings yet")
            .font(Typography.scaled(16, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text("Publish a skill, plugin, MCP server, or workflow from \(host.displayName).")
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
          if model.canPublish {
            MarketBlueCapsuleButton(title: Text("Publish"), icon: .plus) {
              sheet = .publishFlow(path: nil, draftId: nil)
            }
            .padding(.top, 4)
          }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
      } else {
        ForEach(listings) { listing in
          RowLink {
            MineListingPage(model: model, listingId: listing.id)
          } label: {
            youListingRow(
              listing: listing,
              refused: published.refused(listing.id) != nil,
              icon: published.icons?[listing.id] ?? listing.icon?.url)
          }
          .marketRowInsets(tight: true)
        }
      }
    } header: {
      MarketGroupHeader(title: Text("Your listings"), count: listings.count) {
        if model.canPublish {
          Button {
            sheet = .publishFlow(path: nil, draftId: nil)
          } label: {
            HStack(spacing: 3) {
              Image(icon: .plus).font(Typography.icon(13, .semibold))
              Text("Publish")
            }
            .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
            .foregroundStyle(Palette.control)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .background(Palette.primaryBg, in: Capsule())
            .textCase(nil)
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  private func youListingRow(listing: MineListing, refused: Bool, icon: String?) -> some View {
    let pill = listingStatusPill(listing: listing, refused: refused)
    return HStack(spacing: 12) {
      MarketTile(
        art: .community(kind: listing.kind, slug: listing.slug, name: listing.name, icon: icon),
        size: .discover)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(verbatim: listing.name)
            .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Pill(Text(verbatim: pill.label), tone: pill.tone)
        }
        Text(verbatim: listingMeta(listing))
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if listing.visibility != .onlyMe {
        VStack(alignment: .trailing, spacing: 1) {
          Text(verbatim: UsageFormat.count(listing.installs.total))
            .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
          if listing.installs.week > 0 {
            Text("+\(listing.installs.week) this week")
              .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
              .monospacedDigit()
              .foregroundStyle(Palette.online)
          }
        }
        .fixedSize()
      }
    }
    .padding(.vertical, 2)
    .opacity(listing.visibility == .unlisted ? 0.6 : 1)
  }

  private func listingMeta(_ listing: MineListing) -> String {
    let kind: String =
      switch listing.kind {
      case "skill": String(localized: "Skill")
      case "workflow": String(localized: "Workflow")
      case "agent-plugin", "plugin": String(localized: "Plugin")
      default: String(localized: "MCP server")
      }
    var parts = [kind]
    if listing.visibility == .onlyMe {
      parts.append(String(localized: "Only you"))
    } else if listing.visibility == .unlisted {
      parts.append(String(localized: "Unlisted"))
    } else {
      parts.append(String(localized: "Everyone"))
    }
    if let current = listing.current { parts.append(current) }
    return parts.joined(separator: " · ")
  }

  private func listingStatusPill(listing: MineListing, refused: Bool) -> (label: String, tone: Tone) {
    if listing.takenDown != nil { return (String(localized: "Taken down"), .bad) }
    if refused || listing.reviewVersions.contains(where: { $0.status == .refused }) {
      return (String(localized: "Changes requested"), .bad)
    }
    if listing.reviewVersions.contains(where: { $0.status == .held })
      || (listing.current == nil && listing.versions.contains(where: { $0.status == .held }))
    {
      return (String(localized: "In review"), .warn)
    }
    switch listing.visibility {
    case .onlyMe: return (String(localized: "Only you"), .neutral)
    case .unlisted: return (String(localized: "Unlisted"), .neutral)
    case .everyone: return (String(localized: "Live"), .ok)
    }
  }

  private func accountMismatchNote(_ published: MarketPublished) -> String? {
    guard let hostEmail = published.account?.email,
      let phone = app.account.account?.profile.email,
      phone.caseInsensitiveCompare(hostEmail) != .orderedSame
    else { return nil }
    return String(localized: "Publishing uses \(host.displayName)'s Tutti account, \(hostEmail), not this iPhone's.")
  }
}
