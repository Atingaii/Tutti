import KettuKit
import SwiftUI

/// Target for presenting the Fork worktree choice sheet (`g3-session/fork.html`).
struct ForkChoiceTarget: Identifiable, Hashable {
  let id = UUID()
  /// Reply agent entry ID when forking from a specific reply; nil when forking the whole session.
  let entryId: String?
}

/// Choice sheet presented when forking from a reply or the session title menu (`g3-session/fork.html`):
/// `Fork in a new worktree` vs `Fork in the same worktree`, explaining where the new session opens.
struct ForkChoiceSheet: View {
  let model: SessionModel
  let target: ForkChoiceTarget
  let forked: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var busyMode: ForkWorktreeMode?
  @State private var errorText: String?

  private var projectName: String {
    if model.summary?.scratch == true { return String(localized: "No project") }
    guard let path = model.projectPath else { return String(localized: "this project") }
    return model.host.projectName(path)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(target.entryId == nil ? "Fork session" : "Fork from here")
          .font(Typography.navTitle)
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 0)
        SheetCloseButton()
      }
      .padding(.leading, 20)
      .padding(.trailing, 16)
      .padding(.top, 18)
      .padding(.bottom, 12)

      VStack(spacing: 0) {
        choiceRow(
          mode: .new,
          icon: .branch,
          title: "Fork in a new worktree",
          subtitle: "Its own folder and a new branch"
        )
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 50)
        choiceRow(
          mode: .same,
          icon: .folder,
          title: "Fork in the same worktree",
          subtitle: "Shares this session’s folder and branch"
        )
      }
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
      .padding(.horizontal, 16)

      if let errorText {
        HStack(spacing: 6) {
          Image(icon: .alert).font(Typography.icon(14)).foregroundStyle(Palette.dangerStrong)
          Text(verbatim: errorText)
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.dangerStrong)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
      }

      Text(
        target.entryId == nil
          ? "A new session in \(projectName) on \(model.host.displayName), with this conversation so far. It opens when it is ready."
          : "A new session in \(projectName) on \(model.host.displayName), with the conversation up to this reply. It opens when it is ready."
      )
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 20)
      .padding(.top, 12)
      .padding(.bottom, 20)
    }
    .background(Palette.app)
    .presentationDetents([.height(310), .large])
    .presentationDragIndicator(.visible)
  }

  private func choiceRow(
    mode: ForkWorktreeMode, icon: ImageResource, title: LocalizedStringKey, subtitle: LocalizedStringKey
  ) -> some View {
    Button {
      runFork(mode)
    } label: {
      HStack(spacing: 12) {
        Image(icon: icon)
          .font(Typography.icon(19))
          .foregroundStyle(Palette.ink2)
          .frame(width: 24)
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text(subtitle)
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        }
        Spacer(minLength: 8)
        if busyMode == mode {
          ProgressView().controlSize(.small)
        } else {
          Image(icon: .chevronRight)
            .font(Typography.icon(14))
            .foregroundStyle(Palette.faint)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(busyMode != nil || !model.host.state.isConnected)
  }

  private func runFork(_ mode: ForkWorktreeMode) {
    busyMode = mode
    errorText = nil
    Task {
      defer { busyMode = nil }
      do {
        let created = try await model.host.client.forkSession(model.id, entryId: target.entryId, worktree: mode)
        dismiss()
        forked(created.id)
      } catch let error as HostRequestError where error.code == "invalid_params" {
        // Fallback for older hosts that don't accept the `worktree` parameter yet.
        if let id = await model.host.fork(model.id, entryId: target.entryId) {
          dismiss()
          forked(id)
        } else {
          errorText = model.host.words(for: error)
        }
      } catch {
        errorText = model.host.words(for: error)
      }
    }
  }
}

/// Environment hook allowing reply footers (`TurnFooter`) to open the Fork choice menu on `SessionScreen`.
private struct ForkFromReplyKey: EnvironmentKey {
  nonisolated(unsafe) static let defaultValue: ((String) -> Void)? = nil
}

extension EnvironmentValues {
  var forkFromReply: ((String) -> Void)? {
    get { self[ForkFromReplyKey.self] }
    set { self[ForkFromReplyKey.self] = newValue }
  }
}
