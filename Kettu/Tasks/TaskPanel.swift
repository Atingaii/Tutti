import KettuKit
import SwiftUI

/// What a task's panel button opens: its worktree's files and changes, and the documents its steps
/// handed in.
enum TaskPanel: String, Identifiable, CaseIterable, Hashable {
  case files, changes, documents

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .files: "Files"
    case .changes: "Changes"
    case .documents: "Documents"
    }
  }

  var icon: ImageResource {
    switch self {
    case .files: .folder
    case .changes: .sourceCode
    case .documents: .doc
    }
  }

  /// The session panel's part with the same summary, for the panel button's dot.
  var sessionPanel: SessionPanel {
    switch self {
    case .files: .files
    case .changes: .changes
    case .documents: .artifacts
    }
  }
}

/// The page a task's panel item pushes: the session panel's own pages in the task's worktree,
/// through the session of its step at work, or the list of documents.
struct TaskPanelPage: View {
  let panel: TaskPanel
  let model: TaskPageModel
  let session: SessionModel?
  @Environment(AppModel.self) private var app

  private var worktree: String? { model.summary.map { $0.worktreePath ?? $0.projectPath } }

  var body: some View {
    Group {
      switch panel {
      case .files:
        if let session, let worktree {
          FilesPage(session: session, projectPath: worktree, mentions: false)
        }
      case .changes:
        if let session, let worktree { ChangesPage(session: session, projectPath: worktree) }
      case .documents:
        documentsList
      }
    }
    .toolbarVisibility(.hidden, for: .tabBar)
  }

  /// The documents handed in, newest first, each at the version its round handed in.
  static func documents(_ view: TaskView?) -> [RoundView] {
    (view?.rounds ?? []).filter { $0.document != nil }.reversed()
  }

  private var documentsList: some View {
    let rounds = Self.documents(model.view)
    return List {
      ForEach(rounds) { round in
        if let document = round.document, let view = model.view {
          Button {
            app.openDocument(of: TaskRef(hostId: model.host.id, taskId: model.taskId), roundId: round.id)
          } label: {
            Row(
              title: Text(document.title),
              note: Text("\(TaskWords.step(view, round.stepId)) · Round \(round.n) · Version \(document.version)")
            ) {
              Bubble {
                Image(icon: .doc).font(Typography.icon(14)).foregroundStyle(Palette.control)
              }
            }
          }
          .buttonStyle(.plain)
          .plainRow()
        }
      }
    }
    .plainList()
    .overlay {
      if rounds.isEmpty {
        ContentUnavailableView {
          Label("No documents yet", image: .doc)
        } description: {
          Text("The documents the task's steps hand in show here.")
        }
      }
    }
    .kettuNavigationTitle(Text("Documents"))
    .navigationBarTitleDisplayMode(.inline)
  }
}
