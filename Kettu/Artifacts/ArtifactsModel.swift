import KettuKit
import Observation
import SwiftUI

/// An artifact on one of the hosts, as the page and the viewer name it.
struct ArtifactRef: Hashable {
  var hostId: String
  var id: String
}

/// The Artifacts page's lists: every connected host's artifacts and those in Recently deleted,
/// read again whenever a host says its list changed, and what each host published.
@Observable
final class ArtifactsModel {
  @ObservationIgnored private static var cachedLive: [String: [ArtifactSummary]] = [:]
  @ObservationIgnored private static var cachedSharing: [String: SharingStatus] = [:]

  private(set) var live: [String: [ArtifactSummary]] = [:]
  private(set) var deleted: [String: [ArtifactSummary]] = [:]
  /// Hosts whose lists have been read at least once.
  private(set) var loaded: Set<String> = []
  private(set) var failures: [String: String] = [:]
  /// What each host that publishes has published.
  private(set) var sharing: [String: SharingStatus] = [:]
  /// What this iPhone kept of an offline host's list, and when it was read.
  private(set) var copies: [String: ArtifactListCopy] = [:]
  var actionError: String?

  /// Updates the lightweight in-memory host snapshot so opening `SessionArtifactsPane` or
  /// `ArtifactsView` renders immediately on Frame 0 before the live refresh completes.
  static func seedLiveCache(hostId: String, artifacts: [ArtifactSummary]) {
    cachedLive[hostId] = artifacts
  }

  /// Pre-populates this model from warm in-memory snapshots for `hosts` without disk or network I/O.
  func seedFromCache(for hosts: [HostModel]) {
    for host in hosts where host.state.isConnected {
      if live[host.id] == nil, let cached = Self.cachedLive[host.id] {
        live[host.id] = cached
        loaded.insert(host.id)
      }
      if sharing[host.id] == nil, let cachedShare = Self.cachedSharing[host.id] {
        sharing[host.id] = cachedShare
      }
    }
  }

  func load(_ host: HostModel, includeDeleted: Bool = true) async {
    do {
      if includeDeleted {
        async let list = host.client.artifacts()
        async let gone = host.client.artifacts(deleted: true)
        let artifacts = try await list
        let deletedArtifacts = try await gone
        if live[host.id] != artifacts { live[host.id] = artifacts }
        if deleted[host.id] != deletedArtifacts { deleted[host.id] = deletedArtifacts }
        Self.cachedLive[host.id] = artifacts
        if failures[host.id] != nil { failures[host.id] = nil }
        ArtifactListCopy(readAt: .now, artifacts: artifacts).saveInBackground(hostId: host.id)
      } else {
        let artifacts = try await host.client.artifacts()
        if live[host.id] != artifacts { live[host.id] = artifacts }
        Self.cachedLive[host.id] = artifacts
        if failures[host.id] != nil { failures[host.id] = nil }
        ArtifactListCopy(readAt: .now, artifacts: artifacts).saveInBackground(hostId: host.id)
      }
    } catch {
      // The footnote names the computer.
      if let words = FailureWords.of(error) { failures[host.id] = words }
    }
    if !loaded.contains(host.id) { loaded.insert(host.id) }
  }

  /// Reads each host and follows its `artifacts.changed` while the page shows.
  func follow(_ hosts: [HostModel], includeDeleted: Bool = true) async {
    await withTaskGroup(of: Void.self) { group in
      for host in hosts {
        group.addTask { await self.follow(host, includeDeleted: includeDeleted) }
      }
    }
  }

  private func follow(_ host: HostModel, includeDeleted: Bool) async {
    let events = host.events()
    await load(host, includeDeleted: includeDeleted)
    if await Self.publishes(host), let status = try? await host.client.sharingStatus() {
      if sharing[host.id] != status { sharing[host.id] = status }
      Self.cachedSharing[host.id] = status
    }
    for await event in events {
      if ArtifactEvent(json: event) == .changed {
        await load(host, includeDeleted: includeDeleted)
      } else if event["type"]?.stringValue == "sharing.changed",
        let status = try? (event["status"] ?? .null).decode(as: SharingStatus.self)
      {
        if sharing[host.id] != status { sharing[host.id] = status }
        Self.cachedSharing[host.id] = status
      }
    }
  }

