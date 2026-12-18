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

/// The tray's last item while the project can have a worktree: Local or Worktree, which opens
/// where the session works.
struct WorktreeTrayLabel: View {
  let place: WorktreePlace
  private var choice: WorktreeChoice { .shared }

  var body: some View {
    let worktree = choice.inWorktree(host: place.host, project: place.project)
    TrayItem(title: worktree ? String(localized: "Worktree") : String(localized: "Local"), picks: true) {
      Image(icon: .branch).font(Typography.icon(13))
    }
  }
}

/// The tray's quiet line while a new worktree is chosen and a message is typed: "New worktree from
/// main · Kettu names the branch", or the branch named for it.
struct WorktreeTrayNote: View {
  let place: WorktreePlace
  private var choice: WorktreeChoice { .shared }

  var body: some View {
    let base = choice.base(host: place.host, project: place.project) ?? place.current
    if let base {
      let from = Text(verbatim: place.label(base))
      HStack(spacing: 5) {
        Image(icon: .branch).font(Typography.icon(13))
        if case .named(let branch) = choice.namedBranch(host: place.host, project: place.project),
          BranchName.isValid(branch)
        {
          Text("New worktree \(Text(verbatim: branch)) from \(from)").truncationMode(.middle)
        } else {
          Text("New worktree from \(from) \u{00B7} Kettu names the branch")
        }
      }
      .accessibilityElement(children: .combine)
    }
  }
}

/// What sending will do, under the composer while New worktree is chosen: the base it is cut from
/// and the branch it starts on, or that Kettu names it. `fromMessage` is the sheet's longer line.
struct WorktreeNote: View {
  let place: WorktreePlace
  var fromMessage = false
  private var choice: WorktreeChoice { .shared }

  var body: some View {
    if let text { text }
  }

  private var text: Text? {
    let base = choice.base(host: place.host, project: place.project) ?? place.current
    guard let base else { return nil }
    // Only the checked-out commit is known here.
    let oid = base == place.current && !place.isCommit(base) ? place.status.head.oid : nil
    let baseText = Text(verbatim: place.isCommit(base) ? shortOid(base) : base).font(
      Typography.mono(13, relativeTo: .footnote))
    let oidText = Text(verbatim: oid.map(shortOid) ?? "").font(Typography.mono(13, relativeTo: .footnote))
    if case .named(let branch) = choice.namedBranch(host: place.host, project: place.project),
      BranchName.isValid(branch)
    {
      let branchText = Text(verbatim: branch).font(Typography.mono(13, relativeTo: .footnote))
      return oid == nil
        ? Text("Starts on \(branchText), cut from \(baseText).")
        : Text("Starts on \(branchText), cut from \(baseText) at \(oidText).")
    }
    if fromMessage {
      return oid == nil
        ? Text("Starts on a new branch, cut from \(baseText). Kettu names it from your message when you send.")
        : Text(
          "Starts on a new branch, cut from \(baseText) at \(oidText). Kettu names it from your message when you send.")
    }
    return oid == nil
      ? Text("Starts on a new branch, cut from \(baseText). Kettu names it when you send.")
      : Text("Starts on a new branch, cut from \(baseText) at \(oidText). Kettu names it when you send.")
  }
}

/// Where the session works, from the tray: Local or New worktree over a card of the base and the
/// branch name, each pushing its own page in the sheet, as the desktop's popover does.
struct WorktreeSheet: View {
  let host: HostModel
  let place: WorktreePlace
  @State private var path: [Page] = []
  @State private var detent: PresentationDetent = .medium
  @State private var height: CGFloat = 0
  @State private var branches: BranchRead?
  private var choice: WorktreeChoice { .shared }

  enum Page: Hashable { case base, branch, settings }

  private var project: Project? { host.projects.first { $0.path == place.project } }
  private var worktree: Bool { choice.inWorktree(host: place.host, project: place.project) }
  /// As tall as the first page, which opens whole.
  private var fit: PresentationDetent {
    if let total = GeometrySafety.fittedDetentHeight(content: height, padding: 0) {
      return .height(total)
    }
    return .medium
  }

