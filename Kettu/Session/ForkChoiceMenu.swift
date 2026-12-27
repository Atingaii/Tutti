import KettuKit
import SwiftUI

/// What Fork takes along: the whole session, or up to one reply.
struct ForkChoiceTarget: Identifiable, Hashable {
  let id = UUID()
  /// Reply agent entry ID when forking from a specific reply; nil when forking the whole session.
  let entryId: String?
}

/// Where a fork works: in a worktree of its own, or in this session's.
struct ForkChoiceSheet: View {
  let model: SessionModel
  let target: ForkChoiceTarget
  let forked: (String) -> Void

  @Environment(\.putAway) private var putAway
  @State private var busyMode: ForkWorktreeMode?
  @State private var errorText: String?

  private var projectName: String {
    if model.summary?.scratch == true { return String(localized: "No project") }
    guard let path = model.projectPath else { return String(localized: "this project") }
    return model.host.projectName(path)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DrawerHead(
        title: target.entryId == nil ? Text("Fork session") : Text("Fork from here"),
        note: Text("\(projectName) on \(model.host.displayName)"))

      VStack(spacing: 0) {
        choiceRow(
          mode: .new,
          icon: .branch,
          title: "In a new worktree",
          subtitle: "Its own folder and branch"
        )
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 50)
        choiceRow(
          mode: .same,
          icon: .folder,
          title: "In the same worktree",
          subtitle: "Shares this session's folder and branch"
        )
      }
      .hairlineCard()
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

      Color.clear.frame(height: 16)
    }
    .drawerHeight(.fit)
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
        putAway()
        forked(created.id)
      } catch let error as HostRequestError where error.code == "invalid_params" {
        // Fallback for older hosts that don't accept the `worktree` parameter yet.
        if let id = await model.host.fork(model.id, entryId: target.entryId) {
          putAway()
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

/// Opens the Fork choice menu on `SessionScreen` from a reply's footer (`TurnFooter`). One session's
/// opens the same menu, so a screen drawn again does not draw every footer again.
struct ForkFromReply: Equatable {
  let sessionId: String
  let open: (String) -> Void

  func callAsFunction(_ replyId: String) { open(replyId) }

  static func == (lhs: Self, rhs: Self) -> Bool { lhs.sessionId == rhs.sessionId }
}

extension EnvironmentValues {
  @Entry var forkFromReply: ForkFromReply? = nil
}