  /// Who can open an artifact's published page; nil while it isn't published.
  func access(_ hostId: String, _ id: String) -> ShareAccess? { sharing[hostId]?.page(id)?.access }

  /// Whether each host publishes artifacts, asked once per connection: the desktop app does, the
  /// daemon does not.
  private static var publishing: [ObjectIdentifier: Bool] = [:]

  static func publishes(_ host: HostModel) async -> Bool {
    if let known = publishing[ObjectIdentifier(host)] { return known }
    guard let answer = try? await host.client.publishes() else { return false }
    publishing[ObjectIdentifier(host)] = answer
    return answer
  }

  /// Reads this iPhone's copy of each offline host's list off the main thread.
  func readCopiesAsync(_ hosts: [HostModel]) async {
    let missing = hosts.map(\.id).filter { copies[$0] == nil }
    guard !missing.isEmpty else { return }
    let loadedCopies = await Task.detached(priority: .userInitiated) {
      var result: [String: ArtifactListCopy] = [:]
      for id in missing {
        if let copy = ArtifactListCopy.load(hostId: id) {
          result[id] = copy
        }
      }
      return result
    }.value
    for (id, copy) in loadedCopies where copies[id] == nil {
      copies[id] = copy
    }
  }

  /// Synchronous fallback kept for tests/callers outside async contexts.
  func readCopies(_ hosts: [HostModel]) {
    for host in hosts where copies[host.id] == nil {
      copies[host.id] = ArtifactListCopy.load(hostId: host.id)
    }
  }

  func summary(_ ref: ArtifactRef) -> ArtifactSummary? {
    (live[ref.hostId] ?? []).first { $0.id == ref.id } ?? (deleted[ref.hostId] ?? []).first { $0.id == ref.id }
  }

  /// Runs a change and reports a failure; the host's `artifacts.changed` brings the new list.
  func run(_ action: @escaping () async throws -> Void) {
    Task {
      do { try await action() } catch { actionError = FailureWords.of(error) }
    }
  }

  /// 批量将多个产物移入各自主机的「最近删除」，返回成功删除列表以便支持一键撤销。
  /// 使用继承主线程隔离域的并发 `Task` 句柄，规避 Swift 6.4 Release 下 `TaskGroup` 的 region isolation 限制。
  func deleteArtifacts(
    _ targets: [(host: HostModel, artifact: ArtifactSummary)]
  ) async -> [(host: HostModel, artifact: ArtifactSummary)] {
    guard !targets.isEmpty else { return [] }
    let jobs = targets.map { target in
      Task { () -> (host: HostModel, artifact: ArtifactSummary, error: String?) in
        do {
          try await target.host.client.deleteArtifact(target.artifact.id)
          return (target.host, target.artifact, nil)
        } catch {
          return (target.host, target.artifact, FailureWords.of(error) ?? error.localizedDescription)
        }
      }
    }
    var deleted: [(host: HostModel, artifact: ArtifactSummary)] = []
    var firstError: String?
    var failedCount = 0
    for job in jobs {
      let result = await job.value
      if let err = result.error {
        failedCount += 1
        if firstError == nil { firstError = err }
      } else {
        deleted.append((result.host, result.artifact))
      }
    }
    if failedCount > 0 {
      if failedCount == 1, let firstError {
        actionError = firstError
      } else {
        actionError = String(counted: "Couldn't delete ^[\(failedCount) artifact](inflect: true).")
      }
    }
    return deleted
  }

