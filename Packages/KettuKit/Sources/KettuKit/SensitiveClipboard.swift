import Foundation
import UniformTypeIdentifiers

#if canImport(UIKit)
  import UIKit
#endif

/// Writes sensitive values (secrets, tokens, access codes, one-time pairing codes) to the
/// pasteboard without Universal Clipboard sync and with a short automatic expiry.
public enum SensitiveClipboard {
  /// Seconds before iOS automatically clears a sensitive pasteboard entry.
  public static let lifetime: TimeInterval = 60

  /// Portable pasteboard write options so unit tests can verify local-only and expiry settings.
  public struct WriteOptions: Equatable, Sendable {
    public let localOnly: Bool
    public let expirationDate: Date

    public init(localOnly: Bool, expirationDate: Date) {
      self.localOnly = localOnly
      self.expirationDate = expirationDate
    }
  }

  /// Prepares the single plain-text pasteboard item and its local-only, expiring options.
  public static func payload(
    _ value: String,
    now: Date = .now,
    lifetime: TimeInterval = Self.lifetime
  ) -> (items: [[String: String]], options: WriteOptions) {
    let clampedLifetime = max(1, lifetime)
    return (
      items: [[UTType.utf8PlainText.identifier: value]],
      options: WriteOptions(localOnly: true, expirationDate: now.addingTimeInterval(clampedLifetime))
    )
  }

  /// Delivers the prepared pasteboard item and options to a sink.
  public static func write(
    _ value: String,
    now: Date = .now,
    lifetime: TimeInterval = Self.lifetime,
    using sink: ([[String: Any]], WriteOptions) -> Void
  ) {
    let prepared = payload(value, now: now, lifetime: lifetime)
    sink(prepared.items, prepared.options)
  }

  #if canImport(UIKit)
    /// Copies a sensitive value to the local pasteboard only, expiring automatically after
    /// `lifetime` seconds (60 seconds by default).
    @MainActor
    public static func copy(
      _ value: String,
      to pasteboard: UIPasteboard = .general,
      now: Date = .now,
      lifetime: TimeInterval = Self.lifetime
    ) {
      write(value, now: now, lifetime: lifetime) { items, options in
        pasteboard.setItems(
          items,
          options: [
            .localOnly: options.localOnly,
            .expirationDate: options.expirationDate,
          ])
      }
    }
  #endif
}
