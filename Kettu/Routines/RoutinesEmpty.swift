import KettuKit
import SwiftUI

/// No routines yet: what a routine is, then examples that open New routine filled in. Nothing
/// runs before Create.
struct RoutinesEmpty: View {
  let start: (RoutineExample?) -> Void

  var body: some View {
    VStack(spacing: 0) {
      DeskNote(Text("A routine sends a prompt to an agent on a schedule, while Tutti is open on the computer."))
      DeskHeader(Text("Start from one"))
      DeskCard {
        ForEach(RoutineExample.all) { example in
          Button {
            start(example)
          } label: {
            DeskRow(
              Text(verbatim: example.name), icon: example.icon,
              note: Text(verbatim: "\(example.when) · \(example.scopeText)")
            ) { DeskChevron() }
          }
        }
        Button {
          start(nil)
        } label: {
          DeskRow(Text("Write your own"), icon: .edit) { DeskChevron() }
        }
      }
      .buttonStyle(DeskPressStyle())
    }
  }
}

/// An example routine the empty page offers, with what it fills into New routine.
struct RoutineExample: Hashable, Identifiable {
  let id: String
  let name: String
  let prompt: String
  let icon: ImageResource
  let schedule: Schedule
  let scope: PermissionScope

  /// When it runs, as its line says it.
  var when: String { RoutineFormat.words(schedule, short: true) }

  var scopeText: String {
    let level = RoutineFormat.levelName(scope.level)
    return scope.web ? String(localized: "\(level) · web") : level
  }

  static var all: [RoutineExample] {
    let read = PermissionScope(level: .read, web: false)
    return [
      RoutineExample(
        id: "triage", name: String(localized: "Morning triage"),
        prompt: String(
          localized:
            "Summarize the issues and pull requests opened or updated since the last run, and flag anything urgent."
        ),
        icon: .inbox, schedule: .weekly(days: [1, 2, 3, 4, 5], time: "09:00"), scope: read),
      RoutineExample(
        id: "tests", name: String(localized: "Nightly test sweep"),
        prompt: String(localized: "Run the full test suite and explain each failure with its likely cause."),
        icon: .test, schedule: .weekly(days: Array(0...6), time: "02:00"),
        scope: PermissionScope(level: .commands, web: false)),
      RoutineExample(
        id: "dependencies", name: String(localized: "Dependency audit"),
        prompt: String(
          localized: "Check the dependencies for updates and known vulnerabilities, and say which ones matter."),
        icon: .package, schedule: .weekly(days: [1], time: "08:30"), scope: PermissionScope(level: .read, web: true)),
      RoutineExample(
        id: "review", name: String(localized: "Weekly review"),
        prompt: String(localized: "Summarize what changed in the project this week and what is still open."),
        icon: .book, schedule: .weekly(days: [0], time: "20:00"), scope: read),
    ]
  }
}
