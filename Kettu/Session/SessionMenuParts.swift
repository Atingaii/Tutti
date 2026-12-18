import KettuKit
import SwiftUI

/// The command that resumes the session in its harness's own CLI, run from its folder, quoted for
/// the host's shell by the path's form; nil for a harness without one, or an added agent, whose
/// CLI reads another configuration folder.
enum ResumeCommand {
  static func of(_ summary: SessionSummary) -> String? {
    guard let id = summary.acpSessionId, !summary.agentId.contains("~") else { return nil }
    let folder = summary.folder
    let windows = folder.range(of: #"^[a-zA-Z]:[\\/]"#, options: .regularExpression) != nil || folder.hasPrefix("\\\\")
    let quote: (String) -> String = windows ? quoteWindows : quotePosix
    // cmd's cd keeps the shell's drive and refuses a network path; pushd does neither.
    let cd = "\(windows ? "pushd" : "cd") \(quote(folder)) && "
    switch summary.agentId {
    case "claude-code": return "\(cd)claude --resume \(quote(id))"
    case "codex": return "\(cd)codex resume \(quote(id))"
    default: return nil
    }
  }

  private static func quotePosix(_ arg: String) -> String {
    arg.range(of: #"^[\w@%+=:,./-]+$"#, options: .regularExpression) != nil
      ? arg : "'\(arg.replacingOccurrences(of: "'", with: "'\\''"))'"
  }

  private static func quoteWindows(_ arg: String) -> String {
    arg.range(of: #"^[\w@%+=:,./\\-]+$"#, options: .regularExpression) != nil
      ? arg : "\"\(arg.replacingOccurrences(of: "\"", with: "\"\""))\""
  }
}

extension SessionSummary {
  /// Its pull requests for the menu: the host's list, or the one older hosts name.
  var menuPullRequests: [SessionPullRequest] {
    if let prs, !prs.isEmpty { return prs }
    guard let pr, let found = URL(string: pr.url).flatMap(GitHubReference.init(link:)) else { return [] }
    return [
      SessionPullRequest(
        url: pr.url, owner: found.owner, repo: found.repo, number: pr.number, state: pr.state, failing: false)
    ]
  }
}

/// The session menu's Pull requests level: one row each, its state's icon in GitHub's color, its
/// repository and number, opening its card.
struct PullRequestsMenu: View {
  let prs: [SessionPullRequest]
  var maxHeight: CGFloat? = nil
  let back: () -> Void
  let open: (SessionPullRequest) -> Void

  init(
    prs: [SessionPullRequest],
    maxHeight: CGFloat? = nil,
    back: @escaping () -> Void,
    open: @escaping (SessionPullRequest) -> Void
  ) {
    self.prs = prs
    self.maxHeight = maxHeight
    self.back = back
    self.open = open
  }

  var body: some View {
    MenuCard(maxHeight: maxHeight) {
      ForEach(prs) { pr in
        let state = pr.state ?? "open"
        let color = pr.state == nil ? Color.secondary : PullRequestLook.color(state)
        Button {
          open(pr)
        } label: {
          HStack(alignment: .top, spacing: 9) {
            Image(icon: PullRequestLook.icon(state))
              .font(Typography.icon(18))
              .foregroundStyle(color)
              .frame(width: Typography.iconSpace(18))
              .padding(.top, 2)
            VStack(alignment: .leading, spacing: 1) {
              Text(verbatim: "#\(pr.number)").font(.system(size: 14.5, weight: .medium)).foregroundStyle(Palette.ink)
              Text(
                "\(Text(verbatim: pr.state.map(PullRequestLook.stateName) ?? "").foregroundStyle(color))  \(pr.owner)/\(pr.repo)"
              )
              .font(.system(size: 12.5))
              .foregroundStyle(.secondary)
              .lineLimit(1)
            }
            Spacer(minLength: 0)
            if pr.failing {
              Image(icon: .xCircle).font(Typography.icon(13)).foregroundStyle(Palette.dangerStrong)
                .accessibilityLabel("A check failed")
            }
          }
          .padding(.horizontal, 9)
          .padding(.vertical, 6)
          .contentShape(Rectangle())
        }
        .buttonStyle(MenuCardRowStyle())
      }
    } header: {
      MenuBack(title: Text("Pull requests"), action: back)
      MenuRule()
    }
  }
}

/// Remove worktree: what removing it would lose, checked on the computer first, and the one way
/// to remove it the desktop would offer, with Keep. The conversation stays either way.
struct RemoveWorktreeSheet: View {
  let host: HostModel
  let summary: SessionSummary
  let done: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var inspected: WorktreeInspection?
  @State private var files: [ChangedFile]?
  @State private var readError: String?
  @State private var failure: String?
  @State private var conflict = false
  @State private var stopOthers = false
  @State private var busy = false
  @State private var factsHeight: CGFloat = 24
  @State private var height: CGFloat = 0

