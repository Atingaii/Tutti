import KettuKit
import SwiftUI

/// The desktop's words for the progress line, the next step and its hand-offs to the agent.
enum GitWords {
  static func operation(_ kind: GitStatus.Operation.Kind?) -> String {
    switch kind {
    case .merge: String(localized: "Merge")
    case .rebase: String(localized: "Rebase")
    case .cherryPick: String(localized: "Cherry-pick")
    case .revert: String(localized: "Revert")
    case .other, nil: String(localized: "The operation")
    }
  }

  static func label(_ label: GitJourneyStep.Label) -> String {
    switch label {
    case .uncommitted: String(localized: "Changes")
    case .conflicts: String(localized: "Conflicts")
    case .local: String(localized: "Not pushed")
    case .toPull: String(localized: "To pull")
    case .pushed: String(localized: "Pushed")
    case .remote: String(localized: "Remote")
    case .pr: String(localized: "PR")
    case .prNumber(let number): String(localized: "PR #\(number)")
    case .merge: String(localized: "Merge")
    case .merged: String(localized: "Merged")
    }
  }

  static func note(_ note: GitJourneyStep.Note?) -> String {
    switch note {
    case nil: "\u{2014}"
    case .files(let count): String(localized: "\(count) files")
    case .commits(let count): String(localized: "\(count) commits")
    case .published: String(localized: "Published")
    case .notPublished: String(localized: "Not published")
    case .signIn: String(localized: "Sign in")
    case .installGh: String(localized: "Needs gh")
    case .passed: String(localized: "Passed")
    case .draft: String(localized: "Draft")
    case .closed: String(localized: "Closed")
    case .open: String(localized: "Open (state)")
    case .ready: String(localized: "Ready")
    case .checkFailed(let name): String(localized: "\(name) failed")
    case .checksPassed(let passed, let total): String(localized: "\(passed)/\(total) passed")
    case .at(let ms): ArtifactTime.card(ms)
    }
  }

