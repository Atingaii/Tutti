import KettuKit
import SwiftUI

/// "2 h", "3 d", "2 w", then the date, as the desktop's branch list and import list write ages.
enum ShortAgo {
  static func text(_ ms: Double, now: Date = .now) -> String {
    let seconds = max(0, now.timeIntervalSince1970 - ms / 1000)
    if seconds < 60 { return String(localized: "Now") }
    if seconds < 3600 { return String(localized: "\(Int(seconds / 60)) min") }
    if seconds < 86_400 { return String(localized: "\(Int(seconds / 3600)) h") }
    if seconds < 604_800 { return String(localized: "\(Int(seconds / 86_400)) d") }
    if seconds < 4 * 604_800 { return String(localized: "\(Int(seconds / 604_800)) w") }
    return Date(timeIntervalSince1970: ms / 1000).formatted(.dateTime.month(.abbreviated).day())
  }
}

/// A short commit id, as Git writes one.
func shortOid(_ oid: String) -> String { String(oid.prefix(7)) }

/// What New session knows of the project's checkout: where a new worktree is cut from by default
/// and how many changes stay behind in the folder.
struct WorktreePlace: Equatable {
  let host: String
  let project: String
  let status: GitStatus

  /// The branch checked out, or its commit when detached.
  var current: String? { status.head.branch ?? status.head.oid }

  var uncommitted: Int {
    let changes = status.changes
    return changes.staged + changes.unstaged + changes.untracked + changes.conflicted
  }

  /// A base as the tray writes it: a detached commit short, a branch whole.
  func label(_ value: String) -> String {
    value == status.head.oid && status.head.branch == nil ? shortOid(value) : value
  }

  func isCommit(_ value: String) -> Bool { value == status.head.oid && status.head.branch == nil }
}

/// Where the session works, from the tray: Local, or a new worktree with the base it is cut from and
/// its branch, each with a page of its own in the same drawer.
struct WorktreeDrawer: View {
  let host: HostModel
  let place: WorktreePlace
  /// Opens the project's worktree settings, over the page.
  let openSettings: (Project) -> Void
  @State private var page = Page.main
  @State private var branches: BranchRead?
  @Environment(\.putAway) private var putAway
  private var choice: WorktreeChoice { .shared }

  private enum Page { case main, base, branch }

  private var project: Project? { host.projects.first { $0.path == place.project } }
  private var worktree: Bool { choice.inWorktree(host: place.host, project: place.project) }

  var body: some View {
    Group {
      switch page {
      case .main: main
      case .base: WorktreeBasePage(host: host, place: place, read: $branches) { turn(.main) }
      case .branch: WorktreeBranchPage(place: place) { turn(.main) }
      }
    }
    .drawerHeight(page == .base ? .half(560, tall: 808) : .fit)
    .task(id: worktree) {
      // The branch named here goes into the project's template, which may have changed.
      await choice.readTemplate(host.client, host: place.host, project: place.project)
    }
  }

  private func turn(_ next: Page) {
    withAnimation(.snappy(duration: 0.3)) { page = next }
  }

  private var main: some View {
    VStack(alignment: .leading, spacing: 0) {
      DrawerBar(title: Text("Where it works")) {
        if let project, host.state.isConnected {
          GlassButton(.settings, label: "Worktree settings") {
            putAway()
            openSettings(project)
          }
        }
      }
      VStack(alignment: .leading, spacing: 10) {
        Segmented(
          selection: Binding(
            get: { worktree },
            set: { choice.choose(worktree: $0, host: place.host, project: place.project) }),
          options: [false, true]
        ) { $0 ? Text("New worktree") : Text("Local") }
        .accessibilityLabel("Where it works")
        if worktree { newWorktree } else { local }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 14)
      .animation(.snappy(duration: 0.25), value: worktree)
    }
  }

  private var local: some View {
    VStack(alignment: .leading, spacing: 8) {
      card {
        row(Text("On branch"), chevron: false) {
          Image(icon: place.status.head.branch == nil ? .commit : .branch).font(Typography.icon(14))
            .foregroundStyle(Palette.ink2)
          mono(place.current.map(place.label) ?? "")
        }
      }
      note(Text("Other sessions in \(host.projectName(place.project)) change the same files."))
    }
  }

