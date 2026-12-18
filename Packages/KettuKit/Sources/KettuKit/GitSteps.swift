import Foundation

// How far a branch is on its way to a merge, the one step to take next, and what Pull and Push
// offer, by the desktop's own table (`src/renderer/src/features/git/next-step.ts`, `sync.ts`), so
// the phone offers the user what the desktop offers.

/// What the GitHub CLI on the host can do; nil while it is not known.
public typealias GitHubCLIState = GitTools.GitHub.State

/// Why Pull or Push cannot run, or the next step's button with it.
public enum GitSyncReason: String, Hashable, Sendable {
  case noBranch, operation, noRemote, noUpstream, nothingToPush, diverged, ghMissing, ghSignedOut
  case unknownRemote, localUpstream, otherName
  /// A pull request waits for the branch to be pushed first.
  case pushFirst
}

/// The operations that move a branch to or from its remote.
public enum GitSyncKind: String, Hashable, Sendable {
  case fetch, pull, push, publishBranch, publishRepo
}

public struct GitSyncButton: Hashable, Sendable {
  public var kind: GitSyncKind
  /// The commits it moves, when known.
  public var count: Int
  public var enabled: Bool
  /// It is the thing to do next.
  public var next: Bool
  public var reason: GitSyncReason?
}

/// Pull and Push for a repository's state.
public struct GitSyncPlan: Hashable, Sendable {
  public var pull: GitSyncButton
  public var push: GitSyncButton
}

/// One of the five steps from uncommitted work to a merge.
public struct GitJourneyStep: Hashable, Sendable, Identifiable {
  public enum ID: String, Hashable, Sendable {
    case uncommitted, local, pushed, pr, merge
  }

  /// Untouched, waiting on the user, next, done, failed, or merged.
  public enum Tone: Hashable, Sendable {
    case todo, hold, now, done, fail, merged
  }

  public enum Label: Hashable, Sendable {
    case uncommitted, conflicts, local, toPull, pushed, remote, pr, merge, merged
    case prNumber(Int)
  }

  /// The line under the step's name; a step without one shows a dash.
  public enum Note: Hashable, Sendable {
    case files(Int)
    case commits(Int)
    case published, notPublished, signIn, installGh, passed, draft, closed, open, ready
    case checkFailed(name: String)
    case checksPassed(passed: Int, total: Int)
    /// When, as a time since 1970 in milliseconds.
    case at(Double)
  }

  public var id: ID
  public var tone: Tone
  /// The number its dot shows; nil shows the step's icon.
  public var count: Int?
  public var label: Label
  public var note: Note?
}

/// The one step to take next, with at most two buttons.
public struct GitNextStep: Hashable, Sendable {
  public enum Kind: String, Hashable, Sendable {
    case conflicts, `continue`, commit, noBranch, publishRepo, blocked, diverged, pull, push, publishBranch
    case createPr, fixChecks, waiting, merge, merged, closed, upToDate
  }

  public enum Action: String, Hashable, Sendable {
    case commit, commitAndPush, handOffConflicts, copyContinue, handOffRebase, pull, push, publishBranch
    case publishRepo, createPr, openCompare, handOffFix, openPr, mergeOnGitHub, switchDefault
  }

  public enum Tone: Hashable, Sendable {
    case primary, danger, warning, success, merged, quiet
  }

  public struct Button: Hashable, Sendable {
    public var action: Action
    public var enabled: Bool = true
    public var reason: GitSyncReason?
    /// A count its label names, such as the commits a push sends.
    public var count: Int = 0
  }

  /// What the card's words name.
  public struct Values: Hashable, Sendable {
    public var count = 0
    public var insertions = 0
    public var deletions = 0
    public var number = 0
    public var name = ""
    public var upstream = ""
    public var base = ""
    public var remote = ""
    /// For a commit: `checks` when the pull request's checks failed, `unpublished` on a new branch.
    public var context = ""
    public var approved = false
  }