  private var worktree: SessionWorktree? { summary.worktree }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Remove the worktree?").font(.title3.weight(.semibold)).padding(.top, 26)
      if let worktree {
        HStack(spacing: 12) {
          Label {
            Text(verbatim: FilePath.name(worktree.path))
          } icon: {
            Image(icon: .folder)
          }
          Label {
            Text(verbatim: worktree.branch)
          } icon: {
            Image(icon: .branch)
          }
        }
        .font(.system(size: 13, design: .monospaced))
        .foregroundStyle(.secondary)
        .lineLimit(1)
      }
      // As tall as what it says, scrolling only past a long list of files.
      ScrollView {
        VStack(alignment: .leading, spacing: 12) { facts }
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
      .frame(height: min(factsHeight, 320))
      Text("The conversation stays. While the branch is kept, the next message makes the worktree again.")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      buttons
    }
    .padding(.horizontal, 24)
    .padding(.bottom, 8)
    .onGeometryChange(for: CGFloat.self) {
      GeometrySafety.nonNegativeFinite($0.size.height)
    } action: { measured in
      guard measured > 0, GeometrySafety.valueChangedMeaningfully(from: height, to: measured) else { return }
      height = measured
    }
    .presentationDetents([.height(GeometrySafety.detentHeight(height, minimum: 280, fallback: 280))])
    .presentationDragIndicator(.visible)
    .presentationBackground(Palette.card)
    .interactiveDismissDisabled(busy)
    .task { await inspect() }
  }

