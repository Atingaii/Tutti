import KettuKit
import SwiftUI

/// The panel's Board: what the session has going on now in one card, its sub-agents and the
/// commands its agent left running, then what ended, and the artifacts it wrote. A sub-agent that
/// waits says what it asks, with Review; a running command has Stop.
struct BoardPage: View {
  let session: SessionModel
  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var details = SubSessionDetails()
  @State private var asks = PendingAsks()
  @State private var artifacts: [ArtifactSummary] = []
  @State private var failure: String?

  private var host: HostModel { session.host }
  private var tasks: [KettuKit.BackgroundTask] { session.session?.background ?? [] }

  var body: some View {
    let agents = host.subagents(of: session.id)
    let waiting = agents.filter(\.needsAnswer)
    let running = agents.filter { !$0.needsAnswer && $0.isLive }
    let ended = agents.filter { !$0.needsAnswer && !$0.isLive }.sorted { $0.updatedAt > $1.updatedAt }
    let live = tasks.filter { $0.status == .running }.sorted { $0.startedAt > $1.startedAt }
    let done = tasks.filter { $0.status != .running }.sorted { ($0.endedAt ?? 0) > ($1.endedAt ?? 0) }
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if agents.isEmpty && tasks.isEmpty && artifacts.isEmpty {
          PanelEmpty(
            icon: .taskDaily, title: Text("Nothing on the board"),
            detail: Text("Sub-agents, commands the agent leaves running and the artifacts it writes show here.")
          )
        }
        if !waiting.isEmpty || !running.isEmpty || !live.isEmpty {
          section(Text("Now (board section)"), top: 12)
          VStack(spacing: 0) {
            ForEach(waiting) { agent in nowRow { waitingRow(agent) } }
            ForEach(running) { agent in nowRow { runningRow(agent) } }
            ForEach(live) { task in nowRow { commandRow(task) } }
          }
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
          .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
          .raised(.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
          .padding(.horizontal, 16)
        }
        if !ended.isEmpty || !done.isEmpty {
          section(Text("Earlier (board section)"), top: waiting.isEmpty && running.isEmpty && live.isEmpty ? 12 : 22)
          if !ended.isEmpty {
            groupHead(
              icon: .subagent, Text("Sub-agents"), count: ended.count, failed: ended.count(where: \.endedInError))
            ForEach(ended) { agent in endedAgentRow(agent) }
          }
          if !done.isEmpty {
            groupHead(icon: .terminal, Text("Commands"), count: done.count, failed: done.count { $0.status == .failed })
              .padding(.top, ended.isEmpty ? 0 : 8)
            ForEach(done) { task in endedCommandRow(task) }
          }
        }
        if !artifacts.isEmpty {
          section(Text("Artifacts"), top: 22)
          ForEach(artifacts) { artifact in artifactRow(artifact) }
        }
      }
      .padding(.bottom, 24)
    }
    .panelPage(Text("Board"), subtitle: Self.summary(host, session: session))
    .task(id: SubSessionDetails.key(host, running)) { await details.refresh(host, running) }
    .task(id: asks.key(waiting.map { AskSource(host: host, sessionId: $0.id, changedAt: $0.updatedAt) })) {
      await asks.refresh(waiting.map { AskSource(host: host, sessionId: $0.id, changedAt: $0.updatedAt) })
    }
    .task { await followArtifacts() }
    .stopFailedAlert($failure)
  }

  /// "2 running · 1 needs you", under the title.
  static func summary(_ host: HostModel, session: SessionModel) -> String? {
    let agents = host.subagents(of: session.id)
    let waiting = agents.count(where: \.needsAnswer)
    let running = running(host, session: session)
    let parts = [
      running > 0 ? String(localized: "\(running) running") : nil,
      waiting > 0 ? String(localized: "\(waiting) needs you") : nil,
    ]
    let line = parts.compactMap(\.self).joined(separator: " \u{00B7} ")
    return line.isEmpty ? nil : line
  }

  /// The sub-agents and commands running now.
  static func running(_ host: HostModel, session: SessionModel) -> Int {
    host.subagents(of: session.id).count { !$0.needsAnswer && $0.isLive }
      + (session.session?.background?.count { $0.status == .running } ?? 0)
  }

  // MARK: Parts

  private func section(_ title: Text, top: CGFloat) -> some View {
    title
      .font(Typography.section)
      .foregroundStyle(Palette.ink3)
      .accessibilityAddTraits(.isHeader)
      .padding(.horizontal, 20)
      .padding(.top, top)
      .padding(.bottom, 6)
  }

  /// A row of the Now card, a hairline over every row but the first.
  private func nowRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
      .frame(minHeight: 60)
      .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 52) }
      .padding(.top, -0.5)
  }

  private func rowText(_ title: Text, _ note: Text, mono: Bool = false, waiting: Bool = false) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      title
        .font(mono ? Typography.mono(14.5, relativeTo: .body) : Typography.scaled(15.5, .medium, relativeTo: .body))
        .tracking(mono ? 0 : -0.2)
        .foregroundStyle(Palette.ink)
      note
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(waiting ? Palette.att : Palette.ink3)
    }
    .lineLimit(1)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func waitingRow(_ agent: SessionSummary) -> some View {
    HStack(spacing: 11) {
      Tile(icon: .subagent, size: .small, white: true)
      rowText(Text(verbatim: agent.shownTitle), wants(agent), waiting: true)
      Button("Review (board)") { open(agent) }
        .buttonStyle(KettuButtonStyle(kind: .primary, size: .small))
    }
    .padding(.leading, 13)
    .padding(.trailing, 12)
    .padding(.vertical, 9)
    .background(Palette.attTint)
    .contentShape(Rectangle())
    .onTapGesture { open(agent) }
  }

  /// What a waiting sub-agent asks, in a line.
  private func wants(_ agent: SessionSummary) -> Text {
    guard let ask = asks.ask(host, agent.id) else { return Text("Waiting for you (board)") }
    if case .permission(let tool) = ask, tool.toolKind == .execute, let command = tool.rawInput {
      return Text("Wants to run \(Text(verbatim: command).font(Typography.mono(13, relativeTo: .footnote)))")
    }
    return ask.headline(computer: host.displayName, folder: agent.projectPath, mono: 13)
  }

  private func runningRow(_ agent: SessionSummary) -> some View {
    Button {
      open(agent)
    } label: {
      HStack(spacing: 11) {
        Tile(icon: .subagent, size: .small)
        let start = (details[agent.id]?.turnStartedAt ?? agent.createdAt) / 1000
        TimelineView(.periodic(from: .now, by: 1)) { context in
          let took = Elapsed.text(context.date.timeIntervalSince1970 - start)
          let note =
            details[agent.id]?.tools.map {
              String(localized: "\($0) tool calls") + " \u{00B7} " + took
            } ?? took
          rowText(Text(verbatim: agent.shownTitle), Text(verbatim: note))
        }
        DotMatrix(size: 14).padding(.trailing, 6)
      }
      .padding(.leading, 13)
      .padding(.trailing, 12)
      .padding(.vertical, 9)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
  }

  private func commandRow(_ task: KettuKit.BackgroundTask) -> some View {
    NavigationLink {
      BackgroundTaskPage(session: session, taskId: task.id)
    } label: {
      HStack(spacing: 11) {
        Tile(icon: .terminal, size: .small)
        TimelineView(.periodic(from: .now, by: 30)) { context in
          rowText(
            Text(verbatim: task.command ?? task.title), Text("Running \(task.took(now: context.date))"), mono: true)
        }
        StopTask(session: session, task: task, failure: $failure)
      }
      .padding(.leading, 13)
      .padding(.trailing, 12)
      .padding(.vertical, 9)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
  }

  private func groupHead(icon: ImageResource, _ title: Text, count: Int, failed: Int) -> some View {
    HStack(spacing: 8) {
      Image(icon: icon).font(Typography.icon(16)).foregroundStyle(Palette.iconInk)
      Text("\(title)  \(Text(count, format: .number).foregroundStyle(Palette.faint).fontWeight(.regular))")
        .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
      Spacer(minLength: 0)
      if failed > 0 {
        Text("\(failed) failed").font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.danger)
      }
    }
    .padding(.horizontal, 20)
    .frame(height: 34)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }

  private func endedRow(failed: Bool, _ name: Text, mono: Bool = false, _ trail: Text) -> some View {
    HStack(spacing: 10) {
      Image(icon: failed ? .close : .check)
        .font(Typography.icon(15))
        .foregroundStyle(failed ? Palette.dangerStrong : Palette.ok)
      name
        .font(mono ? Typography.mono(14.5, relativeTo: .body) : Typography.scaled(15, relativeTo: .body))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      Spacer(minLength: 8)
      trail
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(failed ? Palette.danger : Palette.ink3)
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }
    .padding(.horizontal, 20)
    .frame(minHeight: 36)
    .contentShape(Rectangle())
  }

  private func endedAgentRow(_ agent: SessionSummary) -> some View {
    Button {
      open(agent)
    } label: {
      endedRow(
        failed: agent.endedInError, Text(verbatim: agent.shownTitle),
        Text(verbatim: Elapsed.text((agent.updatedAt - agent.createdAt) / 1000)))
    }
    .buttonStyle(PanelRowStyle())
  }

  private func endedCommandRow(_ task: KettuKit.BackgroundTask) -> some View {
    NavigationLink {
      BackgroundTaskPage(session: session, taskId: task.id)
    } label: {
      let took = task.took(now: .now)
      let ended = task.note(agent: nil).map { "\($0) \u{00B7} \(took)" } ?? took
      endedRow(failed: task.status == .failed, Text(verbatim: task.command ?? task.title), mono: true, Text(ended))
    }
    .buttonStyle(PanelRowStyle())
  }

  private func artifactRow(_ artifact: ArtifactSummary) -> some View {
    NavigationLink {
      ArtifactViewer(host: host, id: artifact.id)
    } label: {
      HStack(spacing: 10) {
        Image(icon: artifact.kind.symbol).font(Typography.icon(16)).foregroundStyle(artifact.kind.color)
        Text(verbatim: artifact.title)
          .font(Typography.scaled(15, relativeTo: .body))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 8)
        Text(verbatim: "v\(artifact.version) \u{00B7} \(ArtifactTime.card(artifact.updatedAt))")
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .monospacedDigit()
          .fixedSize()
      }
      .padding(.horizontal, 20)
      .frame(minHeight: 36)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
  }

  private func open(_ agent: SessionSummary) {
    app.open(SessionRef(hostId: host.id, sessionId: agent.id), regular: sizeClass == .regular)
  }

  /// The artifacts the session wrote, newest first, read again whenever the host says they changed.
  private func followArtifacts() async {
    let events = host.events()
    await readArtifacts()
    for await event in events where ArtifactEvent(json: event) == .changed {
      await readArtifacts()
    }
  }

  private func readArtifacts() async {
    guard let list = try? await host.client.artifacts() else { return }
    artifacts = list.filter { $0.sessionId == session.id && !$0.scratch && $0.deletedAt == nil }
      .sorted { $0.updatedAt > $1.updatedAt }
  }
}