  var body: some View {
    NavigationStack(path: $path) {
      main
        .toolbarVisibility(.hidden, for: .navigationBar)
        .navigationDestination(for: Page.self) { page in
          switch page {
          case .base:
            WorktreeBasePage(host: host, place: place, read: $branches) { path = [] }
          case .branch:
            WorktreeBranchPage(place: place) { path = [] }
          case .settings:
            if let project { WorktreeSettingsPage(host: host, project: project) }
          }
        }
    }
    .presentationDetents([fit, .large], selection: $detent)
    .kettuSheet()
    .onChange(of: path) { detent = path.isEmpty ? fit : .large }
    .onChange(of: fit) { if path.isEmpty { detent = fit } }
    .task(id: worktree) {
      // The branch named here goes into the project's template, which may have changed.
      await choice.readTemplate(host.client, host: place.host, project: place.project)
    }
  }

  private var main: some View {
    VStack(alignment: .leading, spacing: 0) {
      SheetHeader(title: Text("Where the session works"))
      VStack(alignment: .leading, spacing: 12) {
        Segmented(
          selection: Binding(
            get: { worktree },
            set: { choice.choose(worktree: $0, host: place.host, project: place.project) }),
          options: [false, true]
        ) { $0 ? Text("New worktree") : Text("Local") }
        .accessibilityLabel("Where the session works")
        if worktree { newWorktree } else { local }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 20)
    }
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGFloat.self) {
      GeometrySafety.nonNegativeFinite($0.size.height)
    } action: { measured in
      if GeometrySafety.valueChangedMeaningfully(from: height, to: measured) { height = measured }
    }
    .frame(maxHeight: .infinity, alignment: .top)
    .background(Palette.card)
  }

  private var local: some View {
    VStack(alignment: .leading, spacing: 4) {
      let name = Text(verbatim: place.current.map(place.label) ?? "").font(Typography.mono(15, relativeTo: .body))
      Text("Works on \(name) in the project folder").font(Typography.body.weight(.medium)).foregroundStyle(Palette.ink)
      Text(
        "Other sessions in this project edit the same files. Pick New worktree to give this one a branch and a folder of its own."
      )
      .font(Typography.facts)
      .foregroundStyle(Palette.ink3)
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 4)
    .padding(.top, 2)
  }

  @ViewBuilder private var newWorktree: some View {
    let base = choice.base(host: place.host, project: place.project) ?? place.current
    VStack(spacing: 0) {
      NavigationLink(value: Page.base) {
        row(Text("Based on")) {
          Image(icon: baseIcon(base)).font(Typography.icon(15)).foregroundStyle(Palette.iconInk)
          Text(verbatim: base.map(place.label) ?? "").font(Typography.mono(15, relativeTo: .body))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .truncationMode(.middle)
          if let base, let oid = baseOid(base), !place.isCommit(base) {
            Text(verbatim: shortOid(oid)).font(Typography.mono(15, relativeTo: .body)).foregroundStyle(Palette.faint)
          }
        }
      }
      Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 14)
      NavigationLink(value: Page.branch) {
        row(Text("Branch")) { branchValue }
      }
    }
    .buttonStyle(.plain)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
    WorktreeNote(place: place)
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 4)
      .padding(.top, -2)
    if place.uncommitted > 0 {
      Banner(tone: .warn, icon: .alert) {
        Text(
          "The project folder has \(place.uncommitted) uncommitted changes; the worktree starts without them."
        )
      }
    }
    if project != nil {
      worktreeSettingsRow
    }
  }

  private var worktreeSettingsRow: some View {
    let template = choice.template(host: place.host, project: place.project) ?? ProjectWorktreeSettings.defaultTemplate
    return NavigationLink(value: Page.settings) {
      HStack(spacing: 10) {
        Image(icon: .gitFork).font(Typography.icon(18)).foregroundStyle(Palette.iconInk)
        Text("Worktree settings…")
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 6)
        Text(verbatim: template)
          .font(Typography.mono(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .truncationMode(.middle)
        Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 48)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.top, 2)
  }

  /// A row of the card: its label, the value at its end and the chevron, as the kit's `.frow`.
  private func row<Value: View>(_ label: Text, @ViewBuilder value: () -> Value) -> some View {
    HStack(spacing: 12) {
      label.font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink)
      Spacer(minLength: 8)
      HStack(spacing: 5) { value() }
      Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint).padding(.leading, -2)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 9)
    .frame(minHeight: 50)
    .contentShape(Rectangle())
  }

  @ViewBuilder private var branchValue: some View {
    let slug = choice.slug ?? ""
    if slug.isEmpty {
      HStack(spacing: 5) {
        Image(icon: .sparkles).font(Typography.icon(15)).foregroundStyle(Palette.violet)
        Text("Auto").font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
      }
    } else {
      let template = choice.template(host: place.host, project: place.project)
      let frame: (before: String, after: String) = template.map(BranchName.frame) ?? ("", "")
      let named = choice.namedBranch(host: place.host, project: place.project)
      let invalid = if case .named(let name) = named { !BranchName.isValid(name) } else { false }
      Text(
        "\(Text(verbatim: frame.before).foregroundStyle(invalid ? Palette.dangerStrong : Color.secondary))\(Text(verbatim: slug))\(Text(verbatim: frame.after).foregroundStyle(invalid ? Palette.dangerStrong : Color.secondary))"
      )
      .font(Typography.mono(15, relativeTo: .body))
      .foregroundStyle(invalid ? Palette.dangerStrong : Color.primary)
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
    Form {
      if let error = read?.error {
        Section {
          VStack(alignment: .leading, spacing: 10) {
            Text("Couldn't list the branches: \(error.components(separatedBy: "\n").first ?? error)")
              .foregroundStyle(Palette.dangerStrong)
            Button("Retry") {
              read = nil
              attempt += 1
            }
            .buttonStyle(.secondary(.small, pill: true))
          }
          .padding(.vertical, 4)
        }
      } else if let list = read?.list {
        let groups = groups(list)
        let local = filtered(groups.local)
        let remote = filtered(groups.remote)
        if local.isEmpty && remote.isEmpty {
          ContentUnavailableView.search(text: query)
        }
        if !local.isEmpty {
          Section("Local") { ForEach(local) { row($0) } }
        }
        if !remote.isEmpty {
          Section("Remote") { ForEach(remote) { row($0) } }
        }
      } else {
        Section {
          ForEach(0..<4, id: \.self) { _ in
            Text(verbatim: "feat/report-json").redacted(reason: .placeholder)
          }
        }
        .accessibilityLabel("Loading")
      }
    }
    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a branch")
    .textInputAutocapitalization(.never)
    .autocorrectionDisabled()
    .deskForm()
    .navigationTitle("Based on")
    .navigationBarTitleDisplayMode(.inline)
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
          .foregroundStyle(.secondary)
          .frame(width: Typography.iconSpace(20))
        Text(verbatim: place.label(item.name))
          .font(Typography.mono(15, relativeTo: .body))
          .foregroundStyle(.primary)
          .lineLimit(1)
          .truncationMode(.middle)
        if item.name == place.current {
          Text("current").font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 6)
        if let at = item.at {
          Text(verbatim: ShortAgo.text(at)).font(.subheadline).foregroundStyle(.tertiary).monospacedDigit()
        }
        if on {
          Image(icon: .check).font(Typography.icon(17)).foregroundStyle(Palette.control)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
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
    Form {
      Section {
        HStack(spacing: 0) {
          if let before = frame?.before, !before.isEmpty {
            Text(verbatim: before).foregroundStyle(.tertiary)
          }
          TextField("named for you", text: $text)
            .focused($focused)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.asciiCapable)
            .submitLabel(.done)
            .onSubmit { if !invalid { done() } }
            .foregroundStyle(invalid ? Palette.dangerStrong : Color.primary)
            .fixedSize(horizontal: !text.isEmpty, vertical: false)
          if !text.isEmpty, let after = frame?.after, !after.isEmpty {
            Text(verbatim: after).foregroundStyle(.tertiary)
          }
          Spacer(minLength: 0)
        }
        .font(Typography.mono(16, relativeTo: .body))
        .lineLimit(1)
      } footer: {
        FormFootnoteMark {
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
              "Optional. Leave it empty and Kettu names the branch from your first message, in English, such as \(Text(verbatim: example).font(Typography.mono(12.5, relativeTo: .footnote)))."
            )
          }
        }
      }
    }
    .deskForm()
    .navigationTitle("Branch name")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Done", image: .check, action: done).disabled(invalid)
      }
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

/// An icon before a footer's line, on its first line's baseline.
struct NoteLabelStyle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      configuration.icon
      configuration.title
    }
  }
}
