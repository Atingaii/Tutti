import KettuKit
import SwiftUI

/// What a question about removing a worktree is about, and what its answer does.
struct WorktreeQuestion: Identifiable {
  let id = UUID()
  let title: Text
  /// What else the answer does, or what it leaves; nil when the facts say it all.
  var note: Text?
  let path: String?
  let branch: String?
  let base: String?
  /// The worktree's own branch goes too, whatever it holds.
  var dropsBranch = false
  /// The button's words; nil for those that name what is removed.
  var confirm: Text?
  /// The computer the worktree is on.
  let host: HostModel
  let removal: WorktreeRemoval
  /// Says what was done, once the question closed.
  let done: (String) -> Void
}

/// The question about removing a worktree: what that would lose, read on its computer first, and
/// the one way to remove it the desktop would offer, with Keep. When the worktree changed since,
/// it shows the new state and asks again. Commits left without a branch are named afterwards, with
/// how to get them back.
struct WorktreeRemovalSheet: View {
  @State private var question: WorktreeQuestion
  @Environment(\.putAway) private var putAway
  @Environment(\.drawerRoom) private var room
  @State private var files: [ChangedFile]?
  @State private var stopOthers = false
  @State private var factsHeight: CGFloat = 24
  @State private var copied: String?

  init(question: WorktreeQuestion) {
    _question = State(initialValue: question)
  }