  @ViewBuilder private var facts: some View {
    if let readError {
      fact(.alert, Palette.dangerStrong, Text("Couldn't check the worktree: \(readError)"))
    } else if let inspected {
      if !inspected.others.isEmpty {
        let one = inspected.others.count == 1
        fact(
          .users, .secondary,
          one
            ? Text("Another session still works in it.")
            : Text("\(inspected.others.count) other sessions still work in it."))
        Toggle(isOn: $stopOthers) {
          (one ? Text("Stop it and remove the worktree anyway") : Text("Stop them and remove the worktree anyway"))
            .font(.subheadline)
        }
        .toggleStyle(SoftToggleStyle())
        .padding(.leading, 30)
      }
      switch inspected.choice {
      case .atStake:
        if inspected.uncommitted > 0 {
          let lost =
            inspected.uncommitted == 1
            ? Text("1 uncommitted file") : Text("\(inspected.uncommitted) uncommitted files")
          fact(
            .alert, Palette.dangerStrong,
            Text("\(lost.fontWeight(.semibold).foregroundStyle(Palette.ink)) will be lost."))
          if let files, !files.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
              ForEach(files.prefix(8)) { file in
                Text(verbatim: file.path).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(.secondary)
                  .lineLimit(1).truncationMode(.head)
              }
              if files.count > 8 {
                Text("and \(files.count - 8) more").font(.footnote).foregroundStyle(.tertiary)
              }
            }
            .padding(.leading, 30)
          }
        }
        if inspected.unpushed > 0 && !inspected.merged {
          let commits = (inspected.unpushed == 1 ? Text("1 commit") : Text("\(inspected.unpushed) commits"))
            .fontWeight(.semibold).foregroundStyle(Palette.ink)
          fact(
            .upload, Palette.control,
            inspected.unpushed == 1
              ? Text("\(commits) isn't pushed. It stays on the branch, which is kept.")
              : Text("\(commits) aren't pushed. They stay on the branch, which is kept."))
        }
      case .branch:
        fact(.checkCircle, Palette.ok, Text("Its changes are already in \(worktree?.base ?? "")."))
      case .worktree:
        if inspected.branchExists {
          fact(
            .branch, .secondary,
            Text("Its changes aren't in \(worktree?.base ?? "") yet, so the branch is kept."))
        }
      }
      if conflict {
        fact(.alert, Palette.dangerStrong, Text("The worktree changed since you looked. Check again."))
      } else if let failure {
        fact(.alert, Palette.dangerStrong, Text(failure))
      }
    } else {
      HStack(spacing: 8) {
        ProgressView()
        Text("Checking the worktree…").foregroundStyle(.secondary)
      }
    }
  }

  private func fact(_ icon: ImageResource, _ color: Color, _ text: Text) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Image(icon: icon).font(Typography.icon(18)).foregroundStyle(color).frame(width: Typography.iconSpace(20))
      text.fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
  }

  @ViewBuilder private var buttons: some View {
    let ready =
      inspected != nil && !conflict && !busy && (inspected?.others.isEmpty != false || stopOthers)
    VStack(spacing: 10) {
      if conflict || readError != nil {
        bigButton(Text("Check again"), ink: true) { Task { await inspect() } }
      } else if let inspected {
        // Clean and unshared, removing loses nothing; otherwise it reads as the risk it is.
        let risky = inspected.choice == .atStake || !inspected.others.isEmpty
        bigButton(removeTitle(inspected.choice), danger: risky, ink: !risky, busy: busy) {
          Task { await remove(deleteBranch: inspected.choice == .branch) }
        }
        .disabled(!ready)
        .opacity(ready ? 1 : 0.5)
      }
      bigButton(Text("Keep")) { dismiss() }.disabled(busy)
    }
  }

  private func removeTitle(_ choice: WorktreeInspection.Choice) -> Text {
    switch choice {
    case .branch: Text("Remove worktree and branch")
    case .worktree: Text("Remove worktree, keep branch")
    case .atStake: Text("Remove worktree")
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

  private func inspect() async {
    inspected = nil
    readError = nil
    failure = nil
    conflict = false
    stopOthers = false
    do {
      let read = try await host.client.inspectWorktree(summary.id)
      inspected = read
      if read.uncommitted > 0, read.exists, let path = worktree?.path {
        files = try? await host.client.gitChanges(path)
      }
    } catch {
      readError = error.localizedDescription
    }
  }

  /// Ends the terminals of the sessions working in it first, as the desktop does, then removes it
  /// with what the user was shown.
  private func remove(deleteBranch: Bool) async {
    guard let inspected, let worktree else { return }
    busy = true
    failure = nil
    defer { busy = false }
    let users = Self.users(of: summary.id, others: inspected.others, in: host)
    if host.terminalAllowed {
      let terminals = TerminalClient(channel: host.terminalChannel)
      for terminal in (try? await terminals.list()) ?? []
      where terminal.exitCode == nil
        && (terminal.projectPath == worktree.path || users.contains(terminal.sessionId ?? ""))
      {
        try? await terminals.kill(terminal.id)
      }
    }
    do {
      let next = try await host.client.removeWorktree(summary.id, deleteBranch: deleteBranch, inspected: inspected)
      let message =
        next.worktree?.state == "gone"
        ? String(localized: "Removed the worktree and the branch \(worktree.branch)")
        : deleteBranch
          ? String(
            localized:
              "Removed the worktree. Kept the branch \(worktree.branch), since Git couldn't confirm it was merged.")
          : String(localized: "Removed the worktree of \(summary.shownTitle)")
      dismiss()
      done(message)
    } catch let error as HostRequestError where error.code == "conflict" {
      conflict = true
    } catch {
      failure = error.localizedDescription
    }
  }

  /// The session, the others in the worktree, and their sub-sessions at any depth.
  private static func users(of id: String, others: [String], in host: HostModel) -> Set<String> {
    var users = Set([id] + others)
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
