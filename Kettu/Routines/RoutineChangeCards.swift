import KettuKit
import SwiftUI

/// Confirmation card proposed by an agent to create, update, delete, or run a routine.
/// In a session that answers in the dock the card says what is asked; inside a sub-session
/// (where `answersInDock` is false) it shows the routine's fields and confirm/decline buttons inline.
struct RoutineChangeCard: View {
  let entry: RoutineChangeEntry
  let model: SessionModel
  @Environment(\.answersInDock) private var answersInDock
  @Environment(AppModel.self) private var app
  @State private var busy: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 9) {
        Image(icon: .routines)
          .font(Typography.icon(19))
          .foregroundStyle(entry.action == .delete ? Palette.dangerStrong : Palette.ink2)
          .padding(.top, 2)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 1) {
          title
            .threadFont(16, .semibold, relativeTo: .callout)
            .foregroundStyle(Palette.ink)
          who
            .threadFont(14, relativeTo: .subheadline)
            .foregroundStyle(Palette.threadMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 14)
      .padding(.top, 13)
      .padding(.bottom, answersInDock && entry.routineId == nil ? 14 : 10)

      if let routineId = entry.routineId {
        Button {
          app.open(.routine(hostId: model.host.id, routineId: routineId))
        } label: {
          HStack(spacing: 4) {
            Text("View in Routines")
            Image(icon: .chevronRight).font(Typography.icon(12))
          }
          .threadFont(13, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.control)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.bottom, answersInDock ? 13 : 10)
      }

      if !answersInDock {
        RoutineChangeDock(entry: entry, host: model.host)
          .padding(.horizontal, 12)
          .padding(.bottom, 12)
        CardRule()
        AnswerButtons(answers: answers, busy: busy) { item in
          busy = item.id
          Task {
            await model.answerRoutineChange(entry.id, decision: item.id == "confirm" ? .confirm : .decline)
            busy = nil
          }
        }
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(true)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Routine change request"))
  }

  private var title: Text {
    switch entry.action {
    case .create: Text("New routine")
    case .update: Text("Change routine")
    case .delete: Text("Delete routine")
    case .run: Text("Run routine now")
    }
  }

  private var who: Text {
    let agent = model.agentName
    let computer = model.host.displayName
    switch entry.action {
    case .create: return Text("\(agent) wants to create a routine on \(computer)")
    case .update: return Text("\(agent) wants to change a routine on \(computer)")
    case .delete: return Text("\(agent) wants to delete a routine on \(computer)")
    case .run: return Text("\(agent) wants to run a routine on \(computer) now")
    }
  }

  private var answers: [AnswerButtons.Answer] {
    let confirm: (title: String, icon: ImageResource) =
      switch entry.action {
      case .create: (String(localized: "Create"), .check)
      case .update: (String(localized: "Change"), .check)
      case .delete: (String(localized: "Delete"), .trash)
      case .run: (String(localized: "Run"), .play)
      }
    return [
      .init(id: "decline", title: String(localized: "Don’t"), look: .deny),
      .init(id: "confirm", title: confirm.title, look: .allow, icon: confirm.icon),
    ]
  }
}

/// Structured routine settings and diffs shown inside the approval dock or inline card.
struct RoutineChangeDock: View {
  let entry: RoutineChangeEntry
  let host: HostModel
  @State private var promptExpanded = false

  private enum Field: Hashable {
    case name
    case enabled
    case schedule
    case project
    case agent
    case scope
    case permissionMode
    case allowSubsessions
    case timeLimit
  }