  private var removal: WorktreeRemoval { question.removal }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      (removal.removed.map { Text($0.text) } ?? question.title)
        .font(.title3.weight(.semibold))
        .lineLimit(3)
        .padding(.top, 26)
      if removal.removed == nil { place }
      // As tall as what it says, scrolling only past a long list.
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if let removed = removal.removed { outcome(removed) } else { facts }
        }
        .font(.system(size: 15))
        .foregroundStyle(Palette.ink.opacity(0.85))
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: {
          factsHeight = $0
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(height: min(factsHeight, room * 0.55))
      if removal.removed == nil, let note {
        note
          .font(.footnote)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      buttons
    }
    .padding(.horizontal, 24)
    .padding(.bottom, 8)
    .drawerHeight(.fit, fill: Palette.card)
    .task { if removal.inspected == nil { await removal.read() } }
    .task(id: removal.inspected) {
      stopOthers = false
      files = nil
      if let inspected = removal.inspected { files = await changedFiles(inspected) }
    }
  }

  /// The folder and its branch.
  private var place: some View {
    HStack(spacing: 12) {
      if let path = question.path {
        Label {
          Text(verbatim: FilePath.name(path))
        } icon: {
          Image(icon: .folder)
        }
      }
      if let branch = question.branch {
        Label {
          Text(verbatim: branch)
        } icon: {
          Image(icon: .branch)
        }
      }
    }
    .font(.system(size: 13, design: .monospaced))
    .foregroundStyle(.secondary)
    .lineLimit(1)
    .truncationMode(.middle)
  }

  /// Nothing goes while the drive is away.
  private var note: Text? {
    guard removal.inspected?.isUnreachable == true else { return question.note }
    return question.dropsBranch ? Text("The worktree is kept.") : nil
  }

  // MARK: What it holds

  @ViewBuilder private var facts: some View {
    if let error = removal.unread {
      fact(.alert, Palette.dangerStrong, Text("Couldn't check the worktree: \(error.localizedDescription)"))
    } else if let inspected = removal.inspected {
      if removal.changed {
        fact(.alert, Palette.att, Text("The worktree changed since you looked."))
      }
      if !inspected.others.isEmpty { others(inspected.others.count) }
      switch inspected.choice {
      case _ where inspected.isUnreachable:
        // Nothing is removed while the drive is away, so nothing is lost either.
        fact(.alert, Palette.att, Text("Could not be checked. Its drive may not be connected."))
      case .atStake: atStake(inspected)
      case .branch, .worktree:
        if question.dropsBranch {
          fact(.checkCircle, Palette.ok, Text("Holds nothing that is saved nowhere else"))
        } else if inspected.choice == .branch {
          fact(.checkCircle, Palette.ok, Text("Its changes are already in \(question.base ?? "")."))
        } else if inspected.branchExists {
          fact(
            .branch, .secondary, Text("Its changes aren't in \(question.base ?? "") yet, so the branch is kept."))
        }
      }
      if let failure = removal.failure {
        fact(.alert, Palette.dangerStrong, Text(failure.localizedDescription))
      }
    } else {
      HStack(spacing: 8) {
        ProgressView()
        Text("Checking the worktree…").foregroundStyle(.secondary)
      }
    }
  }

  @ViewBuilder private func others(_ count: Int) -> some View {
    fact(
      .users, .secondary,
      count == 1 ? Text("Another session still works in it.") : Text("\(count) other sessions still work in it."))
    Toggle(isOn: $stopOthers) {
      (count == 1
        ? Text("Stop it and remove the worktree anyway") : Text("Stop them and remove the worktree anyway"))
        .font(.subheadline)
    }
    .toggleStyle(SoftToggleStyle())
    .padding(.leading, 30)
  }

  @ViewBuilder private func atStake(_ inspected: WorktreeInspection) -> some View {
    let commits = inspected.commits(droppingBranch: question.dropsBranch)
    if inspected.uncommitted > 0 {
      let lost =
        inspected.uncommitted == 1 ? Text("1 uncommitted file") : Text("\(inspected.uncommitted) uncommitted files")
      fact(.alert, Palette.dangerStrong, Text("\(strong(lost)) will be lost."))
      if let files, !files.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(files.prefix(8)) { file in
            Text(verbatim: file.path).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
              .lineLimit(1).truncationMode(.head)
          }
          more(files.count - 8)
        }
        .padding(.leading, 30)
      }
    }
    if commits.lost > 0 {
      fact(.alert, Palette.dangerStrong, Text("\(strong(counted(commits.lost))) will be on no branch any more:"))
      VStack(alignment: .leading, spacing: 6) {
        ForEach(Array(commits.lostNewest.prefix(8).enumerated()), id: \.offset) { _, commit in
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: String(commit.oid.prefix(7)))
              .font(Typography.mono(12.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
            Text(verbatim: commit.subject).font(.subheadline).foregroundStyle(Palette.ink2).lineLimit(1)
          }
          .accessibilityElement(children: .combine)
        }
        more(commits.lost - min(commits.lostNewest.count, 8))
        Text(
          "They stay in the repository under \(Self.savedRefs) for \(WorktreeSavedCommits.days) days, so you can get them back."
        )
        .font(.footnote).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
      }
      .padding(.leading, 30)
    }
    if commits.onBranch > 0 {
      fact(
        .upload, Palette.control,
        commits.onBranch == 1
          ? Text("\(strong(counted(1))) isn't pushed. It stays on the branch, which is kept.")
          : Text("\(strong(counted(commits.onBranch))) aren't pushed. They stay on the branch, which is kept."))
    }
    ForEach(commits.elsewhere, id: \.self) { kept in
      fact(
        .upload, Palette.control,
        kept.count == 1
          ? Text("\(strong(counted(1))) isn't pushed. It stays on the branch \(kept.branch).")
          : Text("\(strong(counted(kept.count))) aren't pushed. They stay on the branch \(kept.branch)."))
    }
    if commits.unknown {
      fact(
        .alert, Palette.dangerStrong, Text("Part of it could not be read, so there may be more in it than this."))
    }
  }

  /// Where the host keeps commits a removal left no branch for.
  private static let savedRefs = "refs/kettu/removed"

  private func counted(_ commits: Int) -> Text { commits == 1 ? Text("1 commit") : Text("\(commits) commits") }

  private func strong(_ text: Text) -> Text { text.fontWeight(.semibold).foregroundStyle(Palette.ink) }

  @ViewBuilder private func more(_ count: Int) -> some View {
    if count > 0 { Text("and \(count) more").font(.footnote).foregroundStyle(Palette.ink3) }
  }

  private func fact(_ icon: ImageResource, _ color: Color, _ text: Text) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Image(icon: icon).font(Typography.icon(18)).foregroundStyle(color).frame(width: Typography.iconSpace(20))
      text.fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
  }

  private func changedFiles(_ inspected: WorktreeInspection) async -> [ChangedFile]? {
    guard inspected.uncommitted > 0, inspected.exists else { return nil }
    if let repositories = inspected.repositories, !repositories.isEmpty {
      var files: [ChangedFile] = []
      for entry in repositories where entry.uncommitted > 0 {
        files += (try? await question.host.client.gitChanges(entry.path)) ?? []
      }
      return files
    }
    guard let path = question.path else { return nil }
    return try? await question.host.client.gitChanges(path)
  }

  // MARK: What it left

  @ViewBuilder private func outcome(_ removed: WorktreeRemoved) -> some View {
    ForEach(removed.kept, id: \.self) { reason in fact(.folder, .secondary, Text(verbatim: reason)) }
    if !removed.saved.isEmpty {
      let count = removed.saved.reduce(0) { $0 + $1.count }
      fact(
        .clock, .secondary,
        count == 1
          ? Text("\(strong(counted(1))) can be restored for \(WorktreeSavedCommits.days) days")
          : Text("\(strong(counted(count))) can be restored for \(WorktreeSavedCommits.days) days"))
      ForEach(removed.saved, id: \.ref) { saved in
        Button {
          copy(saved.ref)
        } label: {
          HStack(spacing: 10) {
            Text(verbatim: saved.ref).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink)
              .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(icon: copied == saved.ref ? .check : .copy).font(Typography.icon(16))
              .foregroundStyle(copied == saved.ref ? Palette.ok : Palette.ink3)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 11)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Copy \(saved.ref)"))
      }
    }
  }

  /// What brings the commits back on a branch, run in a terminal on the computer.
  private func restoreCommand(_ saved: [WorktreeSavedCommits]) -> String {
    saved.enumerated().map { index, entry in
      let name = index == 0 ? "recovered" : "recovered-\(index + 1)"
      return "git -C \(ShellQuote.of(entry.repo, in: entry.repo)) branch \(name) \(entry.ref)"
    }
    .joined(separator: "\n")
  }

  private func copy(_ text: String) {
    UIPasteboard.general.string = text
    copied = text
    Task {
      try? await Task.sleep(for: .seconds(1.8))
      if copied == text { copied = nil }
    }
  }

  // MARK: The answer

  @ViewBuilder private var buttons: some View {
    VStack(spacing: 10) {
      if let removed = removal.removed {
        if !removed.saved.isEmpty {
          let command = restoreCommand(removed.saved)
          bigButton(copied == command ? Text("Copied") : Text("Copy restore command")) { copy(command) }
        }
        bigButton(Text("Done"), ink: true) { putAway() }
      } else {
        if removal.unread != nil {
          bigButton(Text("Check again"), ink: true) { Task { await removal.read() } }
        } else if let inspected = removal.inspected {
          if inspected.isUnreachable {
            bigButton(Text("Check again"), ink: true) { Task { await removal.read() } }
          }
          // A discard ends the work also while its worktree has to stay.
          if !inspected.isUnreachable || question.dropsBranch { remove(inspected) }
        }
        bigButton(Text("Keep")) { putAway() }.disabled(removal.removing)
      }
    }
  }

  private func remove(_ inspected: WorktreeInspection) -> some View {
    let ready = !removal.removing && (inspected.others.isEmpty || stopOthers)
    return bigButton(question.confirm ?? removeTitle(inspected.choice), danger: true, busy: removal.removing) {
      Task {
        await removal.answer()
        // What it left to say stays in the sheet; the rest the page says.
        guard let removed = removal.removed, removed.kept.isEmpty, removed.saved.isEmpty else { return }
        putAway()
        question.done(removed.text)
      }
    }
    .disabled(!ready)
  }

  private func removeTitle(_ choice: WorktreeInspection.Choice) -> Text {
    switch choice {
    case .branch: Text("Delete worktree and branch")
    case .worktree: Text("Delete worktree only")
    case .atStake: Text("Delete worktree")
    }
  }

  private func bigButton(
    _ title: Text, danger: Bool = false, ink: Bool = false, busy: Bool = false, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 8) {
        if busy { ProgressView() }
        title
      }
    }
    .buttonStyle(KettuButtonStyle(kind: danger ? .danger : ink ? .primary : .secondary, size: .large, fill: true))
  }
}