  public var kind: Kind
  /// Picks the words where one kind says more than one thing.
  public var variant: String?
  public var tone: Tone
  /// The operation a stop or a conflict belongs to.
  public var operation: GitStatus.Operation.Kind?
  public var values = Values()
  public var primary: Button?
  public var secondary: Button?
}

/// Why an open pull request cannot merge yet, in the fewest words.
public enum GitWaitingReason: String, Hashable, Sendable {
  case draft, conflicts, checks, review, changes, blocked
}

extension GitStatus {
  /// Files with changes in the working tree, conflicts included.
  public var changeCount: Int {
    changes.staged + changes.unstaged + changes.untracked + changes.conflicted
  }

  /// The commits only this computer has: those past the upstream, or all of an unpublished branch.
  public var unpushedCount: Int { upstream?.ahead ?? commits.count }

  /// Where a push or a branch publish goes, when it goes anywhere.
  public var pushTarget: GitPushTarget? { push?.kind == "remote" ? push : nil }

  /// The command that carries on a stopped operation, or nil when none is stopped.
  public var continueCommand: String? {
    switch operation?.kind {
    case .merge: "git merge --continue"
    case .rebase: "git rebase --continue"
    case .cherryPick: "git cherry-pick --continue"
    case .revert: "git revert --continue"
    case .other, nil: nil
    }
  }

  /// The pull request's head as GitHub names it, `owner:branch` from a fork, or nil when the
  /// branch is not on GitHub yet or is the base itself.
  public var pullRequestHead: String? {
    guard let base = remote?.github, let target = pushTarget, target.setUpstream != true,
      let github = target.github, let branch = target.branch
    else { return nil }
    let sameRepo = github.owner == base.owner && github.repo == base.repo
    if sameRepo && branch == defaultBranch { return nil }
    return sameRepo ? branch : "\(github.owner):\(branch)"
  }

  /// GitHub's page for opening a pull request from the branch, or nil when it is not on GitHub.
  public var compareURL: URL? {
    guard let github = remote?.github, let head = pullRequestHead, let defaultBranch else { return nil }
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    func encode(_ part: some StringProtocol) -> String {
      String(part).addingPercentEncoding(withAllowedCharacters: allowed) ?? String(part)
    }
    let branch = head.split(separator: ":", omittingEmptySubsequences: false).map(encode).joined(separator: ":")
    return URL(
      string: "https://github.com/\(github.owner)/\(github.repo)/compare/\(encode(defaultBranch))...\(branch)?expand=1"
    )
  }

  /// A push or publish that would land straight on the default branch, which asks first.
  public func pushesToDefault(_ kind: GitSyncKind) -> Bool {
    guard kind == .push || kind == .publishBranch, let target = pushTarget, let defaultBranch else { return false }
    return target.branch == defaultBranch
  }

