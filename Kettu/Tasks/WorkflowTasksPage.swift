import KettuKit
import SwiftUI

/// Every computer's workflow tasks: what needs you, what runs, what stopped and what finished.
struct WorkflowTasksPage: View {
  @Environment(AppModel.self) private var app
  /// Finished tasks past the newest few.
  @State private var showingAll = false

  private static let few = 9

  var body: some View {
    let lines = TaskLine.all(app, on: app.hosts)
    let groups = Dictionary(grouping: lines, by: \.stand)
    let waiting = app.requests.tasks(on: app.hosts)
    ScrollView {
      LazyVStack(spacing: 0) {
        if lines.isEmpty {
          empty
        } else {
          section("Needs you", groups[.needsYou], tone: .fox)
          section("Running", groups[.running])
          section("Stopped", groups[.stopped])
          finished(groups[.finished] ?? [])
        }
      }
      .padding(.top, lines.isEmpty ? 0 : -8)
      .padding(.bottom, 24)
      .frame(maxWidth: 700)
      .frame(maxWidth: .infinity)
    }
    .deskGround()
    .kettuNavigationTitle(Text("Workflow tasks"), subtitle: subtitle, ground: Palette.desk)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          app.startNewSession()
        } label: {
          Image(icon: .plus)
        }
        .accessibilityLabel("New task")
      }
    }
    .task(id: app.requests.views.key(waiting)) { await app.requests.views.refresh(waiting) }
  }

  private var subtitle: Text {
    app.hosts.count == 1 ? Text(verbatim: app.hosts[0].displayName) : Text("All computers")
  }

  @ViewBuilder private func section(_ title: LocalizedStringKey, _ lines: [TaskLine]?, tone: Tone? = nil) -> some View {
    if let lines, !lines.isEmpty {
      DeskHeader(Text(title), count: lines.count, tone: tone)
      DeskCard { ForEach(lines) { TaskListRow(line: $0, naming: app.hosts.count > 1) } }
    }
  }

  @ViewBuilder private func finished(_ lines: [TaskLine]) -> some View {
    if !lines.isEmpty {
      let shown = showingAll ? lines : Array(lines.prefix(Self.few))
      DeskHeader(Text("Finished"), count: lines.count) {
        if lines.count > shown.count { DeskLink(Text("See all")) { showingAll = true } }
      }
      DeskCard { ForEach(shown) { TaskListRow(line: $0) } }
    }
  }

  @ViewBuilder private var empty: some View {
    if !app.hosts.isEmpty && app.hosts.allSatisfy({ $0.isOffline }) {
      DeskBlank(
        icon: .workflowSquare, title: Text("No computer is online"),
        text: Text("Tasks show here once one is back."))
    } else {
      DeskBlank(
        icon: .workflowSquare, title: Text("No tasks yet"),
        text: Text("Start a session with a workflow and its steps show here.")
      ) {
        Button("New session") { app.startNewSession() }.buttonStyle(.primary)
      }
    }
  }
}
