import KettuKit
import SwiftUI

/// The tools agents build with on a computer: Git and GitHub's CLI, where new sessions start, when
/// AutoFix stops, and the terminal.
struct DeveloperToolsPage: View {
  let host: HostModel
  @AppStorage(TerminalTextSize.key) private var textSize = TerminalTextSize.regular
  @State private var tools: GitTools?
  @State private var toolsError: String?
  @State private var failure: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if let settings = admin.settings {
        git(settings)
        sessions(settings)
        if let failures = settings.git.autoFixMaxFailures { pullRequests(failures) }
        terminal(settings)
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .disabled(admin.settings != nil && !host.state.isConnected)
    .formPage(Text("Developer tools"), computer: host)
    .failureAlert($failure)
    .refreshable { await read() }
    .task(id: host.state.isConnected) {
      admin.start()
      await read()
    }
  }

  private func read() async {
    guard host.state.isConnected else { return }
    do {
      tools = try await host.client.gitTools()
      toolsError = nil
    } catch is CancellationError {
      return
    } catch {
      toolsError = error.localizedDescription
    }
  }

  private func update(_ patch: HostSettingsPatch) {
    Task {
      do { try await admin.update(patch) } catch { failure = error.localizedDescription }
    }
  }

  // MARK: Git

  private func git(_ settings: HostSettings) -> some View {
    Section {
      SetRow(Text("Git"), note: gitLine, lead: .icon(.branch)) {
        state(tools.map { $0.git.found ? .ready : .missing })
      }
      SetRow(Text("GitHub CLI"), note: ghLine, lead: .icon(.github), noteLines: nil) {
        state(
          tools.map { tools in
            switch tools.gh.state {
            case .ready: .ready
            case .signedOut: .signedOut
            case .notInstalled: .missing
            }
          })
      }
      SetSwitch(
        Text("Fetch in the background"), note: Text("Every 5 minutes"), lead: .icon(.refresh),
        on: Binding(get: { settings.git.backgroundFetch }, set: { update(.init().backgroundFetch($0)) }))
    } header: {
      Text("Git")
    }
  }

  private enum ToolState { case ready, signedOut, missing }

  @ViewBuilder private func state(_ state: ToolState?) -> some View {
    switch state {
    case .ready: mark(Text("Ready"), tone: Palette.ok)
    case .signedOut: mark(Text("Not signed in"), tone: Palette.warning)
    case .missing: mark(Text("Not found"), tone: Palette.danger)
    case nil:
      if toolsError == nil, host.state.isConnected { ProgressView().controlSize(.small) }
    }
  }

  private func mark(_ text: Text, tone: Color) -> some View {
    HStack(spacing: 6) {
      Circle().fill(tone).frame(width: 7, height: 7)
      text
    }
  }

  private var gitLine: Text? {
    if let toolsError { return Text(verbatim: toolsError) }
    guard let git = tools?.git else { return nil }
    return git.found ? git.version.map { Text(verbatim: $0) } : Text("Install it on \(host.displayName)")
  }

  private var ghLine: Text? {
    guard let gh = tools?.gh else { return nil }
    switch gh.state {
    case .ready: return gh.account.map { Text("Signed in as \($0)") } ?? gh.version.map { Text(verbatim: $0) }
    case .signedOut:
      return Text("Run \(Text(verbatim: "gh auth login").font(Typography.mono(12.5, relativeTo: .footnote))) there")
    case .notInstalled: return Text("Pull requests and their checks come through it")
    }
  }

  // MARK: New sessions

