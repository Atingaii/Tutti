import KettuKit
import SwiftUI
import UIKit

/// What a row of Changes pushes: a file's diff among the uncommitted ones, or a commit's, opened
/// on one of its files.
private enum ChangesRoute: Hashable {
  case file(String)
  case commit(CommitSummary, path: String?)
}

/// What opened the commit sheet, and so which of its buttons leads.
struct CommitIntent: Identifiable {
  let andPush: Bool
  var id: Bool { andPush }
}

/// The project's Git work as the desktop's Git panel has it: the branch with the progress line
/// from changes to merge, the files not committed yet ticked for the next commit, the branch's pull
/// request with its checks, and its commits as a short tree split where the pushed ones start. The
/// one thing to do next sits in a dock at the thumb.
struct ChangesPage: View {
  let session: SessionModel
  @State private var model: ChangesModel
  @State private var route: ChangesRoute?
  @State private var pullRequestSheet: PullRequestTarget?
  @State private var pushingToDefault = false
  @State private var publishing = false
  @State private var publishingRepo = false
  @State private var repoName = ""
  @State private var discarding: [ChangedFile] = []
  @State private var committing: CommitIntent?
  @State private var creatingPullRequest = false
  @State private var switchingBranch = false
  @State private var allCommits = false
  @State private var copied = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL

  init(session: SessionModel, projectPath: String) {
    self.session = session
    _model = State(initialValue: ChangesModel(host: session.host, projectPath: projectPath))
  }

  private var gitDrawerOpen: Bool {
    committing != nil || creatingPullRequest || switchingBranch
  }

  private var host: HostModel { session.host }

