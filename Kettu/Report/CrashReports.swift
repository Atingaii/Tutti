import Foundation
import KettuKit
import MetricKit
import Observation
import os

/// Transfers immutable MetricKit diagnostic payload snapshots across threads to the dedicated
/// large-stack serializer.
private nonisolated struct UncheckedDiagnosticPayloads: @unchecked Sendable {
  let payloads: [MXDiagnosticPayload]
}

/// The crash reports iOS hands this app at its next launch, kept until they are sent or a week has
/// passed: where Kettu stopped, with no messages, code or keys. Home says once that it quit.
@Observable
final class CrashReports: NSObject, MXMetricManagerSubscriber {
  static let shared = CrashReports()

  /// The kept reports, newest first.
  private(set) var files: [URL] = []
  /// A report came that the notice has not been closed for.
  private(set) var notice = false

  private static let seenKey = "crashNoticeSeen"
  private static let kept: TimeInterval = 7 * 24 * 3600

  nonisolated static var folder: URL {
    URL.applicationSupportDirectory.appending(path: "crash-reports", directoryHint: .isDirectory)
  }

  func start() {
    MXMetricManager.shared.add(self)
    load()
    serializeAndKeep(MXMetricManager.shared.pastDiagnosticPayloads)
  }

  nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
    serializeAndKeep(payloads)
  }

  /// Offloads `MXDiagnosticPayload.jsonRepresentation()` onto a dedicated 8 MB stack thread and
  /// bounds deeply nested `subFrames` call-stack trees before handing the serialized data back to
  /// `@MainActor`, preventing `SIGBUS` stack overflows on MetricKit's 512 KB dispatch queue.
  nonisolated private func serializeAndKeep(_ payloads: [MXDiagnosticPayload]) {
    guard !payloads.isEmpty else { return }
    let box = UncheckedDiagnosticPayloads(payloads: payloads)
    LargeStackWorker.shared.enqueue { [self] in
      let crashes = Self.crashes(box.payloads)
      guard !crashes.isEmpty else { return }
      Task { @MainActor in self.keep(crashes) }
    }
  }

  /// The payloads that hold a crash, as when each ended and its bounded JSON.
  nonisolated private static func crashes(_ payloads: [MXDiagnosticPayload]) -> [(ended: Date, json: Data)] {
    payloads.filter { !($0.crashDiagnostics ?? []).isEmpty }.map {
      ($0.timeStampEnd, DiagnosticPayloadSafety.sanitizeDiagnosticJSON($0.jsonRepresentation()))
    }
  }

  private func keep(_ crashes: [(ended: Date, json: Data)]) {
    guard !crashes.isEmpty else { return }
    do {
      try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
      for crash in crashes {
        let file = Self.folder.appending(path: "crash-\(Int(crash.ended.timeIntervalSince1970)).json")
        // iOS hands the past ones again on each launch; one kept or sent already stays as it is.
        guard Date.now.timeIntervalSince(crash.ended) < Self.kept,
          !FileManager.default.fileExists(atPath: file.path()), !sentStamps.contains(file.lastPathComponent)
        else { continue }
        try crash.json.write(to: file, options: .atomic)
      }
    } catch {
      Logger(subsystem: "cn.sparkon.tutti.ios", category: "crash").error(
        "Could not keep a crash report: \(error.localizedDescription)")
    }
    load()
  }

  private func load() {
    let manager = FileManager.default
    let found =
      (try? manager.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey]))
      ?? []
    let now = Date.now
    var kept: [(URL, Date)] = []
    for url in found where url.pathExtension == "json" {
      let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
      if now.timeIntervalSince(date) > Self.kept { try? manager.removeItem(at: url) } else { kept.append((url, date)) }
    }
    files = kept.sorted { $0.1 > $1.1 }.map(\.0)
    let newest = kept.map(\.1).max()
    let seen = UserDefaults.standard.double(forKey: Self.seenKey)
    notice = newest.map { $0.timeIntervalSince1970 > seen } ?? false
  }

  /// The notice was closed or followed: it shows again only for a later crash.
  func closeNotice() {
    UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: Self.seenKey)
    notice = false
  }

  /// The reports sent already, by file name, so iOS handing them again keeps none.
  private var sentStamps: Set<String> {
    get { Set(UserDefaults.standard.stringArray(forKey: "crashReportsSent") ?? []) }
    set { UserDefaults.standard.set(Array(newValue.suffix(50)), forKey: "crashReportsSent") }
  }

  /// Forgets the reports once they were sent.
  func sent() {
    sentStamps.formUnion(files.map(\.lastPathComponent))
    files.forEach { try? FileManager.default.removeItem(at: $0) }
    files = []
    closeNotice()
  }
}