extension SessionSummary {
  /// Its turn runs, or it is starting.
  fileprivate var isLive: Bool { status.isRunning || status == .starting }
}

/// Stop on a running command's row: red on the danger tint.
private struct StopTask: View {
  let session: SessionModel
  let task: KettuKit.BackgroundTask
  @Binding var failure: String?
  @State private var stopping = false

  var body: some View {
    DangerStop {
      stopping = true
      Task {
        defer { stopping = false }
        do {
          try await session.host.client.stopTask(session.id, taskId: task.id)
        } catch {
          failure = error.localizedDescription
        }
      }
    }
    .disabled(stopping || !session.host.state.isConnected)
  }
}

/// One background command: who started it and when, how it is doing, what it runs and where, and
/// the end of its output, read every 2 s while it runs; Copy output, and Stop while it runs.
struct BackgroundTaskPage: View {
  let session: SessionModel
  let taskId: String
  @State private var output: String?
  @State private var truncated = false
  @State private var error: String?
  @State private var stopping = false
  @State private var copied = false
  @State private var failure: String?

  private var task: KettuKit.BackgroundTask? { session.session?.background?.first { $0.id == taskId } }

  var body: some View {
    Group {
      if let task {
        content(task)
      } else {
        ContentUnavailableView("This command is gone", image: .terminal)
      }
    }
    .task(id: task?.status == .running) {
      repeat {
        do {
          let read = try await session.host.client.taskOutput(session.id, taskId: taskId)
          output = read.output
          truncated = read.truncated
          error = nil
        } catch {
          self.error = error.localizedDescription
        }
        guard task?.status == .running else { return }
        try? await Task.sleep(for: .seconds(2))
      } while !Task.isCancelled
    }
  }

