import Foundation

/// What the Live Activity shows of a state its host sealed: the requests that wait, which always
/// come first, else the running session the device follows, its ended turn, a used-up limit, a
/// brief local optimistic feedback confirmation, a paused/stale sync notice, or a neutral
/// unavailable state when the payload could not be opened or carries zero waiting requests.
public struct LiveActivityShown: Hashable, Sendable {
  public enum Kind: Hashable, Sendable {
    case requests, error, running, ended, limit, feedback, paused, unavailable
  }

  public var kind: Kind
  /// How many requests wait; present and strictly positive only when `kind == .requests`.
  public var count: Int?
  /// The session's title, while the device wants details.
  public var title: String?
  /// What the newest request asks, or how the turn ended.
  public var text: String?
  /// Visual tone for `.feedback` states ("allow", "deny", "option").
  public var feedbackTone: String?
  public var hostName: String?
  /// The id of the host that sealed it, as its notifications name it.
  public var host: String?
  public var sessionId: String?
  public var facts = ActivityFacts()
  /// The newest request as its notification would carry it, when the host sent its answers.
  public var answer: PushNotice?

  /// What a state shows: nil content is one that did not open with this device's key or whose
  /// local snapshot was unavailable, mapped to a neutral `.unavailable` state rather than claiming
  /// requests are waiting.
  public init(_ content: PushContent?) {
    kind = .unavailable
    guard let content else { return }
    host = content.host
    hostName = content.hostName
    switch content.kind {
    case .waiting(let count, _):
      guard count > 0 else { return }
      kind = .requests
      self.count = count
      title = content.title
      text = content.body
      facts = content.facts
      sessionId = content.sessionId
      if let sessionId, let requestId = facts.requestId {
        if facts.risk == .destructive {
          // Destructive permissions only offer Deny and Open on the Lock Screen and Dynamic Island.
          let denyId = facts.denyOnly?.optionId ?? facts.actions?.deny?.optionId
          answer = PushNotice(
            host: content.host, hostName: content.hostName, tag: content.tag, kind: .permission,
            sessionId: sessionId, requestId: requestId, allow: nil, deny: denyId)
        } else if let actions = facts.actions {
          answer = PushNotice(
            host: content.host, hostName: content.hostName, tag: content.tag, kind: .permission,
            sessionId: sessionId, requestId: requestId, allow: actions.allow.optionId, deny: actions.deny?.optionId)
        } else if let denyOnly = facts.denyOnly {
          // Face ID approval lock hides Allow while keeping Deny available without unlocking.
          answer = PushNotice(
            host: content.host, hostName: content.hostName, tag: content.tag, kind: .permission,
            sessionId: sessionId, requestId: requestId, allow: nil, deny: denyOnly.optionId)
        } else if facts.quickOptions != nil {
          // Question quick options or requests without binary actions still need session and
          // request identifiers so LiveActivityIntent can respond to the host.
          answer = PushNotice(
            host: content.host, hostName: content.hostName, tag: content.tag, kind: .permission,
            sessionId: sessionId, requestId: requestId)
        }
      }
    case .error:
      kind = .error
      title = content.title
      text = content.body
      facts = content.facts
      sessionId = content.sessionId
    case .running:
      kind = .running
      title = content.title
      text = content.body
      facts = content.facts
      sessionId = content.sessionId
    case .turnEnded:
      kind = .ended
      title = content.title
      text = content.body
      facts = content.facts
      sessionId = content.sessionId
    case .limit:
      kind = .limit
      title = content.title
      text = content.body
      facts = content.facts
      sessionId = content.sessionId
    case .feedback(let tone):
      kind = .feedback
      feedbackTone = tone
      title = content.title
      text = content.body
      facts = content.facts
      sessionId = content.sessionId
    default:
      // A kind no Live Activity's state takes is shown as unavailable.
      self = LiveActivityShown(nil)
    }
  }

  /// Whether the state has something to show: requests that wait, or the session or limit it
  /// follows. An activity whose state has nothing is ended rather than left on screen.
  public var hasContent: Bool {
    switch kind {
    case .requests: count.map { $0 > 0 } ?? false
    case .error: sessionId != nil || text != nil
    case .running, .ended: sessionId != nil
    case .limit: facts.resetsAt != nil || facts.window != nil
    case .feedback: title != nil || text != nil
    case .paused, .unavailable: false
    }
  }
}

/// Who updates and ends a Live Activity a host started by push: only that host, once the app
/// hands it the activity's token.
public enum LiveActivityOwner: Hashable, Sendable {
  /// The host, by its id in the app.
  case host(String)
  /// None: its attributes do not open with this device's key or name a host the device no longer
  /// has. Nothing would ever update or end it, so it would sit on the island with nothing true to
  /// show until the system ends it hours later; the app ends it.
  case nobody
  /// The device key or the hosts could not be read, as before the first unlock; asked again later.
  case unknown

  public init(attributes sealed: String, opener: PushOpener?, hosts: PushHosts?) {
    // 主 App 本地启动的实时活动直接按标记中的 App 主机 ID 认领，兼容云推送与纯局域网本地模式。
    if let localHostId = LocalActivitySnapshot.parseAttributesHostId(sealed) {
      self = .host(localHostId)
      return
    }
    guard let opener, let hosts else {
      self = .unknown
      return
    }
    guard let content = opener.open(sealed), let host = hosts.host(content.host) else {
      self = .nobody
      return
    }
    self = .host(host.appId)
  }
}
