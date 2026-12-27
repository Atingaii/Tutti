import KettuKit
import SwiftUI

extension EnvironmentValues {
  /// Runs the shell blocks of a session's replies in its terminals; nil where blocks only show.
  @Entry var replyRuns: ReplyRuns?
}

/// What a shell block of a reply runs, as the desktop reads it.
enum ShellBlock {
  private static let posix: Set = ["sh", "bash", "zsh", "shell", "console", "shell-session", "shellsession"]
  private static let windows: Set = ["powershell", "pwsh", "ps1", "cmd", "bat"]

  /// A fence of this language holds commands that run on the host's system.
  static func isCommand(_ language: String, onWindows: Bool) -> Bool {
    let language = language.lowercased()
    return posix.contains(language) || (onWindows && windows.contains(language))
  }

  private static let notice = try? NSRegularExpression(
    pattern:
      "^I ran this from your reply in terminal `([^`\\n]+)`, beside our conversation:\\n\\n(`{3,})sh\\n([\\s\\S]*?)\\n\\2\\n"
  )

  /// The terminal and the command of the message a block's run sent the agent, or nil for any
  /// other message; the host writes it in this exact form.
  static func runNotice(_ text: String) -> (terminalId: String, command: String)? {
    let range = NSRange(text.startIndex..., in: text)
    guard text.hasPrefix("I ran this from your reply in terminal "),
      let match = notice?.firstMatch(in: text, range: range),
      let id = Range(match.range(at: 1), in: text), let command = Range(match.range(at: 3), in: text)
    else { return nil }
    return (String(text[id]), String(text[command]))
  }

