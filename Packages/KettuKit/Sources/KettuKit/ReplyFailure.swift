import Foundation
import os

/// Where reading the host's answer to a request failed, and the code it failed with. It goes to the
/// log, so it never holds anything the answer said.
public struct ReplyFailure: Hashable, Sendable {
  public enum Stage: String, Hashable, Sendable {
    /// The answer did not come in whole, or the host answered with an error.
    case receive
    /// Its bytes did not decompress.
    case inflate
    /// Its text is not JSON.
    case parse
    /// Its JSON is not what the method answers with.
    case decode
  }

  public var stage: Stage
  public var code: String

  public init(stage: Stage, code: String) {
    self.stage = stage
    self.code = code
  }

  /// The failure behind an error a request threw; nil for a request that was given up.
  public init?(_ error: any Error) {
    switch error {
    case is CancellationError:
      return nil
    case let error as HostRequestError:
      self = error.reply ?? ReplyFailure(stage: .receive, code: Self.plain(error.code))
    case let error as DecodingError:
      let code =
        switch error {
        case .typeMismatch: "typeMismatch"
        case .valueNotFound: "valueNotFound"
        case .keyNotFound: "keyNotFound"
        case .dataCorrupted: "dataCorrupted"
        @unknown default: "unknown"
        }
      self.init(stage: .decode, code: code)
    default:
      self.init(stage: .receive, code: String((error as NSError).code))
    }
  }

  /// A host's own error code, unless it is no code but words.
  private static func plain(_ code: String) -> String {
    let isCode =
      !code.isEmpty && code.count <= 40 && code.allSatisfy { $0.isASCII && ($0.isLetter || "_-.".contains($0)) }
    return isCode ? code : "other"
  }

  /// The log's line: the method, the stage, the code and how long the request took.
  func line(_ method: String, after elapsed: Duration) -> String {
    "\(method) failed at \(stage.rawValue): \(code), after \(Int(elapsed / .milliseconds(1))) ms"
  }

  func log(_ method: String, after elapsed: Duration) {
    let line = line(method, after: elapsed)
    // A dropped connection or a host's refusal is no fault of the answer's. A notice is still kept
    // for a problem report, as `info` may not be.
    if stage == .receive {
      Logger.remote.notice("\(line, privacy: .public)")
    } else {
      Logger.remote.error("\(line, privacy: .public)")
    }
  }
}