  var body: some View {
    List {
      Group {
        content
        Color.clear.frame(height: 24)
      }
      .listRowInsets(EdgeInsets())
      .listRowSeparator(.hidden)
      .listRowBackground(Color.clear)
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
    .environment(\.defaultMinListRowHeight, 0)
    .refreshable { await model.load() }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let status = model.status, let step = model.nextStep {
        NextStepDock(step: step, status: status, busy: model.moving, copied: copied, perform: perform)
          .disabled(model.offline)
          .padding(.bottom, 4)
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .drawer(item: $committing) { CommitSheet(model: model, andPush: $0.andPush).gitActionErrorAlert(model) }
    .drawer(isPresented: $creatingPullRequest) { CreatePullRequestSheet(model: model).gitActionErrorAlert(model) }
    .drawer(isPresented: $switchingBranch) {
      BranchSheet(model: model, sessionBranch: host.summaries[session.id]?.worktree?.branch)
        .gitActionErrorAlert(model)
    }
    .panelPage(Text("Changes"), subtitle: host.projectName(model.projectPath))
    .kettuSafeAreaBar(edge: .top) {
      if model.offline {
        OfflineCapsule(host: host, since: model.readAt)
          .padding(.top, 2)
          .padding(.bottom, 6)
      }
    }
    .navigationDestination(item: $route) { route in
      switch route {
      case .file(let path): DiffPage(changes: model.uncommitted, path: path)
      case .commit(let commit, let path):
        CommitDiffPage(host: host, projectPath: model.projectPath, commit: commit, path: path)
      }
    }
    .drawer(item: $pullRequestSheet) { target in
      PullRequestSheet(host: host, target: target, known: model.pullRequest)
    }
    .task { await model.load() }
    .task { await model.follow() }
    .onDisappear { model.stopWatching() }
    .alert(
      "Couldn't do that",
      isPresented: Binding(
        get: { !gitDrawerOpen && model.actionError != nil }, set: { if !$0 { model.actionError = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(model.actionError ?? "")
    }
    .alert("Push to \(model.status?.head.branch ?? "")?", isPresented: $pushingToDefault) {
      Button("Push") { model.move(.push) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This is the repository's default branch. The commits go straight to it on the remote.")
    }
    .alert("Publish \(model.status?.head.branch ?? "")?", isPresented: $publishing) {
      Button("Publish") { Task { await model.publish() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This branch isn’t on a remote yet. Tutti will push it to \(model.status?.push?.remote ?? "") and track it.")
    }
    .alert("Publish to GitHub", isPresented: $publishingRepo) {
      TextField("Repository name", text: $repoName).textInputAutocapitalization(.never).autocorrectionDisabled()
      Button("Private") { publishRepository(isPublic: false) }
      Button("Public") { publishRepository(isPublic: true) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Publish creates a GitHub repository and pushes this branch.")
    }
    .alert(
      discardTitle,
      isPresented: Binding(get: { !discarding.isEmpty }, set: { if !$0 { discarding = [] } })
    ) {
      Button("Discard", role: .destructive) {
        let paths = discarding.map(\.path)
        Task { await model.discard(paths) }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The files go back to how the last commit has them, or are deleted if they are new. This can’t be undone.")
    }
  }

  private var discardTitle: Text {
    if discarding.count == 1, let file = discarding.first {
      return Text("Discard the changes to \(FilePath.name(file.path))?")
    }
    return Text("Discard the changes to \(discarding.count) files?")
  }

  @ViewBuilder private var content: some View {
    if let status = model.status {
      if status.repo == nil {
        PanelEmpty(
          icon: .branch, title: Text("Not a Git repository"),
          detail: Text(
            "\(host.projectName(model.projectPath)) is a plain folder on \(host.displayName), so there are no changes to show. Files still lists everything in it."
          )
        ) {
          VStack(spacing: 8) {
            Text(verbatim: "git init")
              .font(.system(size: 12.5, design: .monospaced))
              .foregroundStyle(Palette.ink)
              .padding(.horizontal, 10)
              .padding(.vertical, 8)
              .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
              .textSelection(.enabled)
            Text("Run it in the terminal, or ask the agent to.")
              .font(.footnote)
              .foregroundStyle(.secondary)
          }
        }
      } else {
        repository(status)
      }
    } else if model.offline {
      PanelEmpty(
        icon: .branch, title: Text("Waiting for \(host.displayName)"),
        detail: Text("Changes show once the computer is online."))
    } else if model.tools?.git.found == false {
      PanelEmpty(
        icon: .branch, title: Text("Git isn't on \(host.displayName)"),
        detail: Text("Install Git on the computer to see what changed here."))
    } else if let failure = model.failure {
      PanelEmpty(icon: .alert, title: Text("Couldn't load the changes"), detail: Text(failure)) {
        Button("Try again") { Task { await model.load() } }
      }
    } else {
      ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
    }
  }

  @ViewBuilder private func repository(_ status: GitStatus) -> some View {
    BranchCard(
      status: status, pullRequest: model.pullRequest, gh: model.gh, fetching: model.moving == .fetch,
      offline: model.offline, readAt: model.readAt, clock: host.clock, switchBranch: { switchingBranch = true },
      fetch: { model.move(.fetch) }
    )
    .padding(.horizontal, 16)
    .padding(.top, 6)
    files(status)
    if let pr = model.pullRequest {
      SectionTitle(text: Text("Pull request"), count: nil) {
        Button {
          if let url = URL(string: pr.url) { openURL(url) }
        } label: {
          HStack(spacing: 4) {
            Text("Open on GitHub")
            Image(icon: .external).font(Typography.icon(13))
          }
          .fontWeight(.regular)
          .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
      }
      .padding(.top, model.files.isEmpty ? -10 : 0)
      BranchPullRequest(
        pr: pr, askToFix: model.nextStep?.kind == .fixChecks ? nil : { handOff(.handOffFix) },
        open: { pullRequestSheet = PullRequestTarget(url: pr.url) }
      )
      .padding(.horizontal, 16)
    }
    BranchTree(
      status: status, gh: model.gh, all: $allCommits, pushing: model.moving == .push || model.moving == .publish,
      push: perform, open: { route = .commit($0, path: nil) })
  }

  @ViewBuilder private func files(_ status: GitStatus) -> some View {
    if model.files.isEmpty {
      HStack(spacing: 8) {
        Image(icon: .checkCircle).font(Typography.icon(17)).foregroundStyle(Palette.ok)
        Text("No uncommitted changes")
      }
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink3)
      .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
      .padding(.horizontal, 20)
      .padding(.top, 12)
    } else {
      let ticked = model.ticked
      HStack(spacing: 10) {
        Button(action: model.tickAll) {
          TickBox(on: ticked.count == model.files.count, partly: !ticked.isEmpty).frame(width: 30, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -5)
        .accessibilityLabel(Text("Select all files"))
        Text("\(model.files.count) files")
          .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
        DiffCounts(insertions: status.changes.insertions, deletions: status.changes.deletions)
        Spacer(minLength: 0)
        Button("Discard…") { discarding = ticked }
          .buttonStyle(.ghost(.small))
          .disabled(ticked.isEmpty || model.moving != nil || model.offline || status.operation != nil)
      }
      .padding(.leading, 20)
      .padding(.trailing, 10)
      .frame(minHeight: 40)
      .padding(.top, 16)
      ForEach(model.files) { file in
        HStack(spacing: 10) {
          Button {
            model.tick(file.path)
          } label: {
            TickBox(on: !model.unticked.contains(file.path)).frame(width: 30, height: 44).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .padding(.horizontal, -5)
          .accessibilityLabel(Text("Include \(FilePath.name(file.path)) in the commit"))
          .accessibilityAddTraits(model.unticked.contains(file.path) ? [] : .isSelected)
          Button {
            model.uncommitted.open(file)
            route = .file(file.path)
          } label: {
            TickedFileRow(file: file, counts: model.uncommitted.counts(file), bar: true)
          }
          .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
          Button {
            discarding = [file]
          } label: {
            Label("Discard", image: .undo)
          }
          .tint(Palette.dangerStrong)
          .disabled(model.moving != nil || model.offline)
        }
      }
    }
  }

  // MARK: The next step

  private func perform(_ action: GitNextStep.Action) {
    guard let status = model.status else { return }
    switch action {
    case .commit: committing = CommitIntent(andPush: false)
    case .commitAndPush: committing = CommitIntent(andPush: true)
    case .handOffConflicts, .handOffRebase, .handOffFix: handOff(action)
    case .copyContinue:
      guard let command = status.continueCommand else { return }
      UIPasteboard.general.string = command
      copied = true
      Task {
        try? await Task.sleep(for: .seconds(1.5))
        copied = false
      }
    case .pull: model.move(.pull)
    case .push:
      if status.pushesToDefault(.push) { pushingToDefault = true } else { model.move(.push) }
    case .publishBranch: publishing = true
    case .publishRepo:
      repoName = status.repo.map { SessionLocationInfo.lastPathComponent($0.root) } ?? ""
      publishingRepo = true
    case .createPr: creatingPullRequest = true
    case .openCompare: if let url = status.compareURL { openURL(url) }
    case .openPr, .mergeOnGitHub: if let url = model.pullRequest.flatMap({ URL(string: $0.url) }) { openURL(url) }
    case .switchDefault:
      if let branch = status.defaultBranch { Task { await model.switchBranch(branch, create: false) } }
    }
  }

  /// Puts the sentence in the session's composer, sending nothing, and goes back to it.
  private func handOff(_ action: GitNextStep.Action) {
    guard let status = model.status,
      let text = GitWords.handOff(action, status, model.pullRequest, model.files)
    else { return }
    let draft = session.draft
    let space = draft.isEmpty || draft.last?.isWhitespace == true ? "" : " "
    session.draft = draft + space + text
    dismiss()
  }

  private func publishRepository(isPublic: Bool) {
    let name = repoName.trimmingCharacters(in: .whitespaces)
    guard !name.isEmpty else { return }
    Task { await model.publishRepository(name: name, isPublic: isPublic) }
  }
}

/// The branch, where it came from and when it was fetched, Fetch, and the progress line.
private struct BranchCard: View {
  let status: GitStatus
  let pullRequest: PullRequest?
  let gh: GitHubCLIState?
  let fetching: Bool
  let offline: Bool
  let readAt: Date?
  let clock: HostClock
  let switchBranch: () -> Void
  let fetch: () -> Void
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 11) {
        Tile(icon: .branch, size: .small)
        Button(action: switchBranch) {
          VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
              Text(verbatim: branch).lineLimit(1).truncationMode(.middle)
              Image(icon: .unfoldMore).font(Typography.icon(15)).foregroundStyle(Palette.ink3)
            }
            .font(Typography.scaled(16, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            Text(verbatim: from).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Switch branch")
        Button(action: fetch) {
          HStack(spacing: 5) {
            if fetching {
              ProgressView().controlSize(.mini)
            } else {
              Image(icon: .refresh).font(Typography.icon(15))
            }
            if !typeSize.isAccessibilitySize { Text("Fetch") }
          }
        }
        .buttonStyle(.secondary(.small))
        .accessibilityLabel("Fetch")
        .disabled(fetching || status.remote == nil || offline)
      }
      ProgressLine(steps: status.journey(pullRequest: pullRequest, gh: gh))
        .padding(.horizontal, -6)
    }
    .padding(.horizontal, 14)
    .padding(.top, 13)
    .padding(.bottom, 14)
    .kitCard(padding: nil)
  }

  private var branch: String {
    if let name = status.head.branch { return name }
    if status.head.detached, let oid = status.head.oid {
      return String(localized: "Detached at \(String(oid.prefix(7)))")
    }
    return String(localized: "No commits yet")
  }

  /// "from main · fetched 2 min ago", or when it was read while the computer is away.
  private var from: String {
    let fetched: String =
      if offline, let readAt {
        String(localized: "read \(PickUpList.ago(readAt.timeIntervalSince1970 * 1000))")
      } else if let at = status.lastFetchedAt {
        String(localized: "fetched \(PickUpList.ago(clock.local(at)))")
      } else if status.remote == nil {
        String(localized: "No remote")
      } else {
        String(localized: "never fetched")
      }
    guard let base = status.defaultBranch ?? status.base?.name, base != status.head.branch else { return fetched }
    return String(localized: "from \(base) · \(fetched)")
  }
}

/// The five steps from changes to merge, each a dot on a line in the desktop's colors, or one under
/// the other when the text is too large for five across.
private struct ProgressLine: View {
  let steps: [GitJourneyStep]
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    Group {
      if typeSize.isAccessibilitySize { list } else { line }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Progress from changes to merge"))
  }

  private var list: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(steps) { step in
        HStack(spacing: 12) {
          dot(step).frame(width: 32)
          label(step)
          Spacer(minLength: 8)
          note(step)
        }
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.horizontal, 6)
  }

  private var line: some View {
    HStack(alignment: .top, spacing: 0) {
      ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
        VStack(spacing: 0) {
          ZStack {
            HStack(spacing: 0) {
              rule(lit: index > 0 && steps[index - 1].tone == .done || step.tone == .done, shown: index > 0)
              Spacer().frame(width: 30)
              rule(lit: step.tone == .done, shown: index < steps.count - 1)
            }
            dot(step)
          }
          .frame(height: 24)
          label(step).padding(.top, 8)
          note(step).padding(.top, 1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
      }
    }
  }

  private func label(_ step: GitJourneyStep) -> some View {
    Text(verbatim: GitWords.label(step.label))
      .font(Typography.scaled(12.5, step.tone == .todo ? .regular : .medium, relativeTo: .caption))
      .foregroundStyle(step.tone == .todo ? Palette.ink3 : Palette.ink)
      .lineLimit(1)
      .minimumScaleFactor(0.7)
  }

  private func note(_ step: GitJourneyStep) -> some View {
    Text(verbatim: GitWords.note(step.note))
      .font(Typography.scaled(11.5, relativeTo: .caption2))
      .foregroundStyle(step.tone == .fail ? Palette.danger : step.tone == .todo ? Palette.faint : Palette.ink3)
      .lineLimit(1)
  }

  private func rule(lit: Bool, shown: Bool) -> some View {
    Rectangle()
      .fill(shown ? (lit ? Palette.ok.opacity(0.45) : Palette.line) : .clear)
      .frame(height: 2)
  }

  @ViewBuilder private func dot(_ step: GitJourneyStep) -> some View {
    let (fill, halo, ink): (Color, Color?, Color) =
      switch step.tone {
      case .todo: (Palette.card, nil, Palette.disabled)
      case .hold: (Palette.limitWarn, Palette.limitWarn.opacity(0.16), Palette.onFill)
      case .now: (Palette.control, Palette.primaryBg, Palette.onFill)
      case .done: (Palette.ok, nil, Palette.onFill)
      case .fail: (Palette.dangerStrong, Palette.dangerStrong.opacity(0.16), Palette.onFill)
      case .merged: (Palette.merged, nil, Palette.onFill)
      }
    ZStack {
      if let halo { Circle().fill(halo).frame(width: 32, height: 32) }
      Circle().fill(fill).frame(width: 24, height: 24)
      if step.tone == .todo { Circle().strokeBorder(Palette.line, lineWidth: 1.5).frame(width: 24, height: 24) }
      Group {
        if let count = step.count {
          Text(count, format: .number).font(.system(size: 12, weight: .semibold)).monospacedDigit()
        } else {
          Image(icon: icon(step)).font(Typography.icon(13))
        }
      }
      .foregroundStyle(ink)
    }
  }

  private func icon(_ step: GitJourneyStep) -> ImageResource {
    if step.tone == .done { return .check }
    switch step.id {
    case .uncommitted: return .fileEdit
    case .local: return .commit
    case .pushed: return .upload
    case .pr: return .pr
    case .merge: return .merge
    }
  }
}

/// The kit's tick box: a blue rounded square with a white check, an empty ring, or a dash for some.
struct TickBox: View {
  let on: Bool
  var partly = false

  var body: some View {
    let filled = on || partly
    RoundedRectangle(cornerRadius: 6, style: .continuous)
      .fill(filled ? Palette.control : .clear)
      .strokeBorder(filled ? .clear : Palette.lineStrong, lineWidth: 1.5)
      .frame(width: 20, height: 20)
      .overlay {
        if on {
          Image(icon: .check).font(Typography.icon(14)).foregroundStyle(.white)
        } else if partly {
          Capsule().fill(.white).frame(width: 9, height: 2)
        }
      }
      .accessibilityHidden(true)
  }
}

/// An uncommitted file's row after its tick box: its git letter, name, folder, line counts and,
/// with `bar`, five squares that weigh what was added against what was removed.
struct TickedFileRow: View {
  let file: ChangedFile
  let counts: (insertions: Int, deletions: Int)?
  var bar = false

  var body: some View {
    let deleted = file.status == .deleted
    HStack(spacing: 10) {
      ChangeLetter(status: file.status).frame(width: 14)
      Text(verbatim: FilePath.name(file.path))
        .font(Typography.scaled(15.5, relativeTo: .callout))
        .strikethrough(deleted, color: .secondary)
        .foregroundStyle(deleted ? Palette.ink3 : Palette.ink)
        .lineLimit(1)
        .layoutPriority(1)
      Text(verbatim: FilePath.folder(file.path))
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.faint)
        .lineLimit(1)
        .truncationMode(.head)
        .frame(maxWidth: .infinity, alignment: .leading)
      if let counts {
        DiffCounts(insertions: counts.insertions, deletions: counts.deletions)
        if bar { ChangeBar(insertions: counts.insertions, deletions: counts.deletions) }
      }
    }
    .frame(minHeight: 44)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// Five squares, green for the added share and red for the removed.
private struct ChangeBar: View {
  let insertions: Int
  let deletions: Int

  var body: some View {
    let total = insertions + deletions
    let added = total == 0 ? 0 : Int((5 * Double(insertions) / Double(total)).rounded())
    HStack(spacing: 2) {
      ForEach(0..<5, id: \.self) { index in
        RoundedRectangle(cornerRadius: 1.5)
          .fill(total == 0 ? Palette.line : index < added ? Palette.added : Palette.removed)
          .frame(width: 6, height: 6)
      }
    }
    .accessibilityHidden(true)
  }
}

/// The branch's pull request: number, state and when it was opened, its title, a segment per
/// check, how many passed, failed and run, the review, and the first failing check.
private struct BranchPullRequest: View {
  let pr: PullRequest
  /// Hands the failing checks to the agent; nil where the dock already offers it.
  let askToFix: (() -> Void)?
  let open: () -> Void
  @Environment(\.openURL) private var openURL

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: open) {
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 7) {
            Image(icon: PullRequestLook.icon(pr.state.rawValue)).font(Typography.icon(16))
              .foregroundStyle(PullRequestLook.color(pr.state.rawValue))
            Text(verbatim: "#\(pr.number)").fontWeight(.medium).foregroundStyle(Palette.ink)
            state
            Spacer(minLength: 0)
            Text("opened \(ArtifactTime.card(pr.createdAt))")
          }
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          Text(verbatim: pr.title)
            .font(Typography.scaled(16, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Opens the pull request")
      if pr.checks.total > 0 { checkBar.padding(.top, 11) }
      HStack(spacing: 6) {
        if pr.checks.total > 0 { tally }
        Spacer(minLength: 0)
        review
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .padding(.top, 8)
      if let run = pr.checks.runs.first(where: { $0.outcome == .failed }) {
        failing(run).padding(.top, 11)
      }
    }
    .padding(.horizontal, 14)
    .padding(.top, 12)
    .padding(.bottom, 13)
    .kitCard(padding: nil)
  }

  @ViewBuilder private var state: some View {
    switch pr.state {
    case .open: Pill("Open (state)", tone: .ok)
    case .draft: Pill("Draft")
    case .merged: Pill("Merged", tone: .merged)
    case .closed: Pill("Closed", tone: .bad)
    case .other: EmptyView()
    }
  }

  /// One segment per check, passed first, then failed, then running; many checks share three.
  private var checkBar: some View {
    let checks = pr.checks
    let parts: [(Color, Int)] = [
      (Palette.ok, checks.passed), (Palette.dangerStrong, checks.failed), (Palette.limitWarn, checks.pending),
    ]
    return HStack(spacing: 3) {
      if checks.total <= 24 {
        ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
          ForEach(0..<part.1, id: \.self) { _ in Capsule().fill(part.0).frame(height: 6) }
        }
      } else {
        GeometryReader { proxy in
          let room = max(0, GeometrySafety.nonNegativeFinite(proxy.size.width) - 6)
          HStack(spacing: 3) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
              if part.1 > 0, checks.total > 0 {
                Capsule().fill(part.0)
                  .frame(width: max(6, room * CGFloat(part.1) / CGFloat(checks.total)))
              }
            }
          }
        }
        .frame(height: 6)
      }
    }
    .accessibilityHidden(true)
  }

  private var tally: some View {
    let checks = pr.checks
    var parts: [Text] = [Text("\(Text(verbatim: "\(checks.passed)/\(checks.total)").bold()) passed")]
    if checks.failed > 0 {
      parts.append(Text("\(Text(checks.failed, format: .number).bold()) failed").foregroundStyle(Palette.danger))
    }
    if checks.pending > 0 { parts.append(Text("\(Text(checks.pending, format: .number).bold()) running")) }
    return parts.dropFirst().reduce(parts[0]) { Text("\($0) \u{00B7} \($1)") }.lineLimit(1)
  }

  @ViewBuilder private var review: some View {
    switch pr.review {
    case .approved: Pill("Approved", tone: .ok)
    case .changesRequested: Pill("Changes requested", tone: .bad)
    case .reviewRequired: Pill("Review required", tone: .warn)
    case .other, nil: EmptyView()
    }
  }

  private func failing(_ run: PullRequest.CheckRun) -> some View {
    HStack(spacing: 8) {
      Button {
        if let url = run.url.flatMap(URL.init(string:)) { openURL(url) }
      } label: {
        HStack(spacing: 8) {
          Image(icon: .xCircle).font(Typography.icon(16)).foregroundStyle(Palette.dangerStrong)
          Text("\(Text(verbatim: run.name).fontWeight(.semibold)) failed").foregroundStyle(Palette.danger).lineLimit(1)
          if let started = run.startedAt, let ended = run.completedAt, ended > started {
            Text(verbatim: Elapsed.text((ended - started) / 1000))
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if let askToFix {
        Button("Ask the agent to fix", action: askToFix).buttonStyle(.secondary(.small))
      }
    }
    .font(Typography.scaled(14, relativeTo: .subheadline))
    .padding(.leading, 10)
    .padding(.trailing, 6)
    .frame(minHeight: 40)
    .background(Palette.dangerTint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    .padding(.horizontal, -6)
  }
}

/// The branch's commits as a short tree, the newest on top: what the remote has that this branch
/// lacks, the local commits, the push line that says what only this computer has, the pushed ones
/// and where the branch left the default one.
private struct BranchTree: View {
  let status: GitStatus
  let gh: GitHubCLIState?
  @Binding var all: Bool
  let pushing: Bool
  let push: (GitNextStep.Action) -> Void
  let open: (CommitSummary) -> Void

  private enum Line: Identifiable {
    case incoming(Int)
    case commit(CommitSummary)
    case more(local: Bool, Int)
    case push
    case base(String)

    var id: String {
      switch self {
      case .incoming: "incoming"
      case .commit(let commit): commit.oid
      case .more(let local, _): local ? "more-local" : "more-pushed"
      case .push: "push"
      case .base: "base"
      }
    }
  }

  var body: some View {
    let behind = status.upstream?.behind ?? 0
    if !status.commits.isEmpty || behind > 0 {
      SectionTitle(text: Text("On this branch"), count: status.commits.count) {
        Text("newest first").fontWeight(.regular)
      }
      let lines = self.lines(behind: behind)
      VStack(spacing: 0) {
        ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
          row(line, first: index == 0, last: index == lines.count - 1)
        }
      }
      .padding(.horizontal, 20)
      .padding(.top, 2)
    }
  }

  private func lines(behind: Int) -> [Line] {
    let local = status.commits.filter { !$0.pushed }
    let pushed = status.commits.filter(\.pushed)
    let shownLocal = all ? local : Array(local.prefix(3))
    let shownPushed = all ? pushed : Array(pushed.prefix(1))
    var lines: [Line] = []
    if behind > 0 { lines.append(.incoming(behind)) }
    lines += shownLocal.map(Line.commit)
    if local.count > shownLocal.count { lines.append(.more(local: true, local.count - shownLocal.count)) }
    if status.operation == nil { lines.append(.push) }
    lines += shownPushed.map(Line.commit)
    if pushed.count > shownPushed.count { lines.append(.more(local: false, pushed.count - shownPushed.count)) }
    if let base = status.defaultBranch, status.head.branch != base { lines.append(.base(base)) }
    return lines
  }

  @ViewBuilder private func row(_ line: Line, first: Bool, last: Bool) -> some View {
    switch line {
    case .incoming(let count):
      treeRow(.gap, first: first, last: last, height: 32) {
        Text("\(count) new commits on \(remote)").foregroundStyle(Palette.ink3)
      } end: {
        Text("not pulled yet")
      }
    case .commit(let commit):
      Button {
        open(commit)
      } label: {
        treeRow(commit.pushed ? .pushed : .local, first: first, last: last, height: 40) {
          Text(verbatim: commit.subject).foregroundStyle(Palette.ink)
        } end: {
          Text(verbatim: ArtifactTime.card(commit.authoredAt)).monospacedDigit()
        }
      }
      .buttonStyle(.plain)
    case .more(let local, let count):
      Button {
        all = true
      } label: {
        treeRow(.gap, first: first, last: last, height: 32) {
          Group {
            if local { Text("\(count) more local commits") } else { Text("\(count) more pushed commits") }
          }
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
        } end: {
          EmptyView()
        }
      }
      .buttonStyle(.plain)
    case .push:
      pushLine(first: first, last: last)
    case .base(let name):
      treeRow(.base, first: first, last: last, height: 40) {
        Text("from \(name)").foregroundStyle(Palette.ink3)
      } end: {
        EmptyView()
      }
    }
  }

  private enum Dot { case local, pushed, gap, base }

  private func treeRow<Content: View, End: View>(
    _ dot: Dot, first: Bool, last: Bool, height: CGFloat, @ViewBuilder content: () -> Content,
    @ViewBuilder end: () -> End
  ) -> some View {
    HStack(spacing: 10) {
      rail(first: first, last: last).overlay { mark(dot) }
      content()
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
      end().font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
    }
    .frame(minHeight: height)
    .contentShape(Rectangle())
  }

  /// The tree's line through a row's mark column, from the first row's middle to the last's.
  private func rail(first: Bool, last: Bool) -> some View {
    VStack(spacing: 0) {
      Rectangle().fill(first ? .clear : Palette.lineStrong).frame(width: 1.5)
      Rectangle().fill(last ? .clear : Palette.lineStrong).frame(width: 1.5)
    }
    .frame(width: 20)
  }

  @ViewBuilder private func mark(_ dot: Dot) -> some View {
    switch dot {
    case .local:
      Circle().fill(Palette.app).overlay(Circle().strokeBorder(Palette.control, lineWidth: 2)).frame(
        width: 13, height: 13)
    case .pushed: Circle().fill(Palette.ink3).frame(width: 13, height: 13)
    case .gap: Circle().fill(Palette.faint).frame(width: 5, height: 5)
    case .base:
      RoundedRectangle(cornerRadius: 3.5).fill(Palette.subtle)
        .overlay(RoundedRectangle(cornerRadius: 3.5).strokeBorder(Palette.faint, lineWidth: 1.5))
        .frame(width: 13, height: 13)
    }
  }

  private var remote: String { status.pushTarget?.remote ?? status.remote?.name ?? "" }

  /// The dashed line between the local commits and the pushed ones, with its Push or Publish.
  private func pushLine(first: Bool, last: Bool) -> some View {
    let local = status.unpushedCount
    let behind = status.upstream?.behind ?? 0
    let published = status.upstream != nil
    let attention = (local > 0 || !published) && behind == 0
    let plan = status.syncPlan(gh: gh).push
    let action = plan.enabled && behind == 0 ? Self.action(plan.kind) : nil
    return HStack(spacing: 10) {
      rail(first: first, last: last)
      ZStack {
        DashLine()
          .stroke(Palette.lineStrong, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
          .frame(height: 1.5)
        HStack(spacing: 0) {
          chip(local: local, behind: behind, published: published, attention: attention)
          Spacer(minLength: 8)
          if let action {
            Button {
              push(action)
            } label: {
              HStack(spacing: 5) {
                if pushing {
                  ProgressView().controlSize(.mini)
                } else {
                  Image(icon: .arrowUp).font(Typography.icon(14))
                }
                Text(action == .push ? "Push" : action == .publishBranch ? "Publish" : "Publish…")
              }
              .foregroundStyle(Palette.primaryInk)
            }
            .buttonStyle(.secondary(.small))
            .disabled(pushing)
          }
        }
      }
    }
    .frame(height: 44)
  }

  private static func action(_ kind: GitSyncKind) -> GitNextStep.Action? {
    switch kind {
    case .push: .push
    case .publishBranch: .publishBranch
    case .publishRepo: .publishRepo
    default: nil
    }
  }

  private func chip(local: Int, behind: Int, published: Bool, attention: Bool) -> some View {
    Group {
      if status.push?.kind == "noRemote" {
        Text("No remote yet")
      } else if !published {
        Text("Not on \(remote) yet")
      } else {
        let detail: Text =
          local > 0
          ? Text("\(local) only on this computer")
          : behind > 0 ? Text("\(behind) behind") : Text("in sync")
        Text("\(Text(verbatim: remote).fontWeight(.medium)) \u{00B7} \(detail)")
      }
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(attention ? Palette.primaryInk : Palette.ink2)
    .lineLimit(1)
    .padding(.horizontal, 10)
    .frame(height: 26)
    .background {
      Capsule().fill(Palette.card)
        .overlay(Capsule().fill(attention ? Palette.control.opacity(0.07) : .clear))
        .overlay(Capsule().strokeBorder(attention ? Palette.control.opacity(0.22) : Palette.line, lineWidth: 1))
    }
  }

  private nonisolated struct DashLine: Shape {
    func path(in rect: CGRect) -> Path {
      var path = Path()
      path.move(to: CGPoint(x: 0, y: rect.midY))
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
      return path
    }
  }
}

/// The next step in the dock at the thumb: its mark and sentence, the line under it, and its one
/// main button with at most one more. A hand-off says that it only fills the composer.
private struct NextStepDock: View {
  let step: GitNextStep
  let status: GitStatus
  let busy: GitMove?
  let copied: Bool
  let perform: (GitNextStep.Action) -> Void

  var body: some View {
    let words = GitWords.words(step, status)
    let mark = GitWords.mark(step)
    AnswerDock(waiting: false) {
      HStack(spacing: 10) {
        Tile(icon: mark.icon, tone: mark.tone, size: .small)
        Text(verbatim: words.title).fontWeight(.medium).foregroundStyle(Palette.ink)
      }
    } content: {
      Text(verbatim: words.note)
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 38)
        .padding(.top, -8)
        .padding(.bottom, 2)
    } actions: {
      VStack(spacing: 0) {
        if let primary = step.primary {
          DockActions {
            button(primary, kind: .primary)
          } others: {
            if let secondary = step.secondary { button(secondary, kind: .secondary) }
          }
        }
        if [step.primary, step.secondary].contains(where: { $0.map(\.action).map(Self.handsOff) == true }) {
          HStack(spacing: 5) {
            Image(icon: .chat).font(Typography.icon(14))
            Text("Puts a sentence in the composer. Sends nothing.")
          }
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .padding(.top, 10)
        }
      }
    }
  }

  private static func handsOff(_ action: GitNextStep.Action) -> Bool {
    action == .handOffFix || action == .handOffConflicts || action == .handOffRebase
  }

  private func button(_ button: GitNextStep.Button, kind: KettuButtonStyle.Kind) -> some View {
    let running = runs(button.action)
    return Button {
      perform(button.action)
    } label: {
      HStack(spacing: 7) {
        if running {
          ProgressView().controlSize(.small)
        } else if let icon = button.action == .copyContinue && copied ? .check : GitWords.icon(button.action) {
          Image(icon: icon).font(Typography.icon(16))
        }
        Text(verbatim: GitWords.button(button, step, status, copied: copied)).lineLimit(1)
      }
    }
    .buttonStyle(.dock(kind))
    .disabled(!button.enabled || busy != nil)
  }

  private func runs(_ action: GitNextStep.Action) -> Bool {
    switch action {
    case .pull: busy == .pull
    case .push, .publishBranch: busy == .push || busy == .publish
    case .publishRepo: busy == .publish
    case .switchDefault: busy == .switchBranch
    default: false
    }
  }
}

/// "+6 \u{2212}4" in the diff's colors, a zero side left out.
struct DiffCounts: View {
  let insertions: Int
  let deletions: Int

  var body: some View {
    HStack(spacing: 6) {
      if insertions > 0 { Text(verbatim: "+\(insertions)").foregroundStyle(Palette.ok) }
      if deletions > 0 { Text(verbatim: "\u{2212}\(deletions)").foregroundStyle(Palette.dangerStrong) }
    }
    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("\(insertions) added, \(deletions) removed"))
  }
}

extension View {
  /// Presents `ChangesModel.actionError` on an open Git drawer so SwiftUI does not dismiss the
  /// drawer to show the Changes page's alert.
  fileprivate func gitActionErrorAlert(_ model: ChangesModel) -> some View {
    alert(
      "Couldn't do that",
      isPresented: Binding(get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(model.actionError ?? "")
    }
  }
}
