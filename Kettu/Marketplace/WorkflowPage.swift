import KettuHighlight
import KettuKit
import SwiftUI

/// A workflow on one computer: what it is for, its steps with who does each, what it uses and the
/// tasks that ran through it lately. Who does a step is kept in that computer's settings, never in
/// the workflow's file.
struct WorkflowPage: View {
  let host: HostModel
  let workflowId: String
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var picking: StepChoice?
  @State private var pinning: Set<String> = []
  @State private var approving = false
  @State private var notice: String?
  @State private var failure: String?
  @State private var viewingFile = false
  @State private var removing = false
  @State private var checking = false
  @State private var checked: String?
  /// What the computer keeps and how its servers are connected, for what it uses.
  @State private var kept: MarketSettings?
  @State private var connections: [String: MarketConnection] = [:]

  private var library: WorkflowLibrary { WorkflowLibrary.of(host) }

  var body: some View {
    let entry = library.entry(workflowId)
    Form {
      if let entry {
        if let about = entry.shownDescription, !about.isEmpty { lead(about) }
        if entry.awaitsApproval && entry.workflow != nil { approval(entry) }
        if !entry.problems.isEmpty { problems(entry) }
        if let workflow = entry.workflow {
          steps(entry, workflow)
          uses(workflow)
        }
        lately(entry)
        about(entry)
      } else if !library.loaded {
        FormLoadingRow().formBareRow()
      } else {
        ContentUnavailableView(
          library.error == nil ? "This workflow isn't here" : "Couldn't read the workflows", image: .flowchart,
          description: Text(library.error ?? String(localized: "It may have been deleted."))
        )
        .formBareRow()
      }
    }
    .formPage(Text(verbatim: entry?.shownName ?? ""), subtitle: Text("Workflow"))
    .toolbar {
      if let entry, !menu(entry).isEmpty {
        ToolbarItem(placement: .topBarTrailing) {
          PopButton(items: { menu(entry) }) { Image(icon: .more) }.accessibilityLabel("More")
        }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let entry, entry.awaitsApproval, entry.workflow != nil {
        approvalBar(entry)
      } else if let entry, entry.usable {
        MarketBar {
          MarketBarAction(title: Text("Run it")) { run(entry) }.disabled(!host.state.isConnected)
        }
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .task { await library.follow() }
    .task(id: host.state.isConnected) {
      guard host.state.isConnected else { return }
      async let settings = try? host.client.marketplace()
      async let links = try? host.client.marketConnections()
      kept = await settings
      connections = await links ?? [:]
    }
    .drawer(item: $picking) { choice in
      if let entry { pinSheet(choice, entry: entry) }
    }
    .sheet(isPresented: $viewingFile) {
      if let entry { WorkflowFileSheet(host: host, entry: entry).popHost() }
    }
    .confirmationDialog(
      Text("Delete \(entry?.shownName ?? "")?"), isPresented: $removing, titleVisibility: .visible
    ) {
      Button("Delete", role: .destructive) { remove() }
    } message: {
      Text("Its file and its pins are removed. Tasks already running through it carry on with their own copy.")
    }
    .alert("Couldn't change the workflow", isPresented: Binding(get: { failure != nil }, set: { _ in failure = nil })) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
    .alert(
      Text(verbatim: checked ?? ""), isPresented: Binding(get: { checked != nil }, set: { _ in checked = nil })
    ) {
      Button("OK", role: .cancel) {}
    }
  }

  private func lead(_ text: String) -> some View {
    Section {
      Text(verbatim: text).font(Typography.scaled(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .formBareRow()
    }
  }

  // MARK: Approval

  private func approval(_ entry: WorkflowEntry) -> some View {
    Section {
      Banner(tone: .warn, icon: .shield) {
        VStack(alignment: .leading, spacing: 6) {
          Text(verbatim: approvalText(entry))
          if entry.approval == .changed, entry.approvedAt != nil || entry.changedAt != nil {
            WorkflowChangedTimes(approvedAt: entry.approvedAt, changedAt: entry.changedAt, clock: host.clock)
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .opacity(0.85)
          }
          if let notice { Text(verbatim: notice).fontWeight(.medium) }
          if entry.approval == .changed, entry.file != nil {
            Button("View changes") { viewingFile = true }
              .buttonStyle(.secondary(.small))
              .padding(.top, 2)
          }
        }
      }
      .formBareRow()
    }
  }

  private func approvalText(_ entry: WorkflowEntry) -> String {
    if entry.approval == .changed {
      if case .github = entry.origin {
        return String(
          localized:
            "It changed on GitHub since you approved it. New tasks can't use it until you approve this version.")
      }
      return String(
        localized: "It changed since you approved it. New tasks can't use it until you approve this version.")
    }
    let check = String(
      localized: "Look at what each step does and the tools it uses, then approve it to start tasks with it.")
    switch entry.origin {
    case .agent(let sessionId, let agentId):
      let agent = host.harnessName(agentId)
      if let title = host.summaries[sessionId]?.title, !title.isEmpty {
        return String(localized: "\(agent) wrote it with create_workflow in the session \u{201C}\(title)\u{201D}.")
          + " " + check
      }
      return String(localized: "\(agent) wrote it with create_workflow in a session.") + " " + check
    case .github(let url):
      return String(localized: "Added from \(WorkflowFiles.githubRepo(url) ?? "GitHub") on GitHub.") + " " + check
    case .file(let name):
      return String(localized: "Added from \(name).") + " " + check
    case .community(_, let version, let handle, _):
      return String(localized: "Version \(version) from @\(handle) on the Tutti Marketplace.") + " " + check
    default:
      return String(localized: "A file put in this host's workflow folder.") + " " + check
    }
  }

  /// Delete at the left, Approve at the right, while it waits for approval.
  private func approvalBar(_ entry: WorkflowEntry) -> some View {
    MarketBar {
      Button {
        removing = true
      } label: {
        Text("Delete").foregroundStyle(Palette.danger).frame(maxWidth: .infinity)
      }
      .buttonStyle(.secondary(.large, fill: true))
      Button {
        approve(entry)
      } label: {
        ZStack {
          if approving {
            DotMatrix(phase: .chase, size: 16, tint: Palette.success)
          } else {
            HStack(spacing: 6) {
              Image(icon: .check).font(Typography.icon(18))
              Text("Approve")
            }
          }
        }
        .frame(maxWidth: .infinity)
      }
      .buttonStyle(ApproveButtonStyle())
      .disabled(approving || !host.state.isConnected)
    }
  }

  /// A new session with this workflow chosen.
  private func run(_ entry: WorkflowEntry) {
    let project = host.projects.first?.path
    if let project {
      var choice = WorkflowChoice()
      choice.choose(entry.id, host: host.id, project: project)
    }
    app.startNewSession(NewSessionTarget(hostId: host.id, projectPath: project))
  }

  private func approve(_ entry: WorkflowEntry) {
    approving = true
    notice = nil
    Task {
      defer { approving = false }
      do {
        library.keep(try await host.client.approveWorkflow(entry.id, hash: entry.hash))
      } catch let error as HostRequestError where error.code == "conflict" {
        // The file changed since it was shown: read it again, so what is approved is what is seen.
        notice = String(
          localized:
            "The file changed while you were looking at it. This is the new version; look at it again before you approve."
        )
        await library.load()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func problems(_ entry: WorkflowEntry) -> some View {
    Section {
      ForEach(Array(entry.problems.enumerated()), id: \.offset) { _, problem in
        VStack(alignment: .leading, spacing: 2) {
          if !problem.at.isEmpty {
            Text(verbatim: problem.at).font(Typography.mono(12.5)).foregroundStyle(Palette.ink3)
          }
          Text(verbatim: problem.message).font(Typography.scaled(14, relativeTo: .subheadline))
        }
      }
    } header: {
      Group {
        if entry.workflow == nil {
          Text("The file doesn't read as a workflow")
        } else if entry.problems.count == 1 {
          Text("A problem keeps it from starting tasks")
        } else {
          Text("\(entry.problems.count) problems keep it from starting tasks")
        }
      }
      .foregroundStyle(Palette.dangerStrong)
    }
  }

  // MARK: Steps

  private func steps(_ entry: WorkflowEntry, _ workflow: Workflow) -> some View {
    Section {
      ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
        if step.by == .agent && !entry.awaitsApproval && entry.problems.isEmpty {
          Button {
            picking = StepChoice(step: step, index: index)
          } label: {
            stepRow(entry, workflow, step)
          }
          .buttonStyle(.plain)
          .disabled(!host.state.isConnected)
          .accessibilityHint(Text("Choose who does it"))
        } else {
          stepRow(entry, workflow, step)
        }
      }
    } header: {
      CountedHeader(title: Text("Steps"), count: workflow.steps.count)
    } footer: {
      FormFootnoteMark {
        if entry.awaitsApproval {
          Text("You can choose who does each step once you approve it.")
        } else {
          Text("Tap a step to choose who does it on \(host.displayName). A task can still choose for itself.")
        }
      }
    }
  }

  /// A step: who does it, its name, and that it stops for the user.
  private func stepRow(_ entry: WorkflowEntry, _ workflow: Workflow, _ step: WorkflowStep) -> some View {
    HStack(spacing: 12) {
      Group {
        if pinning.contains(step.id) {
          DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
        } else if step.by == .you {
          Image(icon: .eye).font(Typography.icon(20)).foregroundStyle(Palette.iconInk)
        } else if let pin = entry.pins[step.id] {
          AgentMark(pin.agentId, size: 20)
        } else {
          Image(icon: .sparkles).font(Typography.icon(20)).foregroundStyle(Palette.iconInk)
        }
      }
      .frame(width: 22)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: workflow.shownName(step.id)).foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
        Text(verbatim: who(entry, workflow, step))
          .font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(2)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
      if step.youReview || step.by == .you { Pill(Text("You approve"), tone: .fox) }
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  /// Who does a step, and how it may go back.
  private func who(_ entry: WorkflowEntry, _ workflow: Workflow, _ step: WorkflowStep) -> String {
    var parts: [String] = []
    if step.by == .you {
      let ask = step.hint ?? step.prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
      parts.append(ask.isEmpty ? String(localized: "You") : ask)
    } else if let pin = entry.pins[step.id] {
      parts.append(host.agentName(pin.agentId))
      if let model = pin.model {
        parts.append(host.modelTitle(model, agentId: pin.agentId).words)
      }
    } else if !step.reviewOf.isEmpty {
      let others = step.reviewOf.map { workflow.shownName($0) }.formatted(.list(type: .or))
      parts.append(String(localized: "Another agent than \(others)"))
    } else {
      parts.append(String(localized: "Auto"))
    }
    if let back = step.outcomes.first(where: { workflow.isBack(from: step.id, $0) }), let to = back.to.first {
      parts.append(
        to == step.id
          ? String(localized: "can go again")
          : String(localized: "can send back to \(workflow.shownName(to))"))
    }
    return parts.joined(separator: " · ")
  }

  // MARK: What it uses

  @ViewBuilder private func uses(_ workflow: Workflow) -> some View {
    let servers = Self.unique(workflow.steps.flatMap(\.tools.mcp))
    let skills = Self.unique(workflow.steps.flatMap(\.tools.skills))
    if !servers.isEmpty || !skills.isEmpty {
      Section {
        ForEach(servers, id: \.self) { name in
          let server = kept?.mcp.first { $0.name == name || $0.id == name }
          useRow(
            art: server.map { MarketTileArt.of(.kept($0)) } ?? .glyph(MarketTileArt.server),
            name: server?.title ?? name, state: serverState(server))
        }
        ForEach(skills, id: \.self) { name in
          let skill = kept?.skills.first { $0.name == name || $0.id == name }
          useRow(
            art: MarketTileArt.skillArt(skill?.name ?? name), name: MarketText.title(skill?.name ?? name),
            state: skill == nil ? Text("Not installed").foregroundStyle(Palette.att) : Text("Ready"))
        }
      } header: {
        Text("Uses")
      }
    }
  }

  private func useRow(art: MarketTileArt, name: String, state: Text) -> some View {
    LabeledContent {
      state
    } label: {
      HStack(spacing: 12) {
        MarketTile(art: art, size: .small)
        Text(verbatim: name).foregroundStyle(Palette.ink).lineLimit(1)
      }
    }
  }

  private func serverState(_ server: MarketServer?) -> Text {
    guard let server else { return Text("Not installed").foregroundStyle(Palette.att) }
    if !server.on { return Text("Off") }
    guard server.spec.oauthFlow != nil else { return Text("Ready") }
    if case .connected? = connections[server.id] { return Text("Ready") }
    return Text("Not signed in").foregroundStyle(Palette.att)
  }

  private static func unique(_ names: [String]) -> [String] {
    names.reduce(into: [String]()) { list, name in
      if !list.contains(name) { list.append(name) }
    }
  }

  // MARK: Lately

  @ViewBuilder private func lately(_ entry: WorkflowEntry) -> some View {
    let lines = host.tasks.values.filter { $0.workflowId == entry.id }
      .sorted { $0.updatedAt > $1.updatedAt }
      .prefix(3)
      .map { TaskLine(host: host, task: $0, view: app.requests.views.view(host, $0.id)) }
    if !lines.isEmpty {
      Section {
        ForEach(lines) { line in
          Button {
            app.open(.task(TaskRef(hostId: host.id, taskId: line.task.id)))
          } label: {
            HStack(spacing: 12) {
              Image(icon: .workflowSquare).font(Typography.icon(20)).foregroundStyle(Palette.iconInk).frame(width: 22)
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: line.task.title).foregroundStyle(Palette.ink).lineLimit(1)
                Text(verbatim: host.projectName(line.task.projectPath))
                  .font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(1)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              DeskChevron(value: line.ended)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      } header: {
        Text("Lately")
      }
    }
  }

  // MARK: Where it comes from

  private func about(_ entry: WorkflowEntry) -> some View {
    Section {
      if !entry.awaitsApproval, entry.workflow != nil {
        Toggle(isOn: Binding(get: { entry.isEnabled }, set: { set(entry, on: $0) })) {
          Text("Offer it for new sessions")
        }
        .toggleStyle(.soft)
        .disabled(!host.state.isConnected)
      }
      LabeledContent {
        Text(verbatim: entry.source == .official ? "Tutti" : WorkflowFiles.byline(entry, host: host))
      } label: {
        Text("From")
      }
      if let file = entry.file {
        Button {
          viewingFile = true
        } label: {
          LabeledContent {
            DeskChevron(
              value: Text(verbatim: (WorkflowFiles.shortPath(file) as NSString).lastPathComponent))
          } label: {
            Text(entry.approval == .changed ? LocalizedStringKey("Changes") : LocalizedStringKey("File"))
              .foregroundStyle(Palette.ink)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    } header: {
      Text("About")
    }
  }

  private func set(_ entry: WorkflowEntry, on: Bool) {
    Task {
      do { _ = try await library.setEnabled(entry.id, enabled: on) } catch { failure = error.localizedDescription }
    }
  }

  // MARK: Who does a step

  private func pinSheet(_ choice: StepChoice, entry: WorkflowEntry) -> some View {
    let workflow = entry.workflow
    return StepPickSheet(
      host: host, step: workflow?.shownName(choice.step.id) ?? choice.step.name, current: entry.pins[choice.step.id],
      autoNote: choice.index == 0
        ? String(localized: "The agent you start the task with")
        : String(localized: "Picked by the agent that hands off to it, when it starts"),
      reviews: choice.step.reviewOf.map { workflow?.shownName($0) ?? $0 },
      subtitle: Text("For every task on \(host.displayName)")
    ) { pick in
      pin(pick, step: choice.step, entry: entry)
    }
  }

  /// Pins a step for every task of the workflow, or sends it back to Auto with nil.
  private func pin(_ pick: StepPick?, step: WorkflowStep, entry: WorkflowEntry) {
    if let pick, !StepAgents.canDoSteps(pick.agentId) {
      failure = String(localized: "Only Claude Code and Codex agents can do a step.")
      return
    }
    pinning.insert(step.id)
    Task {
      defer { pinning.remove(step.id) }
      do {
        library.keep(try await host.client.pinWorkflowStep(workflowId: entry.id, stepId: step.id, pick: pick))
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  // MARK: The menu

  private func menu(_ entry: WorkflowEntry) -> [PopItem] {
    guard entry.source != .official else { return [] }
    var items: [PopItem] = []
    switch entry.origin {
    case .github?, .community?:
      items.append(
        .row(
          checking ? String(localized: "Checking…") : String(localized: "Check for updates"), icon: .refresh,
          disabled: checking || !host.state.isConnected
        ) { checkForUpdate(entry) })
    default: break
    }
    if entry.file != nil {
      items.append(
        .row(
          entry.approval == .changed ? String(localized: "View changes") : String(localized: "View file"), icon: .doc
        ) { viewingFile = true })
    }
    if !items.isEmpty { items.append(.line) }
    items.append(
      .row(String(localized: "Delete…"), icon: .trash, danger: true, disabled: !host.state.isConnected) {
        removing = true
      })
    return items
  }

  private func checkForUpdate(_ entry: WorkflowEntry) {
    checking = true
    Task {
      defer { checking = false }
      do {
        if case .community(let listingId, let version, _, _)? = entry.origin {
          let read = try await host.client.communityInstalled(refresh: true)
          await library.load()
          let standing = read.standings[listingId]
          if let newer = standing?.update(from: version) {
            checked = String(localized: "\(entry.shownName) \(newer) is available.")
          } else if case .takenDown? = standing {
            checked = String(localized: "\(entry.shownName) is no longer listed in the Marketplace.")
          } else if case .gone? = standing {
            checked = String(localized: "\(entry.shownName) is no longer listed in the Marketplace.")
          } else if case .unknown(let reason)? = standing, !reason.isEmpty {
            failure = reason
          } else {
            checked = String(localized: "\(entry.shownName) is up to date.")
          }
        } else {
          let refresh = try await host.client.refreshWorkflow(entry.id)
          library.keep(refresh.entry)
          checked =
            refresh.changed
            ? String(localized: "\(entry.shownName) changed; approve the new version to use it")
            : String(localized: "\(entry.shownName) is up to date")
        }
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func remove() {
    Task {
      do {
        try await host.client.removeWorkflow(workflowId)
        library.drop(workflowId)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// When a changed workflow was last approved and when its file changed. Tapping switches between
/// relative times and full dates so touch users can read exact timestamps without hover tooltips.
struct WorkflowChangedTimes: View {
  let approvedAt: Double?
  let changedAt: Double?
  let clock: HostClock
  @State private var exact = false

  var body: some View {
    if let text = Self.line(approvedAt: approvedAt, changedAt: changedAt, clock: clock, exact: exact) {
      Button {
        exact.toggle()
      } label: {
        Text(verbatim: text)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(
        Text(verbatim: Self.line(approvedAt: approvedAt, changedAt: changedAt, clock: clock, exact: true) ?? text))
    }
  }

  static func line(approvedAt: Double?, changedAt: Double?, clock: HostClock, exact: Bool = false) -> String? {
    var parts: [String] = []
    if let approvedAt {
      parts.append(String(localized: "Approved \(format(exact ? approvedAt : clock.local(approvedAt), exact: exact))"))
    }
    if let changedAt {
      parts.append(String(localized: "Changed \(format(exact ? changedAt : clock.local(changedAt), exact: exact))"))
    }
    return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
  }

  private static func format(_ ms: Double, exact: Bool) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    return exact
      ? date.formatted(date: .abbreviated, time: .shortened)
      : date.formatted(.relative(presentation: .named))
  }
}

/// A workflow's file as the host reads it, in a sheet. For a changed workflow whose approved copy
/// is available, opens on the unified diff against what was approved and lets the user switch to
/// the full file.
struct WorkflowFileSheet: View {
  private enum Mode: Hashable { case changes, file }

  private struct LoadKey: Hashable {
    var id: String
    var hash: String
    var approval: WorkflowApproval
    var attempt: Int
  }

  let host: HostModel
  let entry: WorkflowEntry
  @State private var file: WorkflowFile?
  @State private var code: CodeLines?
  @State private var diff: DiffDocument?
  @State private var mode: Mode = .changes
  @State private var revealed: Set<Int> = []
  @State private var read = false
  @State private var failure: String?
  @State private var attempt = 0

  private var currentEntry: WorkflowEntry { file?.entry ?? entry }
  private var isChanged: Bool { currentEntry.approval == .changed }
  private var approvedAt: Double? { file?.approved?.approvedAt ?? currentEntry.approvedAt }
  private var changedAt: Double? { file?.approved?.changedAt ?? currentEntry.changedAt }
  private var hasTimes: Bool { isChanged && (approvedAt != nil || changedAt != nil) }
  private var hasDiff: Bool { isChanged && file?.approved?.text != nil && file?.text != nil && diff != nil }
  private var showingDiff: Bool { hasDiff && mode == .changes }

  private var title: String {
    currentEntry.file.map { ($0 as NSString).lastPathComponent } ?? currentEntry.shownName
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        if read, failure == nil, hasDiff || hasTimes { header }
        content
      }
      .kettuNavigationTitle(Text(verbatim: title), ground: Color(.systemBackground))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { SheetCloseButton() }
      }
    }
    .task(id: LoadKey(id: entry.id, hash: entry.hash, approval: entry.approval, attempt: attempt)) {
      await load()
    }
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 8) {
      if hasDiff {
        Segmented(selection: $mode, options: [Mode.changes, .file], small: true) { tab in
          switch tab {
          case .changes: Text("Changes")
          case .file: Text("Full file")
          }
        }
        .accessibilityLabel(Text("File view"))
      }
      let hasCounts = showingDiff && diff.map { $0.diff.insertions > 0 || $0.diff.deletions > 0 } == true
      if hasTimes || hasCounts {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          if hasTimes {
            WorkflowChangedTimes(approvedAt: approvedAt, changedAt: changedAt, clock: host.clock)
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          Spacer(minLength: 0)
          if hasCounts, let diff {
            DiffCounts(insertions: diff.diff.insertions, deletions: diff.diff.deletions)
          }
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 0.5) }
  }

  @ViewBuilder private var content: some View {
    if showingDiff, let diff {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          UnifiedDiffRows(document: diff, revealed: revealed) { revealed.insert($0) }
        }
        .padding(.bottom, 24)
      }
    } else if let code {
      CodeView(code: code)
    } else if let failure {
      ContentUnavailableView {
        Label("Couldn't read the file", image: .alert)
      } description: {
        Text(verbatim: failure)
      } actions: {
        Button("Try again") {
          self.failure = nil
          read = false
          attempt += 1
        }
        .buttonStyle(.secondary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if read {
      ContentUnavailableView("The file is gone.", image: .file)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      DotMatrix(phase: .chase, size: 22, tint: Palette.ink3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func load() async {
    mode = .changes
    revealed = []
    do {
      let loaded = try await host.client.workflow(entry.id)
      let path = loaded.entry.file ?? entry.file ?? "\(entry.id).yaml"
      let built = await Task.detached(priority: .userInitiated) {
        let code = loaded.text.map { CodeLines($0, language: CodeLanguage(path: path)) }
        let diff: DiffDocument? =
          if loaded.entry.approval == .changed, let oldText = loaded.approved?.text, let newText = loaded.text {
            DiffDocument(path: path, oldText: oldText, newText: newText)
          } else {
            nil
          }
        return (code, diff)
      }.value
      guard !Task.isCancelled else { return }
      file = loaded
      code = built.0
      diff = built.1
      failure = nil
    } catch {
      guard !Task.isCancelled else { return }
      file = nil
      code = nil
      diff = nil
      failure = error.localizedDescription
    }
    read = true
  }
}