  /// Pull and Push, as the desktop's branch popover offers them.
  public func syncPlan(gh: GitHubCLIState?) -> GitSyncPlan {
    func off(_ kind: GitSyncKind, _ reason: GitSyncReason, _ count: Int = 0) -> GitSyncButton {
      GitSyncButton(kind: kind, count: count, enabled: false, next: false, reason: reason)
    }
    func on(_ kind: GitSyncKind, _ count: Int) -> GitSyncButton {
      GitSyncButton(kind: kind, count: count, enabled: true, next: true, reason: nil)
    }
    // Before the detached head, which a rebase leaves until it is finished.
    if operation != nil || changes.conflicted > 0 {
      return GitSyncPlan(pull: off(.pull, .operation), push: off(.push, .operation))
    }
    guard !head.detached, head.branch != nil, head.oid != nil, let push else {
      return GitSyncPlan(pull: off(.pull, .noBranch), push: off(.push, .noBranch))
    }
    if push.kind == "noRemote" {
      guard gh == .ready else {
        return GitSyncPlan(
          pull: off(.pull, .noRemote), push: off(.publishRepo, gh == .signedOut ? .ghSignedOut : .ghMissing))
      }
      return GitSyncPlan(pull: off(.pull, .noRemote), push: on(.publishRepo, 0))
    }
    // Pull stays on with nothing known to pull, since a pull fetches first.
    let pull: GitSyncButton =
      if let upstream {
        if upstream.ahead > 0 && upstream.behind > 0 {
          off(.pull, .diverged, upstream.behind)
        } else if upstream.behind == 0 {
          GitSyncButton(kind: .pull, count: 0, enabled: true, next: false, reason: nil)
        } else {
          on(.pull, upstream.behind)
        }
      } else {
        off(.pull, .noUpstream)
      }
    guard push.kind == "remote" else {
      return GitSyncPlan(pull: pull, push: off(.push, GitSyncReason(rawValue: push.kind) ?? .unknownRemote))
    }
    if push.setUpstream == true { return GitSyncPlan(pull: pull, push: on(.publishBranch, commits.count)) }
    guard let upstream, upstream.name == "\(push.remote ?? "")/\(push.branch ?? "")" else {
      // A push past the upstream, to a fork: nothing tells how far ahead it is.
      return GitSyncPlan(pull: pull, push: GitSyncButton(kind: .push, count: 0, enabled: true, next: false))
    }
    if upstream.ahead > 0 && upstream.behind > 0 {
      return GitSyncPlan(pull: pull, push: off(.push, .diverged, upstream.ahead))
    }
    if upstream.behind > 0 { return GitSyncPlan(pull: pull, push: off(.push, .nothingToPush)) }
    if upstream.ahead > 0 { return GitSyncPlan(pull: pull, push: on(.push, upstream.ahead)) }
    return GitSyncPlan(pull: pull, push: off(.push, .nothingToPush))
  }

  /// The five steps from uncommitted work to a merge, each with what it holds.
  public func journey(pullRequest pr: PullRequest?, gh: GitHubCLIState?) -> [GitJourneyStep] {
    let dirty = changeCount
    let local = unpushedCount
    let pushed = commits.count(where: \.pushed)
    let behind = upstream?.behind ?? 0

    let first =
      changes.conflicted > 0
      ? GitJourneyStep(
        id: .uncommitted, tone: .fail, count: changes.conflicted, label: .conflicts,
        note: .files(changes.conflicted))
      : dirty > 0
        ? GitJourneyStep(id: .uncommitted, tone: .hold, count: dirty, label: .uncommitted, note: .files(dirty))
        : GitJourneyStep(id: .uncommitted, tone: .todo, label: .uncommitted)
    let second =
      local > 0
      ? GitJourneyStep(id: .local, tone: .now, count: local, label: .local, note: .commits(local))
      : GitJourneyStep(id: .local, tone: .todo, label: .local)
    let third =
      behind > 0
      ? GitJourneyStep(id: .pushed, tone: .hold, count: behind, label: .toPull, note: .commits(behind))
      : pushed > 0
        ? GitJourneyStep(id: .pushed, tone: .done, label: .pushed, note: .commits(pushed))
        : GitJourneyStep(id: .pushed, tone: .todo, label: .remote, note: upstream == nil ? .notPublished : .published)

    guard let pr else {
      let note: GitJourneyStep.Note? = gh == .signedOut ? .signIn : gh == .notInstalled ? .installGh : nil
      return [
        first, second, third, GitJourneyStep(id: .pr, tone: .todo, label: .pr, note: note),
        GitJourneyStep(id: .merge, tone: .todo, label: .merge),
      ]
    }
    let label = GitJourneyStep.Label.prNumber(pr.number)
    let checks = pr.checks
    let tally = GitJourneyStep.Note.checksPassed(passed: checks.passed, total: checks.total)
    let fourth: GitJourneyStep
    let fifth: GitJourneyStep
    switch pr.state {
    case .merged:
      fourth = GitJourneyStep(id: .pr, tone: .done, label: label, note: .passed)
      fifth = GitJourneyStep(id: .merge, tone: .merged, label: .merged, note: .at(pr.mergedAt ?? pr.updatedAt))
    case .closed:
      fourth = GitJourneyStep(id: .pr, tone: .todo, label: label, note: .closed)
      fifth = GitJourneyStep(id: .merge, tone: .todo, label: .merge)
    default:
      if pr.state == .draft {
        fourth = GitJourneyStep(id: .pr, tone: .todo, label: label, note: .draft)
      } else {
        switch checks.state {
        case .failing:
          fourth = GitJourneyStep(
            id: .pr, tone: .fail, label: label, note: .checkFailed(name: pr.failingRuns.first ?? ""))
        case .pending: fourth = GitJourneyStep(id: .pr, tone: .hold, label: label, note: tally)
        case .passing: fourth = GitJourneyStep(id: .pr, tone: .done, label: label, note: tally)
        case .none: fourth = GitJourneyStep(id: .pr, tone: .done, label: label, note: .open)
        }
      }
      fifth =
        pr.readyToMerge
        ? GitJourneyStep(id: .merge, tone: .now, label: .merge, note: .ready)
        : GitJourneyStep(id: .merge, tone: .todo, label: .merge)
    }
    return [first, second, third, fourth, fifth]
  }

