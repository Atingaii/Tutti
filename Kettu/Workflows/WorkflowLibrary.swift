import KettuKit
import Observation
import SwiftUI

/// One host's workflow library as New session, the thread's cards and the Marketplace show it:
/// read when a screen that needs it appears, and again on `workflows.changed` and each connection
/// while one does.
@Observable
@MainActor
final class WorkflowLibrary {
  let host: HostModel
  private(set) var entries: [WorkflowEntry] = []
  private(set) var loaded = false
  private(set) var error: String?
  @ObservationIgnored private var followers = 0
  @ObservationIgnored private var following: Task<Void, Never>?

  /// 使用弱键表绑定到 HostModel 生命周期，移除电脑后自动释放，防止永久内存泄漏。
  private static let libraries = NSMapTable<HostModel, WorkflowLibrary>.weakToStrongObjects()

  /// The host's library, the same one for every screen.
  static func of(_ host: HostModel) -> WorkflowLibrary {
    if let library = libraries.object(forKey: host) { return library }
    let library = WorkflowLibrary(host: host)
    libraries.setObject(library, forKey: host)
    return library
  }

  private init(host: HostModel) {
    self.host = host
  }

  func entry(_ id: String) -> WorkflowEntry? { entries.first { $0.id == id } }

  /// Keeps the library current while the calling screen shows.
  func follow() async {
    followers += 1
    if following == nil {
      following = Task { [weak self] in await self?.run() }
    }
    // Held until the screen goes, which cancels this task.
    while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    followers -= 1
    if followers == 0 {
      following?.cancel()
      following = nil
    }
  }

  private func run() async {
    let updates = host.updates()
    await load()
    for await update in updates {
      switch update {
      case .connected, .foreground: await load()
      case .event(let json) where json["type"]?.stringValue == "workflows.changed": await load()
      default: break
      }
    }
  }

  func load() async {
    guard host.state.isConnected else { return }
    do {
      entries = try await host.client.workflows()
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
    loaded = true
  }

  /// Takes the host's answer to a change at once, before its event comes.
  func keep(_ entry: WorkflowEntry) {
    if let index = entries.firstIndex(where: { $0.id == entry.id }) {
      entries[index] = entry
    } else {
      entries.append(entry)
    }
  }

  func drop(_ id: String) { entries.removeAll { $0.id == id } }

  /// Turns a workflow on or off in the workflow menu on this host.
  @discardableResult
  func setEnabled(_ id: String, enabled: Bool) async throws -> WorkflowEntry {
    let updated = try await host.client.setWorkflowEnabled(id, enabled: enabled)
    keep(updated)
    return updated
  }
}

/// The language a workflow's own locales are keyed by, as the host's interface names them.
enum WorkflowLocale {
  static var code: String {
    let shown = ShownLanguage.code ?? Bundle.main.preferredLocalizations.first ?? "en"
    return shown.hasPrefix("zh") ? "zh-CN" : "en"
  }
}

/// Why a workflow cannot start a task now, most pressing first.
enum WorkflowBlock {
  case unreadable, problems, pending, changed

  var label: LocalizedStringKey {
    switch self {
    case .unreadable: "Can't be read"
    case .problems: "Has problems"
    case .pending: "Workflow needs approval"
    case .changed: "Changed"
    }
  }

  /// Approval waits on the person, the rest on the file.
  var waits: Bool { self == .pending || self == .changed }
}

extension WorkflowEntry {
  /// Its name in the interface's language.
  var shownName: String { workflow?.text(locale: WorkflowLocale.code).name ?? name }

  var shownDescription: String? {
    let text = workflow?.text(locale: WorkflowLocale.code).description.trimmingCharacters(in: .whitespacesAndNewlines)
    return text?.isEmpty == false ? text : nil
  }

  var block: WorkflowBlock? {
    if workflow == nil { return .unreadable }
    if approval == .pending { return .pending }
    if approval == .changed { return .changed }
    if !problems.isEmpty { return .problems }
    return nil
  }

  /// The user still has to approve it, the only state Approve clears.
  var awaitsApproval: Bool { approval == .pending || approval == .changed }

  /// The Marketplace's three groups: Kettu's own, the files added from GitHub or a file, and the
  /// user's or an agent's.
  var group: WorkflowGroup {
    switch source {
    case .official: .official
    case .community: .community
    case .github, .file: .added
    default: .yours
    }
  }
}

enum WorkflowGroup: CaseIterable {
  case official, community, added, yours

  var title: LocalizedStringKey {
    switch self {
    case .official: "Official"
    case .community: "Community"
    case .added: "From GitHub"
    case .yours: "Yours"
    }
  }
}

extension Workflow {
  /// A step's name in the interface's language.
  func shownName(_ stepId: String) -> String { stepName(stepId, locale: WorkflowLocale.code) }

  /// The steps in order as one line, those an outcome starts at once joined: "Split → Frontend,
  /// Backend → Integration test".
  var stepChain: String {
    var together: [String: [String]] = [:]
    for step in steps {
      for outcome in step.outcomes where outcome.to.count > 1 {
        for id in outcome.to { together[id] = outcome.to }
      }
    }
    var placed: Set<String> = []
    var groups: [String] = []
    for step in steps where !placed.contains(step.id) {
      let ids = together[step.id] ?? [step.id]
      let group = steps.filter { ids.contains($0.id) && !placed.contains($0.id) }
      group.forEach { placed.insert($0.id) }
      groups.append(group.map { shownName($0.id) }.joined(separator: ", "))
    }
    return groups.joined(separator: " \u{2192} ")
  }

  /// Every arrow that sends work back, with how often it may be taken.
  var backArrows: [(from: String, outcome: String, to: [String], limit: Int)] {
    steps.flatMap { step in
      step.outcomes.filter { isBack(from: step.id, $0) }.map {
        (step.id, $0.name, $0.to, $0.limit ?? sendBackLimit)
      }
    }
  }

  /// "Code review sends back to Build, up to 3 times."
  func backLine(_ arrow: (from: String, outcome: String, to: [String], limit: Int)) -> String {
    let to = arrow.to.map(shownName).formatted(.list(type: .and))
    return String(localized: "\(shownName(arrow.from)) sends back to \(to), up to \(arrow.limit) times")
  }

  /// The steps the person answers or reviews, which stop the task until they do.
  var waitingSteps: [WorkflowStep] { steps.filter { $0.by == .you || $0.youReview } }
}