  private func content(_ task: KettuKit.BackgroundTask) -> some View {
    let command = task.command ?? task.title
    let live = task.status == .running
    return ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 7) {
          if let agentId = session.session?.agentId { AgentMark(agentId, size: 15) }
          Text(
            "Started by \(session.agentName) · \(Date(timeIntervalSince1970: task.startedAt / 1000).formatted(date: .omitted, time: .shortened))"
          )
          .font(Typography.scaled(13.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
          Spacer(minLength: 8)
          TimelineView(.periodic(from: .now, by: live ? 30 : 3600)) { context in
            statePill(task, now: context.date)
          }
          .fixedSize()
        }
        .padding(.horizontal, 20)
        .frame(height: 42)

        label(task.kind == "monitor" ? Text("Watching") : Text("Command")).padding(.top, 8)
        box {
          Text(verbatim: command).textSelection(.enabled)
        }
        if let folder = session.folder {
          Text(verbatim: NewSessionView.shortPath(folder))
            .font(Typography.mono(12, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .truncationMode(.head)
            .padding(.horizontal, 20)
            .padding(.top, 7)
        }

        label(Text("Output"), end: truncated ? Text("Showing the last 8 KiB.") : nil).padding(.top, 16)
        box {
          if let output, !output.isEmpty {
            Text(verbatim: KettuKit.BackgroundTask.plain(output).trimmingCharacters(in: .newlines))
              .textSelection(.enabled)
          } else if output != nil {
            Text("No output yet.").foregroundStyle(Palette.ink3)
          } else if error == nil {
            ProgressView().frame(maxWidth: .infinity)
          }
          if let error {
            Text("Couldn't read the output: \(error)").foregroundStyle(Palette.dangerStrong)
          }
        }
        if live {
          Text("Refreshed while it runs.")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 20)
            .padding(.top, 7)
        }
      }
      .padding(.bottom, 96)
    }
    .defaultScrollAnchor(.top, for: .alignment)
    .defaultScrollAnchor(live ? .bottom : .top, for: .initialOffset)
    .defaultScrollAnchor(live ? .bottom : nil, for: .sizeChanges)
    .overlay(alignment: .bottom) {
      HStack(spacing: 8) {
        Button {
          UIPasteboard.general.string = output
          copied = true
          Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
          }
        } label: {
          Label(copied ? "Copied" : "Copy output", image: copied ? .check : .copy).frame(maxWidth: .infinity)
        }
        .buttonStyle(KettuButtonStyle(kind: .secondary, size: .large, fill: true, pill: true))
        .disabled(output?.isEmpty != false)
        if live {
          DangerStop(height: 48, wide: true) {
            stopping = true
            Task {
              defer { stopping = false }
              do {
                try await session.host.client.stopTask(session.id, taskId: taskId)
              } catch {
                failure = error.localizedDescription
              }
            }
          }
          .disabled(stopping || !session.host.state.isConnected)
          .accessibilityLabel(Text("Stop \(command)"))
        }
      }
      .padding(8)
      .kettuGlass(in: Capsule(), fallback: .tray)
      .padding(.horizontal, 16)
      .padding(.bottom, 8)
    }
    .navigationTitle(Text(verbatim: command))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .principal) {
        VStack(spacing: 0) {
          Text(verbatim: command).font(Typography.mono(16, relativeTo: .headline)).fontWeight(.semibold).lineLimit(1)
          Text("Background command").font(.footnote).foregroundStyle(Palette.ink3)
        }
      }
    }
    .background(Palette.app)
    .stopFailedAlert($failure)
  }

  /// How the command is doing: running and for how long, or how it ended.
  private func statePill(_ task: KettuKit.BackgroundTask, now: Date) -> some View {
    let took = task.took(now: now)
    let (text, tone): (Text, Tone) =
      switch task.status {
      case .running: (Text("Running \(took)"), .ok)
      case .failed: (Text(verbatim: "\(task.note(agent: nil) ?? String(localized: "Failed")) \u{00B7} \(took)"), .bad)
      case .completed:
        (Text(verbatim: [task.note(agent: nil), took].compactMap(\.self).joined(separator: " \u{00B7} ")), .ok)
      default: (Text(verbatim: "\(task.note(agent: nil) ?? String(localized: "Stopped")) \u{00B7} \(took)"), .neutral)
      }
    return HStack(spacing: 5) {
      if task.status == .running { Circle().fill(Palette.online).frame(width: 6, height: 6) }
      text
    }
    .font(Typography.pill)
    .foregroundStyle(tone.ink)
    .padding(.horizontal, 8)
    .frame(minHeight: 22)
    .background(tone.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
  }

  private func label(_ text: Text, end: Text? = nil) -> some View {
    HStack(spacing: 6) {
      text.font(Typography.scaled(13.5, .medium, relativeTo: .subheadline))
      Spacer(minLength: 0)
      end?.font(Typography.scaled(13, relativeTo: .footnote))
    }
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 20)
    .padding(.bottom, 6)
  }

  private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    return VStack(alignment: .leading, spacing: 4) { content() }
      .font(Typography.mono(12, relativeTo: .footnote))
      .lineSpacing(3)
      .foregroundStyle(Palette.ink)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 12)
      .padding(.vertical, 11)
      .background(Palette.codeBlock, in: shape)
      .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
      .padding(.horizontal, 16)
  }
}