// MARK: - A session's worktree

extension WorktreeQuestion {
  /// The session menu's Remove worktree. The conversation stays either way.
  static func session(_ summary: SessionSummary, host: HostModel, done: @escaping (String) -> Void) -> Self {
    let worktree = summary.worktree
    let branch = worktree?.branch ?? ""
    return Self(
      title: Text("Delete worktree for \u{201C}\(summary.shownTitle)\u{201D}?"),
      note: Text("The conversation stays. While the branch remains, the next message recreates the worktree."),
      path: worktree?.path, branch: worktree?.branch, base: worktree?.base, host: host,
      removal: WorktreeRemoval {
        try await host.client.inspectWorktree(summary.id)
      } remove: { shown in
        let deleteBranch = shown.choice == .branch
        await host.endTerminals(
          in: worktree?.path, of: sessions(working: [summary.id] + shown.others, on: host))
        let next = try await host.client.removeWorktree(summary.id, deleteBranch: deleteBranch, inspected: shown)
        let text =
          next.worktree?.state == "gone"
          ? String(localized: "Removed the worktree and the branch \(branch)")
          : deleteBranch
            ? String(
              localized: "Removed the worktree. Kept the branch \(branch), since Git couldn't confirm it was merged.")
            : String(localized: "Removed the worktree of \(summary.shownTitle)")
        let kept = next.worktree?.kept ?? []
        return WorktreeRemoved(
          text: kept.isEmpty ? text : String(localized: "Part of the worktree of \(branch) was kept"),
          kept: kept.map(\.reason), saved: next.worktree?.saved ?? [])
      }, done: done)
  }

  /// These sessions and their sub-sessions at any depth.
  private static func sessions(working ids: [String], on host: HostModel) -> Set<String> {
    var users = Set(ids)
    var grew = true
    while grew {
      grew = false
      for summary in host.summaries.values
      where summary.parentId.map(users.contains) == true && !users.contains(summary.id) {
        users.insert(summary.id)
        grew = true
      }
    }
    return users
  }
}

extension HostModel {
  /// Ends the terminals open in a folder and those of the sessions working in it, as the desktop
  /// does before it removes the folder.
  func endTerminals(in path: String?, of sessions: Set<String> = []) async {
    guard terminalAllowed, let path else { return }
    let terminals = TerminalClient(channel: terminalChannel)
    for terminal in (try? await terminals.list()) ?? []
    where terminal.exitCode == nil && (terminal.projectPath == path || sessions.contains(terminal.sessionId ?? "")) {
      try? await terminals.kill(terminal.id)
    }
  }
}