  /// The one step to take, by the order of the desktop's table: the first that applies.
  public func nextStep(pullRequest pr: PullRequest?, gh: GitHubCLIState?) -> GitNextStep {
    typealias Step = GitNextStep
    let plan = syncPlan(gh: gh)

    if changes.conflicted > 0 || operation != nil {
      let stopped = operation?.kind
      if changes.conflicted > 0 {
        var values = Step.Values()
        values.count = changes.conflicted
        return Step(
          kind: .conflicts, tone: .danger, operation: stopped, values: values,
          primary: Step.Button(action: .handOffConflicts),
          secondary: operation != nil ? Step.Button(action: .copyContinue) : nil)
      }
      return Step(kind: .continue, tone: .warning, operation: stopped, primary: Step.Button(action: .copyContinue))
    }

    let dirty = changeCount
    if dirty > 0 {
      let target = pushTarget
      let diverged = plan.push.reason == .diverged
      var values = Step.Values()
      values.count = dirty
      values.insertions = changes.insertions
      values.deletions = changes.deletions
      values.context =
        pr?.state == .open && pr?.checks.state == .failing ? "checks" : target?.setUpstream == true ? "unpublished" : ""
      values.name = pr?.failingRuns.first ?? ""
      return Step(
        kind: .commit, variant: target?.setUpstream == true ? "publish" : nil, tone: .primary, values: values,
        primary: Step.Button(action: .commit),
        secondary: target.map { _ in
          Step.Button(action: .commitAndPush, enabled: !diverged, reason: diverged ? .diverged : nil)
        })
    }

    if head.detached || head.branch == nil || head.oid == nil || push == nil {
      return Step(kind: .noBranch, variant: head.detached ? "detached" : "unborn", tone: .quiet)
    }

    if plan.push.kind == .publishRepo {
      return Step(
        kind: .publishRepo, tone: .primary,
        primary: Step.Button(action: .publishRepo, enabled: plan.push.enabled, reason: plan.push.reason))
    }

    if let upstream, upstream.ahead > 0 && upstream.behind > 0 {
      var values = Step.Values()
      values.upstream = upstream.name
      return Step(
        kind: .diverged, tone: .warning, values: values, primary: Step.Button(action: .handOffRebase),
        secondary: Step.Button(action: .pull, enabled: false, reason: .diverged, count: upstream.behind))
    }
    if let upstream, upstream.behind > 0 {
      var values = Step.Values()
      values.count = upstream.behind
      values.upstream = upstream.name
      return Step(
        kind: .pull, tone: .primary, values: values,
        primary: Step.Button(action: .pull, enabled: plan.pull.enabled, count: upstream.behind))
    }

    if plan.push.kind != .push && plan.push.kind != .publishBranch {
      var values = Step.Values()
      values.upstream = upstream?.name ?? ""
      return Step(kind: .blocked, variant: plan.push.kind.rawValue, tone: .warning, values: values)
    }

    if plan.push.kind == .publishBranch {
      if commits.isEmpty { return afterSync(pr, gh) }
      var values = Step.Values()
      values.count = commits.count
      values.remote = pushTarget?.remote ?? ""
      return Step(
        kind: .publishBranch, tone: .primary, values: values,
        primary: Step.Button(action: .publishBranch, enabled: plan.push.enabled, reason: plan.push.reason))
    }

    if let upstream, upstream.ahead > 0 {
      let offerPr =
        pr == nil && remote?.github != nil && gh == .ready && defaultBranch != nil && head.branch != defaultBranch
      var values = Step.Values()
      values.count = upstream.ahead
      values.remote = pushTarget?.remote ?? ""
      values.number = pr?.number ?? 0
      return Step(
        kind: .push,
        variant: offerPr ? "pr" : pr.map { $0.state == .open || $0.state == .draft } == true ? "updatesPr" : nil,
        tone: .primary, values: values,
        primary: Step.Button(
          action: .push, enabled: plan.push.enabled, reason: plan.push.reason, count: upstream.ahead),
        secondary: offerPr ? Step.Button(action: .createPr, enabled: false, reason: .pushFirst) : nil)
    }

    return afterSync(pr, gh)
  }