  /// The step's sentence and the line under it.
  static func words(_ step: GitNextStep, _ status: GitStatus) -> (title: String, note: String) {
    let v = step.values
    let operation = operation(step.operation)
    switch step.kind {
    case .conflicts:
      return (
        step.operation != nil
          ? String(localized: "\(operation) stopped on \(v.count) conflicting files")
          : String(localized: "\(v.count) files have conflicts"),
        String(localized: "Resolve them and carry on. Tutti doesn't merge changes for you.")
      )
    case .continue:
      return (
        String(localized: "\(operation) is waiting to continue"),
        String(localized: "The conflicts are resolved. Continue it from the terminal.")
      )
    case .commit:
      let counts = v.insertions + v.deletions > 0 ? "+\(v.insertions) \u{2212}\(v.deletions)" : ""
      let context =
        v.context == "checks"
        ? String(localized: "\(v.name) failed on the pull request, push the fix with it")
        : v.context == "unpublished" ? String(localized: "new branch, not pushed yet") : ""
      let note = [counts, context].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
      return (
        String(localized: "Commit \(v.count) changed files"),
        note.isEmpty ? String(localized: "Not committed yet") : note
      )
    case .noBranch:
      return step.variant == "detached"
        ? (String(localized: "Detached HEAD"), String(localized: "Check out a branch to pull or push."))
        : (String(localized: "No commits yet"), String(localized: "The first commit starts the branch."))
    case .publishRepo:
      let note =
        switch step.primary?.reason {
        case .ghMissing: String(localized: "Install the GitHub CLI to publish this repository to GitHub.")
        case .ghSignedOut:
          String(localized: "Sign in to the GitHub CLI with gh auth login to publish this repository.")
        default: String(localized: "Publish creates a GitHub repository and pushes this branch.")
        }
      return (String(localized: "Publish this repository to GitHub"), note)
    case .blocked:
      let note =
        switch step.variant {
        case "localUpstream":
          String(localized: "The branch tracks a branch of this repository, so a push has nowhere to go.")
        case "otherName":
          String(
            localized:
              "The branch tracks \(v.upstream), which has another name, so git would not push it; push from the terminal, naming where it goes."
          )
        default:
          String(
            localized:
              "This repository has several remotes and none is set for this branch; push from the terminal, naming the remote."
          )
        }
      return (String(localized: "This branch can't be pushed from here"), note)
    case .diverged:
      return (
        String(localized: "This branch and \(v.upstream) have each moved on"),
        String(localized: "Pull only fast-forwards and push never forces, so rebase or merge first.")
      )
    case .pull:
      return (
        String(localized: "Pull \(v.count) new commits"),
        String(localized: "\(v.upstream) has commits this branch doesn't.")
      )
    case .push:
      let note =
        switch step.variant {
        case "pr": String(localized: "Push first, then open a pull request.")
        case "updatesPr": String(localized: "Pull request #\(v.number) updates with the push.")
        default: String(localized: "They are only on this computer.")
        }
      return (String(localized: "Push \(v.count) commits to \(v.remote)"), note)
    case .publishBranch:
      return (
        String(localized: "Publish the branch to \(v.remote)"),
        String(localized: "\(v.count) commits are only on this computer.")
      )
    case .createPr:
      return (
        String(localized: "Create a pull request"),
        step.variant == nil
          ? String(localized: "Open one into \(v.base) to get checks and a review.")
          : String(localized: "Open one into \(v.base) on GitHub.")
      )
    case .fixChecks:
      return (
        v.count > 1 ? String(localized: "\(v.count) checks failed") : String(localized: "The \(v.name) check failed"),
        v.count > 1
          ? String(localized: "Pull request #\(v.number) can't merge until they pass.")
          : String(localized: "Pull request #\(v.number) can't merge until it passes.")
      )
    case .waiting:
      switch GitWaitingReason(rawValue: step.variant ?? "") {
      case .draft:
        return (
          String(localized: "The pull request is a draft"), String(localized: "Mark it ready for review on GitHub.")
        )
      case .conflicts:
        return (
          String(localized: "Conflicts with \(v.base)"), String(localized: "They need resolving before it can merge.")
        )
      case .checks:
        return (String(localized: "Waiting for checks"), String(localized: "It can merge once they pass."))
      case .review:
        return (String(localized: "Waiting for a review"), String(localized: "It can merge once it is approved."))
      case .changes:
        return (
          String(localized: "Changes were requested"),
          String(localized: "Address them, then ask for another review.")
        )
      case .blocked, nil:
        return (
          String(localized: "The pull request can't merge yet"),
          String(localized: "Open it on GitHub to see what blocks it.")
        )
      }
    case .merge:
      let parts = [
        v.count > 0 ? String(localized: "\(v.count) checks passed") : nil,
        v.approved ? String(localized: "approved") : nil,
        String(localized: "no conflicts with \(v.base)"),
      ]
      return (String(localized: "Ready to merge"), parts.compactMap(\.self).joined(separator: " \u{00B7} "))
    case .merged:
      return (
        String(localized: "Merged into \(v.base)"), String(localized: "This branch's work is in \(v.base).")
      )
    case .closed:
      return (String(localized: "The pull request was closed"), String(localized: "It was closed without merging."))
    case .upToDate:
      return (
        String(localized: "All up to date"),
        step.variant == "synced"
          ? String(localized: "Up to date with \(v.upstream).")
          : String(localized: "Changes you make on \(status.head.branch ?? "") show up here.")
      )
    }
  }

  static func button(_ button: GitNextStep.Button, _ step: GitNextStep, _ status: GitStatus, copied: Bool) -> String {
    let v = step.values
    switch button.action {
    case .commit: return String(localized: "Commit…")
    case .commitAndPush:
      return step.variant == "publish"
        ? String(localized: "Commit and publish branch") : String(localized: "Commit and push")
    case .handOffConflicts: return String(localized: "Ask the agent to resolve")
    case .handOffRebase: return String(localized: "Ask the agent to rebase")
    case .handOffFix: return String(localized: "Ask the agent to fix")
    case .copyContinue:
      return copied ? String(localized: "Copied") : String(localized: "Copy \(status.continueCommand ?? "")")
    case .pull:
      return button.count > 0 && step.kind == .diverged
        ? String(localized: "Pull \(button.count)") : String(localized: "Pull")
    case .push: return String(localized: "Push \(button.count) commits")
    case .publishBranch: return String(localized: "Publish branch")
    case .publishRepo: return String(localized: "Publish…")
    case .createPr: return String(localized: "Create pull request…")
    case .openCompare: return String(localized: "Open on GitHub")
    case .openPr:
      return step.kind == .merged
        ? String(localized: "View pull request")
        : step.kind == .merge ? String(localized: "Open pull request") : String(localized: "Open on GitHub")
    case .mergeOnGitHub: return String(localized: "Merge on GitHub")
    case .switchDefault: return String(localized: "Switch to \(v.base)")
    }
  }

