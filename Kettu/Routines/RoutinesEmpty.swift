import KettuKit
import SwiftUI

/// No routines yet: what a routine is and New routine, then examples on one card, each of which
/// opens New routine filled in. Nothing runs before Create.
struct RoutinesEmpty: View {
  let start: (RoutineExample?) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      TabHello(title: Text("No routines yet")) {
        Text(
          "A routine sends a prompt to an agent on a schedule, each run in a session of its own, while Tutti is open."
        )
        .lineLimit(nil)
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.top, 6)
      Button {
        start(nil)
      } label: {
        Label {
          Text("New routine")
        } icon: {
          Image(icon: .plus).font(Typography.icon(17))
        }
      }
      .buttonStyle(.primary)
      .padding(.horizontal, 20)
      .padding(.top, 14)
      SectionTitle("Start from an example")
      VStack(spacing: 0) {
        ForEach(Array(RoutineExample.all.enumerated()), id: \.element.id) { index, example in
          if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 64) }
          row(example)
        }
      }
      .raised(.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
      .padding(.horizontal, 16)
      Text("Opens New routine with these filled in. Nothing runs until you create it.")
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 32)
        .padding(.top, 10)
    }
  }

  private func row(_ example: RoutineExample) -> some View {
    HStack(spacing: 12) {
      Tile(icon: example.icon)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: example.name)
          .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: "\(example.when) · \(example.scopeText)")
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Button("Use") { start(example) }
        .buttonStyle(.secondary(.small))
        .accessibilityLabel(Text("Start from \(example.name)"))
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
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
