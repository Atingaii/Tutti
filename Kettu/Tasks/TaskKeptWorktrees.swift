import KettuKit
import SwiftUI

/// The worktrees of parallel branches an ended task left on disk, a row each: its branch, what
/// keeps it there, where it is, and Delete.
struct TaskKeptWorktrees: View {
  let kept: [TaskKeptWorktree]
  let connected: Bool
  let remove: (TaskKeptWorktree) -> Void

  var body: some View {
    VStack(spacing: 0) {
      ForEach(kept) { worktree in
        if worktree.id != kept.first?.id { DrawerLine(inset: 14) }
        row(worktree)
      }
    }
    .hairlineCard(radius: 18)
    .padding(.horizontal, 16)
  }

  private func row(_ worktree: TaskKeptWorktree) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Text(verbatim: worktree.branch)
          .font(Typography.mono(14.5, relativeTo: .callout)).foregroundStyle(Palette.ink)
          .lineLimit(1).truncationMode(.middle)
        Text(verbatim: TaskWords.holds(worktree.holds).joined(separator: " · "))
          .font(.system(size: 13)).foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
        Text(verbatim: worktree.path)
          .font(.system(size: 12)).foregroundStyle(Palette.ink3)
          .lineLimit(1).truncationMode(.middle)
      }
      Spacer(minLength: 0)
      // What could not be read is looked at again first; nothing there can be removed unseen.
      Button(worktree.isUnchecked ? "Check again" : "Delete…") { remove(worktree) }
        .buttonStyle(KettuButtonStyle(kind: worktree.isUnchecked ? .secondary : .danger, size: .small))
        .disabled(!connected)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
  }
}

/// On the Flowchart of an ended task: how many worktrees it left, which opens them.
struct TaskKeptPill: View {
  let count: Int
  let open: () -> Void

  var body: some View {
    Button(action: open) {
      HStack(spacing: 7) {
        Image(icon: .folder).font(Typography.icon(15)).foregroundStyle(Palette.ink2)
        TaskWords.kept(count).font(.system(size: 15)).tracking(-0.2).foregroundStyle(Palette.ink).lineLimit(1)
          .minimumScaleFactor(0.8)
        Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
      }
      .padding(.leading, 13)
      .padding(.trailing, 10)
      .frame(height: 38)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .kettuGlass(in: Capsule(), interactive: true)
  }
}

extension TaskWords {
  /// "2 worktrees were kept".
  static func kept(_ count: Int) -> Text { Text("\(count) worktrees were kept") }

  /// Why a worktree stays, a reason each; each names its repository when there are several.
  static func holds(_ holds: [WorktreeHold]) -> [String] {
    let several = Set(holds.map(\.path)).count > 1
    return holds.map { hold in
      let why =
        switch hold.why {
        case .uncommitted:
          (hold.count ?? 1) == 1
            ? String(localized: "1 uncommitted file") : String(localized: "\(hold.count ?? 1) uncommitted files")
        case .unpushed: String(localized: "\(hold.count ?? 1) commits not pushed or merged")
        case .unknown: String(localized: "Could not be checked. Its drive may not be connected.")
        case .failed: String(localized: "Could not be removed: \(hold.message ?? "")")
        }
      return several ? String(localized: "\(FilePath.name(hold.repo)): \(why)") : why
    }
  }
}