  @ViewBuilder private var newWorktree: some View {
    let base = choice.base(host: place.host, project: place.project) ?? place.current
    VStack(alignment: .leading, spacing: 8) {
      card {
        Button {
          turn(.base)
        } label: {
          row(Text("Based on")) {
            Image(icon: baseIcon(base)).font(Typography.icon(14)).foregroundStyle(Palette.ink2)
            mono(base.map(place.label) ?? "")
            if let base, let oid = baseOid(base), !place.isCommit(base) {
              Text(verbatim: shortOid(oid)).font(Typography.mono(13, relativeTo: .footnote))
                .foregroundStyle(Palette.faint).lineLimit(1).layoutPriority(-1)
            }
          }
        }
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.horizontal, 14)
        Button {
          turn(.branch)
        } label: {
          row(Text("Branch")) { branchValue }
        }
      }
      .buttonStyle(RowPressStyle())
      VStack(alignment: .leading, spacing: 6) {
        if choice.slug?.isEmpty ?? true {
          note(Text("Works on its own branch and folder. Tutti names the branch when you send."))
        } else {
          note(Text("Works on its own branch and folder."))
        }
        if place.uncommitted > 0 {
          note(Text("\(place.uncommitted) uncommitted changes stay in the project folder."))
            .foregroundStyle(Palette.warning)
        }
        if let failed = choice.templateError(host: place.host, project: place.project) {
          note(
            Text("Couldn't read the project's branch template: \(failed.components(separatedBy: "\n").first ?? failed)")
          )
          .foregroundStyle(Palette.dangerStrong)
        }
      }
    }
  }

  private func card<Rows: View>(@ViewBuilder rows: () -> Rows) -> some View {
    VStack(spacing: 0) { rows() }
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
      .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
  }

  private func note(_ text: Text) -> some View {
    text.font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 14)
  }

  private func mono(_ text: String) -> some View {
    Text(verbatim: text).font(Typography.mono(14, relativeTo: .callout)).foregroundStyle(Palette.ink)
      .lineLimit(1).truncationMode(.middle)
  }

  /// A row of the card: its label, the value at its end and the chevron.
  private func row<Value: View>(_ label: Text, chevron: Bool = true, @ViewBuilder value: () -> Value) -> some View {
    HStack(spacing: 6) {
      label.font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink).fixedSize()
      Spacer(minLength: 8)
      value()
      if chevron { Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(Palette.faint) }
    }
    .padding(.horizontal, 14)
    .frame(minHeight: 44)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var branchValue: some View {
    let slug = choice.slug ?? ""
    let template = choice.template(host: place.host, project: place.project)
    let frame: (before: String, after: String) = template.map(BranchName.frame) ?? ("", "")
    if slug.isEmpty {
      Image(icon: .sparkles).font(Typography.icon(14)).foregroundStyle(Palette.attDot)
      Text("Auto").font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink)
      if !frame.before.isEmpty {
        Text(verbatim: frame.before + "…").font(Typography.mono(13, relativeTo: .footnote))
          .foregroundStyle(Palette.faint).lineLimit(1)
      }
    } else {
      let named = choice.namedBranch(host: place.host, project: place.project)
      let invalid = if case .named(let name) = named { !BranchName.isValid(name) } else { false }
      let around = invalid ? Palette.dangerStrong : Palette.ink3
      Text(
        "\(Text(verbatim: frame.before).foregroundStyle(around))\(Text(verbatim: slug))\(Text(verbatim: frame.after).foregroundStyle(around))"
      )
      .font(Typography.mono(14, relativeTo: .callout))
      .foregroundStyle(invalid ? Palette.dangerStrong : Palette.ink)
      .lineLimit(1)
      .truncationMode(.head)
    }
  }

  private func baseIcon(_ base: String?) -> ImageResource {
    guard let base else { return .branch }
    if place.isCommit(base) { return .commit }
    if branches?.list?.remoteBranches.contains(where: { $0.name == base }) == true { return .cloud }
    return .branch
  }

  /// The base's commit: the checked-out one's from the status, another's from the branch list.
  private func baseOid(_ base: String) -> String? {
    if base == place.current { return place.status.head.oid }
    guard let list = branches?.list else { return nil }
    return list.branches.first { $0.name == base }?.oid ?? list.remoteBranches.first { $0.name == base }?.oid
  }
}

/// The bar of a page inside a drawer: Back, its title and what ends it.
private struct DrawerPageBar<Trail: View>: View {
  let title: Text
  let back: () -> Void
  @ViewBuilder var trail: Trail