  /// 批量恢复刚删除的产物（用于批量删除后的 Toast「撤销」）。
  func undeleteArtifacts(_ targets: [(host: HostModel, artifact: ArtifactSummary)]) {
    guard !targets.isEmpty else { return }
    Task {
      let jobs = targets.map { target in
        Task { try? await target.host.client.undeleteArtifact(target.artifact.id) }
      }
      for job in jobs { _ = await job.value }
    }
  }
}

/// A host's artifact list as this iPhone last read it, kept in the caches folder so the page can
/// show an offline host's artifacts.
nonisolated struct ArtifactListCopy: Codable {
  var readAt: Date
  var artifacts: [ArtifactSummary]

  /// How the copies' file names start, in the caches folder.
  static let filePrefix = "artifacts-"

  private static func file(_ hostId: String) -> URL {
    let safe = hostId.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
    return URL.cachesDirectory.appending(path: "\(filePrefix)\(safe).json")
  }

  func save(hostId: String) {
    guard let data = try? JSONEncoder().encode(self) else { return }
    try? data.write(to: Self.file(hostId), options: .atomic)
  }

  /// Encodes and writes the cache file on a utility background task so artifact refreshes never
  /// stall the main thread during panel mount or scrolling.
  func saveInBackground(hostId: String) {
    let copy = self
    Task.detached(priority: .utility) {
      copy.save(hostId: hostId)
    }
  }

  static func load(hostId: String) -> ArtifactListCopy? {
    guard let data = try? Data(contentsOf: file(hostId)) else { return nil }
    return try? JSONDecoder().decode(ArtifactListCopy.self, from: data)
  }
}

/// When this iPhone last opened each artifact. The page puts the most recently opened first, and a
/// new version from an agent counts as an opening, as on the desktop.
enum ArtifactOpens {
  private static let key = "artifactOpenedAt"

  static func opened(_ hostId: String, _ id: String) {
    var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
    all["\(hostId)/\(id)"] = Date.now.timeIntervalSince1970 * 1000
    UserDefaults.standard.set(all, forKey: key)
  }

  /// Snapshot of all locally recorded artifact open timestamps (`"\(hostId)/\(id)" -> ms`).
  static func snapshot() -> [String: Double] {
    UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
  }

  /// Each artifact's latest of its opening here and its newest version.
  static func recency(_ hostId: String) -> (ArtifactSummary) -> Double {
    let all = snapshot()
    return { max(all["\(hostId)/\($0.id)"] ?? 0, $0.updatedAt) }
  }
}

/// The order of the page's cards, the desktop's three.
enum ArtifactSort: String {
  case recent, updated, name
}

/// How the page narrows its artifacts.
enum ArtifactGroups {
  /// Whether the title holds the filter's text, ignoring case and accents; a blank filter keeps all.
  static func matches(_ title: String, _ filter: String) -> Bool {
    let wanted = filter.trimmingCharacters(in: .whitespaces)
    return wanted.isEmpty || title.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive]) != nil
  }
}

/// When a version was made, as a card's line and its accessibility value say it.
enum ArtifactTime {
  /// As a card's line says it: now, the time today, yesterday, the weekday this week, else the date.
  static func card(_ ms: Double, now: Date = .now) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let calendar = Calendar.current
    if now.timeIntervalSince(date) < 60 { return String(localized: "now") }
    if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    if calendar.isDateInYesterday(date) { return String(localized: "yesterday") }
    if now.timeIntervalSince(date) < 6 * 86_400 { return date.formatted(.dateTime.weekday(.abbreviated)) }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  static func caption(_ ms: Double, now: Date = .now) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let calendar = Calendar.current
    let time = date.formatted(date: .omitted, time: .shortened)
    if calendar.isDateInToday(date) { return time }
    if calendar.isDateInYesterday(date) { return String(localized: "yesterday \(time)") }
    if calendar.isDate(date, equalTo: now, toGranularity: .year) {
      return date.formatted(.dateTime.month(.abbreviated).day())
    }
    return date.formatted(.dateTime.year().month(.abbreviated).day())
  }
}