  static func icon(_ action: GitNextStep.Action) -> ImageResource? {
    switch action {
    case .commit: nil
    case .commitAndPush, .push, .publishBranch, .publishRepo: .arrowUp
    case .handOffConflicts, .handOffRebase, .handOffFix: .magic
    case .copyContinue: .copy
    case .pull: .arrowDown
    case .createPr: .pr
    case .openCompare, .openPr, .mergeOnGitHub: .external
    case .switchDefault: .branch
    }
  }

  /// The step's mark and its tone on the dock's tile.
  static func mark(_ step: GitNextStep) -> (icon: ImageResource, tone: Tone?) {
    let icon: ImageResource =
      switch step.kind {
      case .conflicts, .continue, .blocked: .alert
      case .commit: .commit
      case .noBranch, .diverged: .branch
      case .publishRepo, .publishBranch: .upload
      case .pull: .arrowDown
      case .push: .arrowUp
      case .createPr: .pr
      case .fixChecks: .xCircle
      case .waiting: .clock
      case .merge, .upToDate: .checkCircle
      case .merged: .merge
      case .closed: .prClosed
      }
    let tone: Tone? =
      switch step.tone {
      case .primary: .blue
      case .danger: .bad
      case .warning: .warn
      case .success: .ok
      case .merged: .merged
      case .quiet: nil
      }
    return (icon, tone)
  }

  /// The sentence a hand-off puts in the composer.
  static func handOff(_ action: GitNextStep.Action, _ status: GitStatus, _ pr: PullRequest?, _ files: [ChangedFile])
    -> String?
  {
    let branch = status.head.branch ?? ""
    switch action {
    case .handOffFix:
      guard let pr else { return nil }
      let names = pr.failingRuns
      if names.count > 1 {
        let checks = names.prefix(4).joined(separator: ", ")
        return String(
          localized:
            "These checks failed on pull request #\(pr.number): \(checks). Please read their logs and fix them.")
      }
      return String(
        localized:
          "The \(names.first ?? "") check failed on pull request #\(pr.number). Please read its log and fix it.")
    case .handOffConflicts:
      let conflicted = files.filter { $0.status == .conflicted }
      let named = conflicted.prefix(5).map(\.path).joined(separator: ", ")
      let more = conflicted.count - min(conflicted.count, 5)
      let list = named + (more > 0 ? String(localized: " and \(more) more") : "")
      guard let kind = status.operation?.kind else {
        return list.isEmpty
          ? String(localized: "\(branch) has conflicts. Please resolve them.")
          : String(localized: "\(branch) has conflicts in \(list). Please resolve them.")
      }
      let operation = handOffOperation(kind)
      return list.isEmpty
        ? String(localized: "The \(operation) on \(branch) stopped on conflicts. Please resolve them and continue.")
        : String(
          localized: "The \(operation) on \(branch) stopped on conflicts in \(list). Please resolve them and continue.")
    case .handOffRebase:
      let upstream = status.upstream?.name ?? ""
      return String(
        localized:
          "\(branch) and \(upstream) have each gained commits. Please rebase \(branch) onto \(upstream) and resolve any conflicts."
      )
    default:
      return nil
    }
  }

  private static func handOffOperation(_ kind: GitStatus.Operation.Kind) -> String {
    switch kind {
    case .merge: String(localized: "merge (operation)")
    case .rebase: String(localized: "rebase (operation)")
    case .cherryPick: String(localized: "cherry-pick (operation)")
    case .revert: String(localized: "revert (operation)")
    case .other: String(localized: "operation")
    }
  }
}