  var body: some View {
    ZStack {
      title.font(Typography.scaled(17, .semibold, relativeTo: .headline)).foregroundStyle(Palette.ink)
        .lineLimit(1).padding(.horizontal, 64)
        .accessibilityAddTraits(.isHeader)
      HStack(spacing: 8) {
        GlassButton(.chevronLeft, label: "Back", action: back)
        Spacer(minLength: 0)
        trail
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 18)
    .padding(.bottom, 10)
  }
}

/// The project's branches as last read, or why they couldn't be.
struct BranchRead: Equatable {
  var list: BranchList?
  var error: String?
}

/// Based on: the project's local branches, the current one first, then its remote ones, with a
/// search; picking one goes back to the first page.
private struct WorktreeBasePage: View {
  let host: HostModel
  let place: WorktreePlace
  @Binding var read: BranchRead?
  let done: () -> Void
  @State private var query = ""
  @State private var attempt = 0
  private var choice: WorktreeChoice { .shared }

  private struct Item: Identifiable {
    let name: String
    let remote: Bool
    let at: Double?
    var id: String { "\(remote ? "r" : "l")\(name)" }
  }

  var body: some View {
    VStack(spacing: 0) {
      DrawerPageBar(title: Text("Based on"), back: done) { EmptyView() }
      SearchField(prompt: Text("Find a branch"), text: $query, raised: true)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
      BranchScroll {
        if let error = read?.error {
          VStack(spacing: 10) {
            Text("Couldn't list the branches: \(error.components(separatedBy: "\n").first ?? error)")
              .font(Typography.facts).foregroundStyle(Palette.dangerStrong).multilineTextAlignment(.center)
            Button("Retry") {
              read = nil
              attempt += 1
            }
            .buttonStyle(.secondary(.small, pill: true))
          }
          .frame(maxWidth: .infinity)
          .padding(24)
        } else if let list = read?.list {
          let groups = groups(list)
          let local = filtered(groups.local)
          let remote = filtered(groups.remote)
          if local.isEmpty && remote.isEmpty {
            Text("No branches match").font(Typography.facts).foregroundStyle(Palette.ink3)
              .frame(maxWidth: .infinity).padding(.vertical, 28)
          }
          if !local.isEmpty { part(Text("Local"), local) }
          if !remote.isEmpty { part(Text("Remote"), remote) }
        } else {
          ProgressView().frame(maxWidth: .infinity).padding(.vertical, 28).accessibilityLabel("Loading")
        }
      }
    }
    .task(id: attempt) {
      do {
        let list = try await host.client.gitBranches(place.project)
        read = BranchRead(list: list)
      } catch {
        // The last list read stays while it is read again.
        if read?.list == nil { read = BranchRead(error: error.localizedDescription) }
      }
    }
  }

  @ViewBuilder private func part(_ title: Text, _ items: [Item]) -> some View {
    title.font(Typography.scaled(15, .semibold, relativeTo: .subheadline)).foregroundStyle(Palette.ink2)
      .frame(minHeight: 36, alignment: .center)
      .padding(.horizontal, 30)
      .accessibilityAddTraits(.isHeader)
    LazyVStack(spacing: 0) {
      ForEach(items) { item in
        if item.id != items.first?.id {
          Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 44).padding(.trailing, 14)
        }
        row(item)
      }
    }
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    .padding(.horizontal, 16)
    .padding(.bottom, 8)
  }

  private func groups(_ list: BranchList) -> (local: [Item], remote: [Item]) {
    let current = place.current
    let picked = choice.base(host: place.host, project: place.project)
    var times: [String: Double] = [:]
    for branch in list.branches { if let at = branch.committedAt { times[branch.name] = at } }
    for branch in list.remoteBranches { if let at = branch.committedAt { times[branch.name] = at } }
    var local = list.branches.map(\.name).filter { $0 != current }
    if let current { local.insert(current, at: 0) }
    let known = Set(list.branches.map(\.name) + list.remoteBranches.map(\.name))
    if let picked, picked != current, !known.contains(picked) { local.append(picked) }
    let remote = list.remoteBranches.map(\.name).filter { !local.contains($0) }
    return (
      local.map { Item(name: $0, remote: false, at: times[$0]) },
      remote.map { Item(name: $0, remote: true, at: times[$0]) }
    )
  }