  private func sessions(_ settings: HostSettings) -> some View {
    Section {
      if let start = settings.git.newSessionWorkspace {
        SetMenu(Text("Start in"), lead: .icon(.folder), value: Self.name(start)) {
          HostSettings.Git.workspaces.map { mode in
            .row(Self.text(mode), icon: Self.icon(mode), on: mode == start) {
              update(.init().newSessionWorkspace(mode))
            }
          }
        }
      }
      SetPush {
        HostPathPage.worktreeLocation(host: host, root: settings.git.worktreeRoot)
      } label: {
        SetRow(
          Text("Worktrees go in"), lead: .icon(.folderOpen),
          value: settings.git.worktreeRoot.map { Text(verbatim: NewSessionView.shortPath($0)) }
            ?? Text("Next to each project"),
          monoValue: settings.git.worktreeRoot != nil)
      }
    } header: {
      Text("New sessions")
    }
  }

  private static func text(_ mode: String) -> String {
    switch mode {
    case "worktree": String(localized: "New worktree")
    case "remember": String(localized: "As last time")
    default: String(localized: "The project's folder")
    }
  }

  private static func name(_ mode: String) -> Text { Text(verbatim: text(mode)) }

  private static func icon(_ mode: String) -> ImageResource {
    switch mode {
    case "worktree": .gitFork
    case "remember": .history
    default: .folder
    }
  }

  // MARK: Pull requests

  private func pullRequests(_ failures: Int) -> some View {
    Section {
      SetMenu(Text("Stop AutoFix after"), lead: .icon(.repeat), value: Text("^[\(failures) failure](inflect: true)")) {
        [1, 2, 3, 5, 10, 20].map { count in
          .row(String(counted: "^[\(count) failure](inflect: true)"), on: count == failures) {
            update(.init().autoFixMaxFailures(count))
          }
        }
      }
    } header: {
      Text("Pull requests")
    }
  }

  // MARK: Terminal

  private func terminal(_ settings: HostSettings) -> some View {
    Section {
      SetPush {
        shellPage(settings.terminal.shellPath)
      } label: {
        SetRow(
          Text("Shell"), lead: .icon(.terminal),
          value: settings.terminal.shellPath.map { path in
            Text(verbatim: path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path)
          } ?? Text("Default"))
      }
      SetMenu(
        Text("Text size on this \(UIDevice.current.model)"), lead: .icon(.font),
        value: Text(textSize, format: .number)
      ) {
        TerminalTextSize.all.map { size in
          .row(size.formatted(), on: size == textSize) { textSize = size }
        }
      }
    } header: {
      Text("Terminal")
    }
  }

  private func shellPage(_ path: String?) -> some View {
    HostPathPage(
      host: host, title: String(localized: "Shell"), kind: .program, initial: path ?? "",
      note: String(localized: "Type a path on \(host.displayName); folders complete from it as you type."),
      reset: path == nil
        ? nil
        : HostPathPage.ResetAction(
          label: String(localized: "Use the default shell"),
          run: { try await admin.update(HostSettingsPatch().defaultShell()) })
    ) { path in
      try await admin.setShellPath(path)
    }
  }
}

/// How big terminals write on this device, before its own text size scales it.
enum TerminalTextSize {
  static let key = "terminal.textSize"
  static let regular = 12
  static let all = [10, 11, 12, 13, 14, 16, 18]

  static var current: CGFloat {
    let size = UserDefaults.standard.integer(forKey: key)
    return CGFloat(all.contains(size) ? size : regular)
  }
}

extension HostPathPage {
  /// Where the host puts sessions' worktrees, one setting for every project.
  static func worktreeLocation(host: HostModel, root: String?) -> HostPathPage {
    let reset: HostPathPage.ResetAction? =
      root == nil
      ? nil
      : HostPathPage.ResetAction(
        label: String(localized: "Next to each project"),
        run: { try await host.admin.update(HostSettingsPatch().worktreeRoot(nil)) }
      )
    return HostPathPage(
      host: host, title: String(localized: "Worktree location"), kind: .folder, initial: root ?? "",
      note: String(
        localized: "Where new worktrees of sessions go on \(host.displayName). Folders complete from it as you type."),
      reset: reset
    ) { path in
      try await host.admin.update(HostSettingsPatch().worktreeRoot(path))
    }
  }
}