extension View {
  /// Why a Stop failed, on the page it was pressed on rather than the session under it.
  fileprivate func stopFailedAlert(_ failure: Binding<String?>) -> some View {
    alert(
      "Couldn't stop the command",
      isPresented: Binding(get: { failure.wrappedValue != nil }, set: { if !$0 { failure.wrappedValue = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure.wrappedValue ?? "")
    }
  }
}

extension KettuKit.BackgroundTask {
  /// How long it ran, or has run so far: "12m", "6s".
  func took(now: Date) -> String {
    Elapsed.text(((endedAt ?? now.timeIntervalSince1970 * 1000) - startedAt) / 1000)
  }

  /// How it ended in a few words, the exit code its agent reported or why it failed, as the
  /// desktop says it; while it runs, who started it, or Watching for a monitor.
  func note(agent: String?) -> String? {
    switch status {
    case .running:
      if kind == "monitor" { return String(localized: "Watching") }
      return agent.map { String(localized: "Started by \($0)") }
    case .stopped: return String(localized: "Stopped")
    default:
      if let match = (summary ?? "").firstMatch(of: /\(exit code (-?\d+)\)/) {
        return String(localized: "Exit \(String(match.1))")
      }
      return status == .failed ? summary ?? String(localized: "Failed") : nil
    }
  }

  /// The last line it printed that says something.
  static func lastLine(_ output: String) -> String? {
    plain(output).split(whereSeparator: \.isNewline).reversed()
      .lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
  }

  /// The output without terminal escapes, and a line a progress bar redrew with `\r` as its last
  /// redraw.
  static func plain(_ output: String) -> String {
    output.replacing(/\x{1B}\][^\x{07}\x{1B}]*(\x{07}|\x{1B}\\)|\x{1B}\[[0-9;?]*[ -\/]*[@-~]|\x{1B}[@-_]/, with: "")
      .replacingOccurrences(of: "\r\n", with: "\n")
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { line in line.split(separator: "\r", omittingEmptySubsequences: false).last { !$0.isEmpty } ?? "" }
      .joined(separator: "\n")
  }
}