  private func filtered(_ items: [Item]) -> [Item] {
    let trimmed = query.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return items }
    return items.filter { place.label($0.name).localizedCaseInsensitiveContains(trimmed) }
  }

  private func row(_ item: Item) -> some View {
    let base = choice.base(host: place.host, project: place.project) ?? place.current
    let on = item.name == base
    return Button {
      choice.choose(base: item.name == place.current ? nil : item.name, host: place.host, project: place.project)
      done()
    } label: {
      HStack(spacing: 10) {
        Image(icon: item.remote ? .cloud : place.isCommit(item.name) ? .commit : .branch)
          .font(Typography.icon(16))
          .foregroundStyle(Palette.ink2)
          .frame(width: Typography.iconSpace(20))
        Text(verbatim: place.label(item.name))
          .font(Typography.mono(14, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .truncationMode(.middle)
        if item.name == place.current {
          Text("current").font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 6)
        if let at = item.at {
          Text(verbatim: ShortAgo.text(at)).font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.faint).monospacedDigit()
        }
        if on {
          Image(icon: .check).font(Typography.icon(16, .semibold)).foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// Branch name: the template's text around `{slug}` faint in the field, the user writing the
/// `{slug}`; empty goes back to Auto, and a name Git would refuse turns red.
private struct WorktreeBranchPage: View {
  let place: WorktreePlace
  let done: () -> Void
  @State private var text = ""
  @FocusState private var focused: Bool
  private var choice: WorktreeChoice { .shared }

  private static let example = "fix-rss-feed-timezones"

  private var frame: (before: String, after: String)? {
    choice.template(host: place.host, project: place.project).map(BranchName.frame)
  }

  private var invalid: Bool {
    if case .named(let name) = choice.namedBranch(host: place.host, project: place.project) {
      return !BranchName.isValid(name)
    }
    return false
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DrawerPageBar(title: Text("Branch name"), back: { if !invalid { done() } }) {
        GlassButton(.check, label: "Done", action: done).disabled(invalid).opacity(invalid ? 0.4 : 1)
      }
      HStack(spacing: 0) {
        if let before = frame?.before, !before.isEmpty {
          Text(verbatim: before).foregroundStyle(Palette.faint)
        }
        TextField("named for you", text: $text)
          .focused($focused)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .keyboardType(.asciiCapable)
          .submitLabel(.done)
          .onSubmit { if !invalid { done() } }
          .foregroundStyle(invalid ? Palette.dangerStrong : Palette.ink)
          .fixedSize(horizontal: !text.isEmpty, vertical: false)
        if !text.isEmpty, let after = frame?.after, !after.isEmpty {
          Text(verbatim: after).foregroundStyle(Palette.faint)
        }
        Spacer(minLength: 0)
      }
      .font(Typography.mono(16, relativeTo: .body))
      .lineLimit(1)
      .padding(.horizontal, 14)
      .frame(minHeight: 48)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
      .contentShape(Rectangle())
      .onTapGesture { focused = true }
      .padding(.horizontal, 16)
      Group {
        if let failed = choice.templateError(host: place.host, project: place.project) {
          Text("Couldn't read the project's branch template: \(failed.components(separatedBy: "\n").first ?? failed)")
            .foregroundStyle(Palette.dangerStrong)
        } else if invalid {
          Text(
            "Git can't take this as a branch name: no spaces, no .., none of \(Text(verbatim: "~ ^ : ? * [ \\").font(Typography.mono(12.5, relativeTo: .footnote))), and no - at the start."
          )
          .foregroundStyle(Palette.dangerStrong)
        } else {
          let example = (frame?.before ?? "") + Self.example + (frame?.after ?? "")
          Text(
            "Leave it empty and Tutti names the branch from your first message, such as \(Text(verbatim: example).font(Typography.mono(12.5, relativeTo: .footnote)))."
          )
        }
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 30)
      .padding(.top, 8)
      .padding(.bottom, 16)
    }
    .onAppear {
      text = choice.slug ?? ""
      focused = true
    }
    .onChange(of: text) {
      let slug = text.trimmingCharacters(in: .whitespaces)
      choice.slug = slug.isEmpty ? nil : slug
    }
  }
}

/// The branches' list, which scrolls once the drawer is pulled up.
private struct BranchScroll<Content: View>: View {
  @ViewBuilder let content: Content
  @Environment(\.drawerPulledUp) private var pulledUp

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) { content }
        .padding(.bottom, 16)
    }
    .scrollIndicators(.hidden)
    .scrollBounceBehavior(.basedOnSize)
    .scrollDisabled(!pulledUp)
    .scrollDismissesKeyboard(.immediately)
  }
}
