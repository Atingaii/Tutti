import KettuHighlight
import KettuKit
import SwiftUI

/// A workflow's page in a host's Marketplace: the head card with what it is for and its facts;
/// when it waits for approval, why, with Delete and Approve at the foot; each step with who does
/// it for every task; the MCP servers and Skills it uses and whether this computer has them. Pins
/// live in that computer's settings, never in the workflow's file.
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
  /// What the computer keeps and how its servers are connected, for Uses.
  @State private var kept: MarketSettings?
  @State private var connections: [String: MarketConnection] = [:]

  private var library: WorkflowLibrary { WorkflowLibrary.of(host) }

  var body: some View {
    let entry = library.entry(workflowId)
    Form {
      if let entry {
        head(entry)
        if entry.awaitsApproval && entry.workflow != nil { approval(entry) }
        if !entry.problems.isEmpty { problems(entry) }
        if let workflow = entry.workflow {
          steps(entry, workflow)
          uses(workflow)
          Section {
            MarketFlowNotes(workflow: workflow)
          }
        }
        if let file = entry.file {
          Section {
            Button {
              viewingFile = true
            } label: {
              LabeledContent {
                Text(verbatim: WorkflowFiles.shortPath(file)).font(Typography.mono(13)).lineLimit(1)
                  .truncationMode(.head)
              } label: {
                Label(
                  entry.approval == .changed ? LocalizedStringKey("Changes") : LocalizedStringKey("File"), image: .doc)
              }
            }
            .foregroundStyle(Palette.ink)
          } footer: {
            if entry.approval == .changed, entry.workflow == nil,
              entry.approvedAt != nil || entry.changedAt != nil
            {
              FormFootnoteMark {
                WorkflowChangedTimes(approvedAt: entry.approvedAt, changedAt: entry.changedAt)
              }
            }
          }
        }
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
    .formPage(Text(verbatim: ""))
    .contentMargins(.top, -16, for: .scrollContent)
    .toolbar {
      if let entry, entry.source != .official {
        ToolbarItem(placement: .topBarTrailing) { menu(entry) }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let entry, entry.awaitsApproval, entry.workflow != nil {
        approvalBar(entry)
      } else if let entry, !entry.awaitsApproval, entry.workflow != nil, entry.problems.isEmpty {
        startTaskBar(entry)
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .task { await library.follow() }
    .task {
      async let settings = try? host.client.marketplace()
      async let links = try? host.client.marketConnections()
      kept = await settings
      connections = await links ?? [:]
    }
    .sheet(item: $picking) { choice in
      if let entry { pinSheet(choice, entry: entry) }
    }
    .sheet(isPresented: $viewingFile) {
      if let entry { WorkflowFileSheet(host: host, entry: entry) }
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

  // MARK: Head

  private func head(_ entry: WorkflowEntry) -> some View {
    Section {
      MarketHeadCard(art: entry.art, title: entry.shownName, line: entry.shownDescription) {
        MarketByLine(parts: byline(entry), markAt: entry.source == .official ? 1 : nil)
      } facts: {
        if let workflow = entry.workflow {
          MarketFactGrid(columns: 2, facts: facts(entry, workflow))
        }
      }
    }
  }

  /// "Workflow · acme/workflows" with GitHub's mark, or who else it came from.
  private func byline(_ entry: WorkflowEntry) -> [Text] {
    let from: Text =
      if case .github = entry.origin {
        Text("\(Image(icon: .github)) \(WorkflowFiles.byline(entry, host: host))")
      } else if entry.source == .official {
        Text("Tutti official")
      } else {
        Text(verbatim: WorkflowFiles.byline(entry, host: host))
      }
    return [Text("Workflow"), from]
  }

  /// How many steps and how many are the user's, and how many tasks ran through it here.
  private func facts(_ entry: WorkflowEntry, _ workflow: Workflow) -> [MarketFactGrid.Fact] {
    let waits = WorkflowShape(workflow: workflow).waits
    let steps: Text =
      waits > 0
      ? Text("\(Text(verbatim: "\(workflow.steps.count) · "))\(Text("\(waits) for you"))")
      : Text(verbatim: "\(workflow.steps.count)")
    var facts = [MarketFactGrid.Fact(name: Text("Steps"), value: AnyView(steps.monospacedDigit()))]
    let tasks = host.tasks.values.count { $0.workflowId == entry.id }
    facts.append(MarketFactGrid.Fact(name: Text("Tasks here"), value: AnyView(Text(tasks, format: .number))))
    return facts
  }

  // MARK: Approval

  private func approval(_ entry: WorkflowEntry) -> some View {
    Section {
      Banner(tone: .warn, icon: .shield) {
        VStack(alignment: .leading, spacing: 6) {
          Text(verbatim: approvalText(entry))
          if entry.approval == .changed, entry.approvedAt != nil || entry.changedAt != nil {
            WorkflowChangedTimes(approvedAt: entry.approvedAt, changedAt: entry.changedAt)
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .opacity(0.85)
          }
          if let notice { Text(verbatim: notice).fontWeight(.medium) }
          if entry.approval == .changed, entry.file != nil {
            Button {
              viewingFile = true
            } label: {
              Text("View changes")
            }
            .buttonStyle(.secondary(.small))
            .padding(.top, 2)
          }
        }
      }
      // 13 under the head card, inside the section's own spacing.
      .padding(.top, -9)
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
      return String(localized: "Version \(version) from @\(handle) on the Kettu Marketplace.") + " " + check
    default:
      return String(localized: "A file put in this host's workflow folder.") + " " + check
    }
  }

  /// Start a new task preselected with this approved workflow.
  private func startTaskBar(_ entry: WorkflowEntry) -> some View {
    MarketBar {
      MarketBarAction(title: Text("Start task with this workflow"), icon: .newSession) {
        let projectPath = host.projects.first?.path
        if let projectPath {
          var choice = WorkflowChoice()
          choice.choose(entry.id, host: host.id, project: projectPath)
        }
        app.startNewSession(NewSessionTarget(hostId: host.id, projectPath: projectPath))
      }
      .disabled(!host.state.isConnected)
    }
  }

  /// Delete and Approve (`.glassbar`), while it waits for approval.
  private func approvalBar(_ entry: WorkflowEntry) -> some View {
    MarketBar {
      Button {
        removing = true
      } label: {
        HStack(spacing: 6) {
          Image(icon: .trash).font(Typography.icon(18)).foregroundStyle(Palette.danger)
          Text("Delete")
        }
        .frame(maxWidth: .infinity)
      }
      .buttonStyle(.secondary(.large, fill: true))
      MarketBarAction(title: Text("Approve"), icon: .check, busy: approving) { approve(entry) }
        .disabled(!host.state.isConnected)
    }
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
        stepRow(entry, workflow, step, index: index)
      }
    } header: {
      Text("Steps")
    } footer: {
      FormFootnoteMark {
        if entry.awaitsApproval {
          Text("Who does each step can be pinned once you approve it.")
        } else {
          Text(
            "Pins hold for every task of this workflow on \(host.displayName) and stay out of its file, so sharing it never shares your agents. A task can still change a step before it starts; the first step otherwise takes the agent you start with."
          )
        }
      }
    }
  }

  /// A step (`.srow`): its number, its name with You review, what it does, and who does it.
  private func stepRow(_ entry: WorkflowEntry, _ workflow: Workflow, _ step: WorkflowStep, index: Int) -> some View {
    let name = workflow.shownName(step.id)
    let pin = entry.pins[step.id]
    let canPin = !entry.awaitsApproval && entry.problems.isEmpty
    return HStack(alignment: .top, spacing: 11) {
      Text(index + 1, format: .number)
        .font(Typography.scaled(12, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.ink2)
        .monospacedDigit()
        .frame(width: 20, height: 20)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .padding(.top, 1)
      VStack(alignment: .leading, spacing: 3.5) {
        HStack(spacing: 7) {
          Text(verbatim: name).font(Typography.scaled(15.5, .medium, relativeTo: .callout)).lineLimit(1)
          if step.youReview && step.by == .agent {
            Text("You review").font(Typography.scaled(12, .medium, relativeTo: .caption))
              .foregroundStyle(Palette.warning)
          }
          if pin != nil {
            Text(LocalizedStringResource("Pinned step", defaultValue: "Pinned"))
              .font(Typography.scaled(12, .medium, relativeTo: .caption)).foregroundStyle(Palette.ink3)
          }
        }
        if let line = subline(workflow, step) {
          Text(verbatim: line).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
            .lineLimit(2)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
      Group {
        if step.by == .you {
          StepPickLabel(who: .you, host: host, chevron: false)
        } else if pinning.contains(step.id) {
          DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
        } else if canPin {
          Button {
            picking = StepChoice(step: step, index: index)
          } label: {
            StepPickLabel(who: pin.map { .agent($0) } ?? .auto, host: host)
          }
          .buttonStyle(.plain)
          .disabled(!host.state.isConnected)
          .accessibilityLabel(Text("Who does \(name)"))
        } else {
          HStack(spacing: 5) {
            Image(icon: .sparkles).font(Typography.icon(14)).foregroundStyle(Palette.violet)
            Text("Auto")
          }
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
        }
      }
      .frame(maxHeight: .infinity, alignment: .center)
    }
    .formRowInsets(EdgeInsets(top: 13, leading: 14, bottom: 13, trailing: 14))
  }

  /// What a step does: another agent's review, the first line of its prompt, its hint.
  private func subline(_ workflow: Workflow, _ step: WorkflowStep) -> String? {
    var parts: [String] = []
    if !step.reviewOf.isEmpty {
      parts.append(String(localized: "Another agent"))
    }
    if workflow.steps.first(where: { $0.id == step.id })?.outcomes.contains(where: {
      workflow.isBack(from: step.id, $0)
    })
      == true
    {
      parts.append(String(localized: "can send back"))
    }
    if parts.isEmpty, let line = step.prompt.split(whereSeparator: \.isNewline).first {
      parts.append(String(line))
    }
    if let hint = step.hint, !hint.isEmpty { parts.append("\u{201C}\(hint)\u{201D}") }
    return parts.isEmpty ? nil : parts.joined(separator: "; ")
  }

  // MARK: Uses

  /// The MCP servers and Skills its steps name, and whether this computer has them.
  @ViewBuilder private func uses(_ workflow: Workflow) -> some View {
    let servers = Self.unique(workflow.steps.flatMap(\.tools.mcp))
    let skills = Self.unique(workflow.steps.flatMap(\.tools.skills))
    if !servers.isEmpty || !skills.isEmpty {
      Section {
        ForEach(servers, id: \.self) { name in
          let server = kept?.mcp.first { $0.name == name || $0.id == name }
          MarketRow(
            tile: MarketTile(
              art: server.map { MarketTileArt.of(.kept($0)) } ?? .tinted(MarketTileArt.server, MarketHue.of(name)),
              size: .list),
            title: server?.title ?? name, tight: true
          ) {
            MarketFacts(kind: MarketKind.of(kind: "mcp-server"), parts: [serverState(server)])
          } trailing: {
            if server?.on == true { MarketDone() }
          }
          .marketRowInsets(tight: true)
        }
        ForEach(skills, id: \.self) { name in
          let skill = kept?.skills.first { $0.name == name || $0.id == name }
          MarketRow(
            tile: MarketTile(art: MarketTileArt.skillArt(skill?.name ?? name), size: .list),
            title: MarketText.title(skill?.name ?? name), tight: true
          ) {
            MarketFacts(
              kind: MarketKind.of(kind: "skill"),
              parts: [
                skill == nil
                  ? Text("Not installed on \(host.displayName)").foregroundStyle(Palette.warning)
                  : Text("Installed on \(host.displayName)")
              ])
          } trailing: {
            if skill?.on == true { MarketDone() }
          }
          .marketRowInsets(tight: true)
        }
      } header: {
        Text("Uses")
      }
    }
  }

  private func serverState(_ server: MarketServer?) -> Text {
    guard let server else { return Text("Not installed on \(host.displayName)").foregroundStyle(Palette.warning) }
    if !server.on { return Text("Off on \(host.displayName)") }
    guard server.spec.oauthFlow != nil else { return Text("Installed on \(host.displayName)") }
    if case .connected? = connections[server.id] {
      return Text("Connected on \(host.displayName)").foregroundStyle(Palette.success)
    }
    return Text("Not connected on \(host.displayName)").foregroundStyle(Palette.warning)
  }

  private static func unique(_ names: [String]) -> [String] {
    names.reduce(into: [String]()) { list, name in
      if !list.contains(name) { list.append(name) }
    }
  }

  /// Who does a step for every task of the workflow on this computer.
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

  private func menu(_ entry: WorkflowEntry) -> some View {
    Menu {
      if case .github = entry.origin {
        Button {
          checkForUpdate(entry)
        } label: {
          Label(checking ? "Checking…" : "Check for update", image: .refresh)
        }
        .disabled(checking)
      }
      if entry.file != nil {
        Button {
          viewingFile = true
        } label: {
          Label(
            entry.approval == .changed ? LocalizedStringKey("View changes") : LocalizedStringKey("View file"),
            image: .doc)
        }
      }
      Divider()
      Button(role: .destructive) {
        removing = true
      } label: {
        Label("Delete…", image: .trash)
      }
      .destructiveMenuIcon()
    } label: {
      Image(icon: .more)
    }
    .accessibilityLabel("More")
  }

  private func checkForUpdate(_ entry: WorkflowEntry) {
    checking = true
    Task {
      defer { checking = false }
      do {
        let refresh = try await host.client.refreshWorkflow(entry.id)
        library.keep(refresh.entry)
        checked =
          refresh.changed
          ? String(localized: "\(entry.shownName) changed; approve the new version to use it")
          : String(localized: "\(entry.shownName) is up to date")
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
  @State private var exact = false

  var body: some View {
    if let text = Self.line(approvedAt: approvedAt, changedAt: changedAt, exact: exact) {
      Button {
        exact.toggle()
      } label: {
        Text(verbatim: text)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(verbatim: Self.line(approvedAt: approvedAt, changedAt: changedAt, exact: true) ?? text))
    }
  }

  static func line(approvedAt: Double?, changedAt: Double?, exact: Bool = false) -> String? {
    var parts: [String] = []
    if let approvedAt {
      parts.append(String(localized: "Approved \(format(approvedAt, exact: exact))"))
    }
    if let changedAt {
      parts.append(String(localized: "Changed \(format(changedAt, exact: exact))"))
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
      .navigationTitle(Text(verbatim: title))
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
            WorkflowChangedTimes(approvedAt: approvedAt, changedAt: changedAt)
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
      .kettuScrollEdgeHardTop()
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