  /// The command's first line in a run's message, which the outline lists: the computer cuts a long
  /// message off before its closing fence, so `runNotice(_:)` would not read it.
  static func runNoticeFirstLine(_ text: String) -> String? {
    guard text.hasPrefix("I ran this from your reply in terminal `"),
      let intro = text.range(of: "`, beside our conversation:\n\n```"),
      let match = text[intro.upperBound...].firstMatch(of: /^`*sh\n([^\n]+)/)
    else { return nil }
    return String(match.1)
  }

  /// The reply's last fence is still open, as while the agent writes it.
  static func fenceOpen(_ markdown: String) -> Bool {
    let fences = markdown.split(separator: "\n").count { line in
      let trimmed = line.drop { $0 == " " }
      return trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
    }
    return fences % 2 == 1
  }
}

/// The session's runs of reply blocks: which terminal each block went to, by its command.
@Observable
final class ReplyRuns {
  struct Run: Equatable {
    let terminalId: String
    let notify: Bool
    let startedAt: Date
    var endedAt: Date?
  }

  unowned let model: SessionModel
  /// Opens the session's terminal page on a terminal.
  @ObservationIgnored var openTerminal: (String) -> Void = { _ in }
  private(set) var runs: [String: Run] = [:]
  private(set) var starting: Set<String> = []
  private(set) var problems: [String: String] = [:]
  @ObservationIgnored private var sawBusy: Set<String> = []
  @ObservationIgnored private var seen: Set<String> = []
  @ObservationIgnored private var watching = false

  init(model: SessionModel) {
    self.model = model
  }

  var terminals: TerminalsModel? { TerminalsModel.of(model.host) }

  var canRun: Bool { model.host.terminalAllowed && model.host.state.isConnected && model.cachedAt == nil }

  var onWindows: Bool { model.host.info.system?.lowercased().contains("windows") == true }

  /// Runs the block in a new terminal of the session; with `notify` the agent is told which.
  func start(_ command: String, notify: Bool) async {
    starting.insert(command)
    problems[command] = nil
    defer { starting.remove(command) }
    do {
      // The terminals' events reach the phone once it has listed them.
      if let terminals, !terminals.loaded { await terminals.reload() }
      let result = try await model.host.client.runCommand(model.id, command: command, notify: notify)
      runs[command] = Run(terminalId: result.terminalId, notify: notify, startedAt: .now)
      if notify && !result.notified {
        problems[command] = String(localized: "The block runs, but \(model.agentName) could not be told")
      }
      check()
      if !watching {
        watching = true
        watch()
      }
      endIfQuick(command, terminalId: result.terminalId)
    } catch {
      problems[command] = String(localized: "Couldn't run the block: \(error.localizedDescription)")
    }
  }

  /// Types the block into a new terminal without Enter, and opens it for the user to check.
  func put(_ command: String) async {
    guard let terminals, let folder = model.folder else { return }
    let made = await terminals.create(
      in: folder, sessionId: model.id, cols: 80, rows: 24, command: TerminalCommand(text: command, run: false))
    if let made { openTerminal(made.id) }
  }

  /// A run ends when its command leaves the terminal's foreground, it exits or it closes; watched
  /// here rather than by the block, which may be off screen.
  private func watch() {
    withObservationTracking {
      for run in runs.values where run.endedAt == nil {
        let info = terminals?.terminals(in: nil).first { $0.id == run.terminalId }
        _ = (info?.busy, info?.exitCode)
      }
    } onChange: { [weak self] in
      Task { @MainActor in
        self?.check()
        self?.watch()
      }
    }
  }

  private func check() {
    let all = terminals?.terminals(in: nil) ?? []
    for (command, run) in runs where run.endedAt == nil {
      // The phone may hear of a new terminal after the run's answer.
      guard let info = all.first(where: { $0.id == run.terminalId }) else {
        if seen.contains(run.terminalId) { runs[command]?.endedAt = .now }
        continue
      }
      seen.insert(run.terminalId)
      if info.busy {
        sawBusy.insert(run.terminalId)
      } else if info.exitCode != nil || sawBusy.contains(run.terminalId) {
        runs[command]?.endedAt = .now
      }
    }
  }

  // A command quicker than the host's look at the foreground never shows as busy, so once this
  // long has passed without it, it has ended. Windows tells no foreground.
  private func endIfQuick(_ command: String, terminalId: String) {
    guard !onWindows else { return }
    Task {
      try? await Task.sleep(for: .milliseconds(1500))
      let info = terminals?.terminals(in: nil).first { $0.id == terminalId }
      guard runs[command]?.terminalId == terminalId, !sawBusy.contains(terminalId), info?.busy != true else { return }
      if runs[command]?.endedAt == nil { runs[command]?.endedAt = .now }
    }
  }

  func stop(_ terminalId: String) {
    guard let terminals else { return }
    Task {
      do { try await terminals.client.input(terminalId, data: "\u{03}") } catch { terminals.failed(error) }
    }
  }
}

/// A reply's code block: a command bar when the session can run it, else the plain block.
struct CodeFrame: View {
  let code: String
  let fence: CodeFence
  /// The block is still being written.
  var incomplete = false
  @Environment(\.replyRuns) private var runs

  var body: some View {
    if let runs, let language = fence.language, fence.title == nil,
      ShellBlock.isCommand(language, onWindows: runs.onWindows)
    {
      CommandBlockView(code: code, language: language, incomplete: incomplete, runs: runs)
    } else {
      CodeBlockView(code: code, fence: fence, incomplete: incomplete)
    }
  }
}

/// A shell block as a command bar: each line after a faint `$`, or a transcript as it is written,
/// wrapped so all of it shows, with Copy and Run, whose menu has Run only and Put in terminal. Once
/// run, the run's state follows under it: running, waiting for a password with Type password and
/// Stop, or ended with Open terminal and Run again.
private struct CommandBlockView: View {
  let code: String
  let language: String
  let incomplete: Bool
  let runs: ReplyRuns
  @State private var copied = false
  @AppStorage(TextSizeChoice.codeKey) private var codeTextSize = TextSizeChoice.followsInterface
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let block = BlockCommand(code, language: language)
    let command = block.run ?? ""
    let lines = BlockCommand.lines(code, language: language)
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    let run = runs.runs[command]
    let _ = dynamicTypeSize
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 10) {
        VStack(alignment: .leading, spacing: 3) {
          ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            // A wrapped line goes on under the command, not under its `$`.
            HStack(alignment: .firstTextBaseline, spacing: 9) {
              if line.isPrompted { Text(verbatim: "$").foregroundStyle(.quaternary) }
              Text(verbatim: line.text)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
          }
        }
        .font(Typography.codeMono(13.5, relativeTo: .footnote, traits: TextSizeChoice.effectiveTraits(codeTextSize)))
        .foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 7)
        Button {
          UIPasteboard.general.string = block.copy
          copied = true
        } label: {
          Image(icon: copied ? .check : .copy).font(Typography.icon(13))
            .foregroundStyle(copied ? Palette.ok : Palette.threadMuted)
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? "Copied" : "Copy the command")
        .sensoryFeedback(.selection, trigger: copied)
        if run == nil, runs.canRun, !incomplete, block.run != nil { runButton(command) }
      }
      .padding(.leading, 13)
      .padding(.trailing, 8)
      .padding(.vertical, 8)
      if let run {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        RunState(runs: runs, command: command, run: run).padding(12)
      }
      if let problem = runs.problems[command] {
        Text(problem).font(.footnote).foregroundStyle(Palette.dangerStrong).padding(.horizontal, 13).padding(
          .bottom, 10)
      }
    }
    .background(Palette.codeBlock, in: shape)
    .overlay(shape.strokeBorder(Palette.codeBlockRing, lineWidth: 0.5))
  }

  // Two controls in one capsule: a Menu's primaryAction never fires inside a List row.
  private func runButton(_ command: String) -> some View {
    let agent = runs.model.agentName
    return HStack(spacing: 0) {
      Button {
        Task { await runs.start(command, notify: true) }
      } label: {
        HStack(spacing: 4) {
          if runs.starting.contains(command) {
            ProgressView().controlSize(.mini).tint(Palette.primaryInk)
          } else {
            Image(icon: .play).font(Typography.icon(13))
          }
          Text("Run").font(.system(size: 14, weight: .medium))
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
      }
      Rectangle().fill(Palette.primaryInk.opacity(0.25)).frame(width: 0.5, height: 16)
      Menu {
        Section {
          Button {
            Task { await runs.start(command, notify: true) }
          } label: {
            Label("Run", image: .play)
            Text("In a new terminal; \(agent) follows the output")
          }
          Button {
            Task { await runs.start(command, notify: false) }
          } label: {
            Label("Run only", image: .play)
            Text("In a new terminal, without telling \(agent)")
          }
        }
        Section {
          Button {
            Task { await runs.put(command) }
          } label: {
            Label("Put in terminal", image: .text)
            Text("Without Enter, for you to check and press it")
          }
        }
      } label: {
        Image(icon: .chevronDown).font(Typography.icon(13)).padding(.horizontal, 8)
          .frame(maxHeight: .infinity)
          .contentShape(Rectangle())
      }
      .menuOrder(.fixed)
      .accessibilityLabel("More ways to run")
    }
    .buttonStyle(.plain)
    .foregroundStyle(Palette.primaryInk)
    .frame(height: 30)
    .background(Palette.primaryBg, in: Capsule())
    .disabled(runs.starting.contains(command))
  }
}

/// A run's state under its block, from the terminal it went to, as the desktop reads it.
private struct RunState: View {
  enum Phase {
    case running, password, ended, gone
  }

  let runs: ReplyRuns
  let command: String
  let run: ReplyRuns.Run

  var body: some View {
    let info = runs.terminals?.terminals(in: nil).first { $0.id == run.terminalId }
    let name = info.map { runs.terminals?.name($0) ?? $0.title } ?? ""
    let phase: Phase =
      if let info {
        info.waiting == "password" ? .password : run.endedAt != nil || info.exitCode != nil ? .ended : .running
      } else { run.endedAt == nil ? .running : .gone }
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        switch phase {
        case .password:
          Image(icon: .lock).font(Typography.icon(13)).foregroundStyle(Palette.fox)
          Text(
            "\(Text("Waiting for your password").fontWeight(.semibold)) \(Text(verbatim: "·").foregroundStyle(.tertiary)) \(Text(verbatim: name).foregroundStyle(.secondary))"
          )
          .lineLimit(1)
        case .running:
          ProgressView().controlSize(.mini)
          TimelineView(.periodic(from: run.startedAt, by: 1)) { context in
            Text(
              "\(Text("Running").fontWeight(.semibold)) \(Text(verbatim: Elapsed.text(context.date.timeIntervalSince(run.startedAt))).foregroundStyle(.secondary).monospacedDigit()) \(Text(verbatim: "·").foregroundStyle(.tertiary)) \(Text(verbatim: name).foregroundStyle(.secondary))"
            )
            .lineLimit(1)
          }
        case .ended:
          if let code = info?.exitCode {
            Image(icon: .terminal).font(Typography.icon(13)).foregroundStyle(.secondary)
            if name.isEmpty {
              Text("Shell exited with code \(code)").fontWeight(.semibold)
            } else {
              Text(
                "\(Text("Shell exited with code \(code)").fontWeight(.semibold)) \(Text(verbatim: "·").foregroundStyle(.tertiary)) \(Text(verbatim: name).foregroundStyle(.secondary))"
              )
              .lineLimit(1)
            }
          } else {
            Image(icon: .checkCircle).font(Typography.icon(13)).foregroundStyle(
              Palette.ok)
            Text("Ended").fontWeight(.semibold)
            if let end = run.endedAt {
              Text(verbatim: Elapsed.text(end.timeIntervalSince(run.startedAt))).foregroundStyle(.secondary)
                .monospacedDigit()
            }
          }
        case .gone:
          Image(icon: .terminal).font(Typography.icon(13)).foregroundStyle(.secondary)
          Text("Terminal closed")
        }
        Spacer(minLength: 0)
      }
      .font(.system(size: 13.5))
      .foregroundStyle(Palette.ink)
      HStack(spacing: 8) {
        switch phase {
        case .running, .password:
          if phase == .password {
            ActionPill(title: Text("Type password"), icon: .keyboard, ink: true) {
              runs.openTerminal(run.terminalId)
            }
          } else {
            ActionPill(title: Text("Open terminal"), icon: .openLink) {
              runs.openTerminal(run.terminalId)
            }
          }
          DangerStop { runs.stop(run.terminalId) }
        case .ended, .gone:
          if phase == .ended {
            ActionPill(title: Text("Open terminal"), icon: .openLink) {
              runs.openTerminal(run.terminalId)
            }
          }
          if runs.canRun {
            ActionPill(title: Text("Run again"), icon: .refresh, busy: runs.starting.contains(command)) {
              Task { await runs.start(command, notify: run.notify) }
            }
            .disabled(runs.starting.contains(command))
          }
        }
        Spacer(minLength: 0)
      }
    }
  }
}

/// The message a block's run sent the agent, as one line in the user's bubble: the command, which
/// opens its terminal while the terminal is there.
struct RunNoticeChip: View {
  let terminalId: String
  let command: String
  let host: HostModel
  @Environment(\.replyRuns) private var runs

  var body: some View {
    let lines = command.split(separator: "\n", omittingEmptySubsequences: false)
    let terminals = TerminalsModel.of(host)
    let alive = terminals?.terminals(in: nil).contains { $0.id == terminalId } == true
    Button {
      runs?.openTerminal(terminalId)
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Image(icon: .play).font(Typography.icon(13)).foregroundStyle(Palette.ok)
        Text(
          "Ran \(Text(verbatim: String(lines.first ?? "")).font(Typography.mono(14, relativeTo: .subheadline))) in a terminal"
        )
        .lineLimit(1)
        .truncationMode(.tail)
        if lines.count > 1 {
          Text("and ^[\(lines.count - 1) more line](inflect: true)").foregroundStyle(.secondary).fixedSize()
        }
      }
      .font(.system(size: 15))
      .foregroundStyle(Palette.ink)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!alive || runs == nil)
    .accessibilityHint(alive ? Text("Open its terminal") : Text("Its terminal is closed"))
    .task {
      if let terminals, !terminals.loaded { await terminals.reload() }
    }
  }
}
