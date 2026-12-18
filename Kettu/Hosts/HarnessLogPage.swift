import KettuKit
import SwiftUI

/// A harness's install or update as it runs on the computer: its lines as they arrive and Cancel;
/// once failed, where it stopped, the log, and the ways out.
struct HarnessLogPage: View {
  let host: HostModel
  /// Its default agent's id, which the host's harness requests take.
  let harnessId: String
  @Environment(\.dismiss) private var dismiss
  @State private var confirm: Confirmation?
  @State private var failure: String?
  @State private var otherWays = false
  /// The task's kind as last seen, which tells what finished once the host clears it.
  @State private var kind: String?
  /// The page followed Kettu's package install, which ends without a task to tell how.
  @State private var followedPackage = false
  /// The package install's lines as last seen; the host drops them once it ends.
  @State private var packageLines: [String] = []
  @State private var copied = false

  private var harness: AgentStatus? { host.agents.first { $0.id == harnessId } }

  /// What runs or ran: Kettu's task, or the package install the host runs as the agent's state.
  private struct Work {
    var kind: String
    var running: Bool
    var command: String?
    var lines: [String]
    var error: String?
    var method: String?
  }

  private func work(_ harness: AgentStatus) -> Work? {
    if let task = harness.task {
      return Work(
        kind: task.kind, running: task.state == "running", command: task.command, lines: task.progress ?? [],
        error: task.error, method: task.method)
    }
    if harness.installsPackage {
      return Work(kind: "install", running: true, lines: harness.progress ?? [])
    }
    // Installed packages end it well; anything else is a failure, cancelling included.
    if followedPackage && harness.package?.installed == false {
      return Work(
        kind: "install", running: false, lines: packageLines,
        error: harness.state == "failed" ? harness.detail : nil)
    }
    return nil
  }

  var body: some View {
    Form {
      if let harness { content(harness) }
    }
    .formPage(title)
    .confirmation($confirm)
    .failureAlert($failure)
    .onChange(of: harness?.task?.kind, initial: true) { _, now in if let now { kind = now } }
    .onChange(of: harness?.installsPackage == true, initial: true) { _, now in
      if now {
        kind = "install"
        followedPackage = true
      }
    }
    .onChange(of: harness?.progress, initial: true) { _, now in
      if harness?.installsPackage == true, let now { packageLines = now }
    }
    .confirmationDialog("Install a different way", isPresented: $otherWays, titleVisibility: .visible) {
      if let harness {
        ForEach(otherMethods(harness), id: \.id) { method in
          Button(HarnessText.method(method.id)) {
            confirm = Confirmation(
              title: String(localized: "Install \(harness.harnessName ?? harness.name)?"),
              message: String(localized: "\(host.displayName) runs:\n\(method.command)"),
              action: String(localized: "Install"), destructive: false
            ) { start { try await HarnessRow.install(harness, method: method.id, on: host) } }
          }
        }
      }
    }
  }

  private var name: String { harness.map { $0.harnessName ?? $0.name } ?? "" }
  private var updating: Bool { kind == "update" }

  private var title: Text { updating ? Text("\(name) update") : Text("Install \(name)") }

  @ViewBuilder private func content(_ harness: AgentStatus) -> some View {
    Section {
      head(harness).padding(.vertical, 2)
    } header: {
      ComputerHeader(info: host.info, name: host.displayName)
    }
    if let task = work(harness) {
      Section {
        log(task).padding(.vertical, 4)
      } header: {
        Text("Log")
      }
      if task.running {
        Section {
          Button(role: .destructive) {
            start {
              try await host.client.cancelAgentTask(harness.id)
              dismiss()
            }
          } label: {
            (updating ? Text("Cancel update") : Text("Cancel install")).fontWeight(.medium).frame(maxWidth: .infinity)
          }
          .formRowFill(Palette.dangerStrong.opacity(0.12))
        }
      } else {
        Section {
          Button {
            retry(harness, task)
          } label: {
            Label("Retry", image: .refresh)
          }
          Button {
            UIPasteboard.general.string = Self.text(task)
            copied = true
            Task {
              try? await Task.sleep(for: .seconds(2))
              copied = false
            }
          } label: {
            Label(copied ? "Log copied" : "Copy log", image: copied ? .check : .copy)
          }
          if !otherMethods(harness).isEmpty {
            Button {
              otherWays = true
            } label: {
              Label("Install a different way…", image: .swap)
            }
          }
          if harness.binaryCommand != nil {
            NavigationLink {
              HostPathPage(
                host: host, title: String(localized: "Program"), kind: .program,
                initial: harness.binaryOverride ?? "",
                note: String(localized: "Type a path on \(host.displayName); folders complete from it as you type.")
              ) { chosen in
                try await host.admin.setAgentBinary(harnessId: harness.harnessKey, path: chosen)
                try? await host.client.cancelAgentTask(harness.id)
              }
            } label: {
              Label("Installed somewhere else? Choose the program…", image: .folderOpen)
                .foregroundStyle(.tint)
            }
          }
        } footer: {
          FormFootnoteMark {
            Text("Check Advanced › Proxy on \(host.displayName) if the network is the problem.")
          }
        }
      }
    }
  }