  /// What the pull request, or the lack of one, asks next, once the branch itself is in sync.
  private func afterSync(_ pr: PullRequest?, _ gh: GitHubCLIState?) -> GitNextStep {
    typealias Step = GitNextStep
    if let pr {
      let open = Step.Button(action: .openPr)
      var values = Step.Values()
      values.number = pr.number
      values.base = pr.base
      switch pr.state {
      case .merged:
        if let defaultBranch, head.branch != defaultBranch {
          values.base = defaultBranch
          return Step(
            kind: .merged, tone: .merged, values: values, primary: Step.Button(action: .switchDefault), secondary: open)
        }
        values.base = defaultBranch ?? pr.base
        return Step(kind: .merged, tone: .merged, values: values, primary: open)
      case .closed:
        return Step(kind: .closed, tone: .quiet, primary: open)
      default: break
      }
      if pr.checks.state == .failing {
        values.count = pr.checks.failed
        values.name = pr.failingRuns.first ?? ""
        return Step(
          kind: .fixChecks, tone: .danger, values: values, primary: Step.Button(action: .handOffFix), secondary: open)
      }
      if pr.readyToMerge {
        values.count = pr.checks.passed
        values.approved = pr.review == .approved
        return Step(
          kind: .merge, tone: .success, values: values, primary: Step.Button(action: .mergeOnGitHub), secondary: open)
      }
      return Step(kind: .waiting, variant: pr.waitingReason.rawValue, tone: .quiet, values: values, primary: open)
    }

    if remote?.github != nil, pullRequestHead != nil, let defaultBranch {
      var values = Step.Values()
      values.base = defaultBranch
      if gh == .ready {
        return Step(
          kind: .createPr, tone: .primary, values: values, primary: Step.Button(action: .createPr),
          secondary: Step.Button(action: .openCompare))
      }
      return Step(
        kind: .createPr, variant: gh == .signedOut ? "signedOut" : "noGh", tone: .primary, values: values,
        primary: Step.Button(action: .openCompare))
    }
    var values = Step.Values()
    values.upstream = upstream?.name ?? ""
    return Step(kind: .upToDate, variant: upstream == nil ? "empty" : "synced", tone: .success, values: values)
  }
}

extension PullRequest {
  /// The names of the checks that failed, as the pull request lists them.
  public var failingRuns: [String] { checks.runs.filter { $0.outcome == .failed }.map(\.name) }

  /// Open, with nothing failing, nothing pending, no conflicts and no review that blocks it.
  public var readyToMerge: Bool {
    state == .open && (checks.state == .passing || checks.state == .none) && mergeable == .clean
      && review != .reviewRequired && review != .changesRequested
  }

  /// Why it cannot merge yet.
  public var waitingReason: GitWaitingReason {
    if state == .draft { return .draft }
    if mergeable == .conflicting { return .conflicts }
    if checks.state == .pending { return .checks }
    if review == .reviewRequired { return .review }
    if review == .changesRequested { return .changes }
    return .blocked
  }
}
