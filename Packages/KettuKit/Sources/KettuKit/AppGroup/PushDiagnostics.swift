import Foundation
import Synchronization

/// Lightweight, non-sensitive diagnostic ring buffer persisted in the App Group container so
/// widget and notification extensions can report push-opening failure reasons (without logging any
/// keys, tokens, host identifiers, or notification payloads) for inclusion in phone problem reports.
public struct PushDiagnostics: Codable, Hashable, Sendable {
  public struct Entry: Codable, Hashable, Sendable {
    public var at: Date
    /// Process role: "app", "widgets", "notifications", "share", or "other".
    public var source: String
    /// Short non-sensitive failure reason code (for example "no-hosts", "keychain:-25308",
    /// "aead-fail", "unknown-host:n=1").
    public var code: String

    public init(at: Date, source: String, code: String) {
      self.at = at
      self.source = source
      self.code = code
    }
  }

  public static let maxEntries = 40
  /// Coalesce identical consecutive codes per process within this window to avoid disk churn.
  public static let dedupInterval: TimeInterval = 5

  private static let lastRecorded = Mutex<[String: Date]>([:])
  private static let ioLock = Mutex<Void>(())

  public var entries: [Entry]

  public init(entries: [Entry] = []) {
    self.entries = entries
  }

  /// Derives a fixed non-sensitive process role from the main bundle identifier.
  public static var currentProcessSource: String {
    let id = Bundle.main.bundleIdentifier ?? ""
    if id.hasSuffix(".widgets") { return "widgets" }
    if id.hasSuffix(".notifications") { return "notifications" }
    if id.hasSuffix(".share") { return "share" }
    if id == "cn.sparkon.tutti.ios" || id == "sh.kettu.ios" { return "app" }
    return "other"
  }

  /// Appends an entry while keeping only the newest `maxEntries` entries.
  public mutating func append(_ entry: Entry) {
    entries.append(entry)
    if entries.count > Self.maxEntries {
      entries.removeFirst(entries.count - Self.maxEntries)
    }
  }

  /// Formats entries as plain, redacted lines suitable for attaching to problem reports.
  public func formattedText() -> String {
    entries
      .map { "\($0.at.ISO8601Format()) \($0.source) \($0.code)" }
      .joined(separator: "\n")
  }

  /// Records a non-sensitive diagnostic code into the shared App Group container.
  public static func record(
    code: String,
    source: String = currentProcessSource,
    folder: URL? = AppGroup.container,
    now: Date = .now,
    deduplicate: Bool = true
  ) {
    guard let folder, !code.isEmpty else { return }
    let key = "\(source)|\(code)"
    if deduplicate {
      let shouldSkip = lastRecorded.withLock { seen -> Bool in
        if let prev = seen[key], now.timeIntervalSince(prev) < dedupInterval {
          return true
        }
        seen[key] = now
        return false
      }
      if shouldSkip { return }
    }
    ioLock.withLock { _ in
      let file = AppGroupFile.pushDiagnostics(in: folder)
      var log = file.read() ?? PushDiagnostics()
      log.append(Entry(at: now, source: source, code: code))
      try? file.write(log)
    }
  }
}

extension AppGroupFile {
  /// Non-sensitive push opener diagnostics shared between extensions and the main app.
  public static func pushDiagnostics(in folder: URL) -> Self where Value == PushDiagnostics {
    Self(
      url: folder.appending(path: "push-diagnostics.json"),
      protection: .completeFileProtectionUntilFirstUserAuthentication)
  }
}