  private struct Row: Identifiable {
    let field: Field
    let from: String?
    let to: String
    let danger: Bool
    var id: Field { field }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      DockFacts {
        ForEach(rows) { row in
          DockFact(label: label(for: row.field), width: 86, compact: true) {
            rowValue(row)
          }
        }
        if showPrompt {
          DockFact(label: Text("Prompt"), width: 86, compact: true) {
            promptValue
          }
        }
      }
      if let note = footerNote {
        note
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .lineSpacing(2)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 4)
      }
    }
  }

  @ViewBuilder private func rowValue(_ row: Row) -> some View {
    if let from = row.from {
      let oldText = Text(verbatim: from).strikethrough(color: Palette.ink3).foregroundStyle(Palette.ink3)
      let arrow = Text(verbatim: " → ").foregroundStyle(Palette.ink3)
      let newText = Text(verbatim: row.to)
        .fontWeight(.medium)
        .foregroundStyle(row.danger ? Palette.dangerStrong : Palette.ink)
      Text("\(oldText)\(arrow)\(newText)")
        .fixedSize(horizontal: false, vertical: true)
    } else if row.field == .agent {
      HStack(spacing: 5) {
        AgentMark(entry.routine.agentId, size: 14)
        Text(verbatim: row.to).fixedSize(horizontal: false, vertical: true)
      }
    } else {
      Text(verbatim: row.to)
        .fontWeight(row.field == .name ? .medium : .regular)
        .foregroundStyle(row.danger ? Palette.dangerStrong : Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  @ViewBuilder private var promptValue: some View {
    VStack(alignment: .leading, spacing: 4) {
      if promptChanged, let prior = entry.before?.prompt, !prior.isEmpty {
        Text(verbatim: prior)
          .strikethrough(color: Palette.ink3)
          .foregroundStyle(Palette.ink3)
          .lineLimit(promptExpanded ? nil : 3)
          .fixedSize(horizontal: false, vertical: true)
      }
      if !entry.routine.prompt.isEmpty {
        Text(verbatim: entry.routine.prompt)
          .lineLimit(promptExpanded ? nil : 3)
          .fixedSize(horizontal: false, vertical: true)
      }
      if promptIsLong {
        Button {
          promptExpanded.toggle()
        } label: {
          Text(promptExpanded ? "Show less" : "Show all")
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.control)
        }
        .buttonStyle(.plain)
      }
    }
  }

  private var fields: [Field] {
    switch entry.action {
    case .create:
      [.name, .schedule, .project, .agent, .scope, .permissionMode, .allowSubsessions, .timeLimit]
    case .update:
      [.name, .enabled, .schedule, .project, .agent, .scope, .permissionMode, .allowSubsessions, .timeLimit]
    case .delete:
      [.name, .schedule, .project, .agent]
    case .run:
      [.name, .scope, .permissionMode, .allowSubsessions]
    }
  }

  private var rows: [Row] {
    var out: [Row] = []
    for field in fields {
      if entry.before == nil {
        if field == .permissionMode && entry.routine.permissionMode == nil { continue }
        if field == .allowSubsessions && entry.routine.allowSubsessions != true { continue }
      }
      let to = words(for: field, routine: entry.routine)
      let from = entry.before.map { words(for: field, routine: $0) }
      if entry.before != nil && field != .name && from == to { continue }
      out.append(
        Row(
          field: field,
          from: from == to ? nil : from,
          to: to,
          danger: field == .permissionMode && entry.routine.permissionMode == .fullAccess))
    }
    return out
  }

  private var promptChanged: Bool {
    entry.before != nil && entry.before?.prompt != entry.routine.prompt
  }

  private var showPrompt: Bool {
    guard entry.action == .create || promptChanged else { return false }
    return !entry.routine.prompt.isEmpty || !(entry.before?.prompt.isEmpty ?? true)
  }

  private var promptIsLong: Bool {
    let current = entry.routine.prompt
    let prior = promptChanged ? (entry.before?.prompt ?? "") : ""
    return current.count > 120 || current.contains("\n") || prior.count > 120 || prior.contains("\n")
  }

  private var footerNote: Text? {
    switch entry.action {
    case .delete:
      if let sessions = entry.sessions, sessions > 0 {
        return Text("Its \(sessions) run sessions are deleted with it.")
      }
      return Text("It has no run sessions.")
    case .run:
      return Text("It takes one of the \(Routine.workingRuns) slots for runs that work at once.")
    case .create, .update:
      return nil
    }
  }

  private func label(for field: Field) -> Text {
    switch field {
    case .name: Text("Name")
    case .enabled: Text("State")
    case .schedule: Text("Schedule")
    case .project: Text("Project")
    case .agent: Text("Agent")
    case .scope: Text("Permissions")
    case .permissionMode: Text("Session permission mode")
    case .allowSubsessions: Text("Sub-sessions")
    case .timeLimit: Text("Time limit")
    }
  }

  private func words(for field: Field, routine: RoutineChangeEntry.CardFields) -> String {
    switch field {
    case .name:
      return routine.name
    case .enabled:
      return routine.enabled ? String(localized: "On") : String(localized: "Off")
    case .schedule:
      return RoutineFormat.words(routine.schedule)
    case .project:
      return routine.projectPath.map(host.projectName) ?? String(localized: "No project")
    case .agent:
      return [host.agentName(routine.agentId), routine.model, routine.effort]
        .compactMap(\.self)
        .filter { !$0.isEmpty }
        .joined(separator: " · ")
    case .scope:
      let level = RoutineFormat.levelName(routine.scope.level)
      let web = routine.scope.web ? String(localized: "uses the web") : String(localized: "no web")
      return "\(level) · \(web)"
    case .permissionMode:
      switch routine.permissionMode {
      case .ask?: return String(localized: "Ask")
      case .acceptEdits?: return String(localized: "Accept edits")
      case .auto?: return String(localized: "Auto")
      case .fullAccess?: return String(localized: "Full access")
      case .other(let value)?: return value
      case nil: return String(localized: "Follow scope above")
      }
    case .allowSubsessions:
      return routine.allowSubsessions == true ? String(localized: "Allowed") : String(localized: "Not allowed")
    case .timeLimit:
      return RoutineFormat.minutes(routine.timeLimitMinutes)
    }
  }
}

/// Settled single-line summary for an answered, expired, or ended `routine_change` card.
struct RoutineChangeLine: View {
  let entry: RoutineChangeEntry
  let model: SessionModel
  @Environment(AppModel.self) private var app

  var body: some View {
    HStack(spacing: 7) {
      Image(icon: mark.icon)
        .font(Typography.icon(14))
        .foregroundStyle(mark.color)
        .frame(width: Typography.iconSpace(14))
        .accessibilityHidden(true)
      words.lineLimit(1).truncationMode(.tail)
      Spacer(minLength: 8)
      if let device = model.otherDevice(entry.device) {
        Text(verbatim: device).threadFont(13, relativeTo: .footnote).lineLimit(1).fixedSize()
      }
      if let routineId = openRoutineId {
        Button {
          app.open(.routine(hostId: model.host.id, routineId: routineId))
        } label: {
          HStack(spacing: 3) {
            Text("Open").fontWeight(.medium)
            Image(icon: .chevronRight).font(Typography.icon(12))
          }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.control)
        .fixedSize()
      }
    }
    .threadFont(13.5, relativeTo: .footnote)
    .foregroundStyle(Palette.threadMuted)
    .frame(minHeight: 24)
  }

  private var openRoutineId: String? {
    guard case .done(let routineId)? = entry.outcome, entry.action != .delete, !routineId.isEmpty else { return nil }
    return routineId
  }

  private var mark: (icon: ImageResource, color: Color) {
    switch entry.outcome {
    case .done?: (.checkCircle, Palette.ok)
    case .failed?: (.xCircle, Palette.dangerStrong)
    default: (.xCircle, Palette.threadFaint)
    }
  }

  private var words: Text {
    let name = Text(verbatim: entry.routine.name).fontWeight(.medium).foregroundStyle(Palette.threadText)
    let notes = Text(verbatim: notesText.map { " · \($0)" }.joined())
    let phrase: Text =
      if case .done? = entry.outcome {
        switch entry.action {
        case .create: Text("Created the routine \(name)")
        case .update: Text("Changed the routine \(name)")
        case .delete: Text("Deleted the routine \(name)")
        case .run: Text("Started a run of \(name)")
        }
      } else {
        switch entry.action {
        case .create: Text("Didn’t create the routine \(name)")
        case .update: Text("Didn’t change the routine \(name)")
        case .delete: Text("Didn’t delete the routine \(name)")
        case .run: Text("Didn’t run the routine \(name)")
        }
      }
    return Text("\(phrase)\(notes)")
  }

  private var notesText: [String] {
    switch entry.outcome {
    case .expired?: [String(localized: "no answer in time")]
    case .ended?: [String(localized: "the turn ended first")]
    case .failed(let message)? where !message.isEmpty: [message]
    default: []
    }
  }
}

/// Opens a single routine's page pushed directly from a session thread card or settled line.
struct RoutineRouteView: View {
  let host: HostModel
  let routineId: String
  @Environment(\.dismiss) private var dismiss
  @State private var store = RoutinesStore()

  var body: some View {
    RoutinePage(store: store, host: host, routineId: routineId) { dismiss() }
      .task(id: host.state.isConnected) {
        guard host.state.isConnected else { return }
        await store.follow(host)
      }
  }
}
