import KettuKit
import SwiftUI

/// What removing a project from Kettu costs, said before it goes: its sessions leave Kettu, the
/// running ones stop, and the folder stays on the computer.
enum ProjectRemoval {
  /// Its sessions in Kettu: every top-level one, archived or not.
  static func sessions(_ host: HostModel, _ path: String) -> [SessionSummary] {
    host.summaries.values.filter { $0.projectPath == path && $0.parentId == nil && !$0.scratch }
  }

  /// What removing stops, when the host can say.
  static func stopping(_ host: HostModel, _ path: String) async -> [RunningWork] {
    let running = sessions(host, path).filter { $0.status.isRunning }.map(\.id)
    return running.isEmpty ? [] : ((try? await host.client.runningWork(running)) ?? [])
  }

  /// The sessions that leave Kettu, the running ones that stop, and that the folder stays.
  static func message(_ host: HostModel, _ path: String, stopping: [RunningWork]) -> String {
    let sessions = sessions(host, path)
    let count = sessions.count
    let running = sessions.filter { $0.status.isRunning }
    var parts: [String] = []
    if count > 0 { parts.append(String(localized: "Its \(count) sessions leave Tutti.")) }
    let named = stopping.compactMap { work in work.title ?? host.summaries[work.sessionId]?.title }
    if !named.isEmpty {
      let list = named.prefix(3).formatted(.list(type: .and))
      parts.append(
        named.count == 1
          ? String(localized: "\(list) is running and stops.") : String(localized: "\(list) are running and stop."))
    } else if !running.isEmpty {
      parts.append(String(localized: "\(running.count) running sessions stop."))
    }
    let stay = String(localized: "The folder and its files stay on \(host.displayName).")
    return parts.isEmpty ? stay : parts.joined(separator: " ") + "\n\n" + stay
  }
}

extension View {
  /// Once `asking` turns on, names what removing `project` stops and asks before `remove` runs.
  func removeProjectConfirmation(
    _ asking: Binding<Bool>, host: HostModel, project: Project?, remove: @escaping () -> Void
  ) -> some View {
    modifier(RemoveProjectConfirmation(asking: asking, host: host, project: project, remove: remove))
  }
}

private struct RemoveProjectConfirmation: ViewModifier {
  @Binding var asking: Bool
  let host: HostModel
  let project: Project?
  let remove: () -> Void
  /// What the alert says, made once it is asked for: every row of a list has one of these.
  @State private var message = ""
  @State private var shown = false

  func body(content: Content) -> some View {
    content
      .onChange(of: asking) { _, now in
        guard now, let project else { return }
        Task {
          let stopping = await ProjectRemoval.stopping(host, project.path)
          message = ProjectRemoval.message(host, project.path, stopping: stopping)
          asking = false
          shown = true
        }
      }
      .alert(Text("Remove \(project?.name ?? "")?"), isPresented: $shown) {
        Button("Cancel", role: .cancel) {}
        Button("Remove", role: .destructive, action: remove)
      } message: {
        Text(verbatim: message)
      }
  }
}