  /// How it is going, how it ended, or that it is done once the host cleared the task.
  @ViewBuilder private func head(_ harness: AgentStatus) -> some View {
    if let task = work(harness), task.running {
      HStack(spacing: 12) {
        ProgressView()
        VStack(alignment: .leading, spacing: 2) {
          (updating ? Text("Updating \(name)") : Text("Installing \(name)")).font(.headline)
          if updating {
            Text("Running sessions keep going.").font(Typography.facts).foregroundStyle(Palette.ink3)
          } else {
            Group {
              if let line = task.lines.last ?? task.command { Text(verbatim: line) } else { Text("Installing…") }
            }
            .font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(2)
          }
        }
      }
    } else if let task = work(harness) {
      HStack(spacing: 12) {
        Image(icon: .xCircle).font(Typography.icon(24)).foregroundStyle(Palette.dangerStrong)
        VStack(alignment: .leading, spacing: 2) {
          (updating ? Text("Update failed") : Text("Install failed")).font(.headline)
          if let error = task.error {
            Text(verbatim: error).font(Typography.facts).foregroundStyle(Palette.ink3).textSelection(.enabled)
          }
          if updating {
            Text("The current version still works.").font(Typography.facts).foregroundStyle(Palette.ink3)
          }
        }
      }
    } else {
      HStack(spacing: 12) {
        Image(icon: .checkCircle).font(Typography.icon(24)).foregroundStyle(Palette.ok)
        VStack(alignment: .leading, spacing: 2) {
          (updating ? Text("\(name) is updated") : Text("\(name) is installed")).font(.headline)
          if updating {
            Text("\(name) uses the new version from its next start.").font(Typography.facts).foregroundStyle(
              Palette.ink3)
          }
        }
      }
    }
  }

  /// The command, then what it printed, error lines in red.
  private func log(_ task: Work) -> some View {
    let lines = task.lines
    return LazyVStack(alignment: .leading, spacing: 6) {
      if let command = task.command { Text(verbatim: "$ \(command)").foregroundStyle(.primary) }
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        Text(verbatim: line).foregroundStyle(
          Self.isError(line) ? AnyShapeStyle(Palette.dangerStrong) : AnyShapeStyle(.secondary))
      }
      if lines.isEmpty && !task.running {
        Text("It stopped before printing anything.").font(Typography.facts).foregroundStyle(Palette.ink3)
      }
    }
    .font(Typography.mono(12.5, relativeTo: .footnote))
    .fixedSize(horizontal: false, vertical: true)
    .textSelection(.enabled)
  }

  /// 预编译错误匹配正则，避免每行日志渲染时重复编译正则表达式。
  private static let errorRegex = try? NSRegularExpression(
    pattern: #"\b(error|failed|fatal)\b|ERR!"#, options: [.caseInsensitive])

  private static func isError(_ line: String) -> Bool {
    guard let errorRegex else { return false }
    return errorRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
  }

  private static func text(_ task: Work) -> String {
    ([task.command.map { "$ \($0)" }].compactMap { $0 } + task.lines + [task.error].compactMap { $0 })
      .joined(separator: "\n")
  }

  /// The ways the computer can install the program besides the one that failed.
  private func otherMethods(_ harness: AgentStatus) -> [AgentStatus.InstallMethod] {
    (harness.installMethods ?? []).filter { $0.available && $0.id != work(harness)?.method }
  }

  /// Runs it again the way it ran: an update with a route is the program's own.
  private func retry(_ harness: AgentStatus, _ task: Work) {
    if task.kind == "update" {
      start {
        if task.method != nil {
          try await host.client.updateProgram(harness.id)
        } else {
          try await host.client.updateAgent(harness.id)
        }
      }
    } else {
      start { try await HarnessRow.install(harness, method: task.method, on: host) }
    }
  }

  /// Starts a request that resolves only when its task ends; the page follows the task itself.
  private func start(_ work: @escaping () async throws -> Void) {
    Task {
      do {
        try await work()
      } catch {
        // A failed install shows here with its log; only a refusal before it ran needs an alert.
        if let harness, self.work(harness)?.running == false { return }
        failure = error.localizedDescription
      }
    }
  }
}
