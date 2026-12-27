import KettuKit
import SwiftUI

/// Starring Kettu's repository on GitHub through a computer's GitHub CLI, as the desktop asks for
/// it: the one-time card and New session's line once this iPhone opened sessions on enough days,
/// and the lasting entries. The record stays on this iPhone; nothing about it is sent anywhere.
@Observable
final class StarPrompt {
  enum Phase { case idle, starring, starred }

  static let repository = URL(string: "https://github.com/Atingaii/Tutti")!
  /// How long a prompt shows its thanks before it leaves.
  static let thanks: Duration = .milliseconds(2600)
  private static let minDays = 3
  private static let minOpens = 20
  private static let key = "githubStar"

  struct Record: Codable, Equatable {
    /// Local days a session was opened, the latest `minDays` of them.
    var days: [String] = []
    /// Sessions opened on this iPhone.
    var opens = 0
    /// Starred from this iPhone, or found starred.
    var starred = false
    /// The repository was opened in Safari instead, which ends the prompts too.
    var opened = false
    /// The card or the line was closed, which ends them both.
    var dismissed = false
  }

  private(set) var record: Record {
    didSet {
      if let data = try? JSONEncoder().encode(record) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
  }
  private(set) var starring = false
  /// Bumps on each star made here, so its burst plays once.
  private(set) var burst = 0
  /// The prompts were showing when a star was asked for here, and stay to thank before they leave.
  private(set) var thanking = false
  #if DEBUG
    /// A gallery shows the card without the days and opens it needs.
    var galleryShown = false
  #endif

  init() {
    record =
      UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
      ?? Record()
  }

  /// A session was opened on this iPhone.
  func countOpen(now: Date = .now) {
    guard !ended else { return }
    var next = record
    next.opens = min(next.opens + 1, 1_000_000)
    let day = now.formatted(.iso8601.year().month().day())
    if !next.days.contains(day) { next.days = Array((next.days + [day]).suffix(Self.minDays)) }
    record = next
  }

  private var ended: Bool { record.starred || record.opened || record.dismissed }

  /// Starred here or on any computer its GitHub CLI answered for.
  func starred(_ app: AppModel) -> Bool {
    record.starred || app.hosts.contains { $0.star?.starred == true }
  }

  func phase(_ app: AppModel) -> Phase {
    starring ? .starring : starred(app) ? .starred : .idle
  }

  /// The card and New session's line show: after enough use, until starred, opened or closed, and
  /// while they thank for a star made here.
  func shown(_ app: AppModel) -> Bool {
    if thanking { return true }
    #if DEBUG
      if galleryShown && !record.dismissed && !starred(app) { return true }
    #endif
    return !ended && !starred(app) && record.days.count >= Self.minDays && record.opens >= Self.minOpens
  }

  /// The computer whose GitHub CLI stars: the one chosen on Home's top bar, else the first online
  /// one signed in to GitHub; nil when none can, and Star opens the repository in Safari.
  func via(_ app: AppModel) -> HostModel? {
    if let id = app.hostFilter {
      guard let host = app.host(id), host.state.isConnected, host.star?.gh != false else { return nil }
      return host
    }
    let online = app.hosts.filter(\.state.isConnected)
    return online.first { $0.star?.gh == true } ?? online.first { $0.star != nil && $0.star?.gh == nil }
  }

  /// Asks the online computers that have not said yet whether their GitHub CLI can star.
  func refresh(_ app: AppModel) async {
    for host in app.hosts where host.state.isConnected && host.star == nil {
      await host.readStar()
    }
  }

  /// Stars through the chosen computer's GitHub CLI, or opens the repository in Safari when none
  /// can or it did not.
  func star(_ app: AppModel, open: (URL) -> Void) async {
    guard !starring, !starred(app) else { return }
    guard let host = via(app) else {
      open(Self.repository)
      opened(app)
      return
    }
    let showing = shown(app)
    starring = true
    thanking = showing
    let done = (try? await host.client.star()) ?? false
    starring = false
    guard done else {
      thanking = false
      open(Self.repository)
      opened(app)
      return
    }
    record.starred = true
    burst += 1
    try? await Task.sleep(for: Self.thanks)
    withAnimation(.easeInOut(duration: 0.36)) { thanking = false }
  }

  /// The card or the line was closed: both leave for good, and the online computers' own prompts
  /// end too, as a close on the desktop does.
  func dismiss(_ app: AppModel) {
    withAnimation(.easeInOut(duration: 0.3)) { record.dismissed = true }
    tell(app) { try await $0.dismissStar() }
  }

  /// The repository opened in Safari in place of a star, which ends the computers' prompts too.
  private func opened(_ app: AppModel) {
    record.opened = true
    tell(app) { try await $0.starOpened() }
  }

  /// Sends to every online computer; one that does not know the call keeps its own prompts.
  private func tell(_ app: AppModel, _ call: @escaping @Sendable (HostClient) async throws -> Void) {
    for host in app.hosts where host.state.isConnected {
      let client = host.client
      Task { try? await call(client) }
    }
  }
}

extension HostModel {
  /// Whether its GitHub CLI can star Kettu's repository and whether it did; nil until asked.
  func readStar() async {
    guard let state = try? await client.starState() else { return }
    star = state
  }
}
