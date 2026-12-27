import Foundation
import KettuKit
import MetricKit
import os

private nonisolated struct UncheckedMetricPayloads: @unchecked Sendable {
  let payloads: [MXMetricPayload]
}

private nonisolated struct UncheckedMetricDiagnostics: @unchecked Sendable {
  let payloads: [MXDiagnosticPayload]
}

/// What iOS measures of this app in builds from TestFlight and the App Store, kept for 30 days so a
/// problem report can carry it: each day's launch times, hang time and exits, memory exits
/// included, and the hangs and slow launches it caught with where the main thread was, each as iOS
/// wrote it.
final class MetricReports: NSObject, MXMetricManagerSubscriber {
  static let shared = MetricReports()

  nonisolated static var folder: URL {
    URL.applicationSupportDirectory.appending(path: "metric-reports", directoryHint: .isDirectory)
  }
  nonisolated private static let kept: TimeInterval = 30 * 24 * 3600

  func start() {
    MXMetricManager.shared.add(self)
    let pastMetrics = UncheckedMetricPayloads(payloads: MXMetricManager.shared.pastPayloads)
    let pastDiagnostics = UncheckedMetricDiagnostics(payloads: MXMetricManager.shared.pastDiagnosticPayloads)
    guard !pastMetrics.payloads.isEmpty || !pastDiagnostics.payloads.isEmpty else { return }
    LargeStackWorker.shared.enqueue {
      Self.keep(
        pastMetrics.payloads.compactMap(Self.daily)
          + pastDiagnostics.payloads.compactMap(Self.caught))
    }
  }

  nonisolated func didReceive(_ payloads: [MXMetricPayload]) {
    guard !payloads.isEmpty else { return }
    let box = UncheckedMetricPayloads(payloads: payloads)
    LargeStackWorker.shared.enqueue {
      Self.keep(box.payloads.compactMap(Self.daily))
    }
  }

  nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
    guard !payloads.isEmpty else { return }
    let box = UncheckedMetricDiagnostics(payloads: payloads)
    LargeStackWorker.shared.enqueue {
      Self.keep(box.payloads.compactMap(Self.caught))
    }
  }

  /// The kept reports, newest first; those older than 30 days are deleted.
  var files: [URL] {
    let manager = FileManager.default
    let found =
      (try? manager.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey]))
      ?? []
    var kept: [(URL, Date)] = []
    for url in found where url.pathExtension == "json" {
      let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .now
      if Date.now.timeIntervalSince(date) > Self.kept {
        try? manager.removeItem(at: url)
      } else {
        kept.append((url, date))
      }
    }
    return kept.sorted { $0.1 > $1.1 }.map(\.0)
  }

  /// A day's launch, responsiveness and exit metrics, without the rest of what iOS counts.
  nonisolated private static func daily(_ payload: MXMetricPayload) -> (name: String, json: Data)? {
    let parts: [String: Any?] = [
      "launches": payload.applicationLaunchMetrics.map { object($0.jsonRepresentation()) },
      "responsiveness": payload.applicationResponsivenessMetrics.map { object($0.jsonRepresentation()) },
      "exits": payload.applicationExitMetrics.map { object($0.jsonRepresentation()) },
    ]
    guard parts.values.contains(where: { $0 != nil }) else { return nil }
    return report("metrics", payload.timeStampEnd, payload.metaData, payload.latestApplicationVersion, parts)
  }

  /// The hangs and slow launches iOS caught, without its other diagnostics.
  nonisolated private static func caught(_ payload: MXDiagnosticPayload) -> (name: String, json: Data)? {
    let hangs = (payload.hangDiagnostics ?? []).map { object($0.jsonRepresentation()) }
    let launches = (payload.appLaunchDiagnostics ?? []).map { object($0.jsonRepresentation()) }
    guard !hangs.isEmpty || !launches.isEmpty else { return nil }
    return report(
      "hangs", payload.timeStampEnd, nil, nil, ["hangs": hangs, "slowLaunches": launches.isEmpty ? nil : launches])
  }

  nonisolated private static func report(
    _ kind: String, _ end: Date, _ meta: MXMetaData?, _ version: String?, _ parts: [String: Any?]
  ) -> (name: String, json: Data)? {
    var json = parts.compactMapValues { $0 }
    json["timeStampEnd"] = end.formatted(.iso8601)
    if let version { json["appVersion"] = version }
    if let meta { json["metaData"] = object(meta.jsonRepresentation()) }
    guard let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
    else { return nil }
    return ("\(kind)-\(Int(end.timeIntervalSince1970)).json", data)
  }

  nonisolated private static func object(_ data: Data) -> Any {
    let bounded = DiagnosticPayloadSafety.sanitizeDiagnosticJSON(data)
    return (try? JSONSerialization.jsonObject(with: bounded)) ?? [:]
  }

  nonisolated private static func keep(_ reports: [(name: String, json: Data)]) {
    guard !reports.isEmpty else { return }
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      for report in reports {
        let file = folder.appending(path: report.name)
        // iOS hands the past ones again on each launch.
        guard !FileManager.default.fileExists(atPath: file.path()) else { continue }
        try report.json.write(to: file, options: .atomic)
      }
    } catch {
      Logger(subsystem: "cn.sparkon.tutti.ios", category: "metrics").error(
        "Could not keep a metric report: \(error.localizedDescription)")
    }
  }
}
