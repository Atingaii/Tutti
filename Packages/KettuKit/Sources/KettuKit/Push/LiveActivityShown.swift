import Foundation

/// What the Live Activity shows of a state its host sealed: the requests that wait, which always
/// come first, else the running session the device follows, its ended turn, with or without tasks
/// left in the background, a used-up limit, a
/// brief local optimistic feedback confirmation, a paused/stale sync notice, or a neutral
/// unavailable state when the payload could not be opened or carries zero waiting requests.
public struct LiveActivityShown: Hashable, Sendable {
  public enum Kind: Hashable, Sendable {
    case requests, error, running, background, ended, limit, feedback, paused, unavailable
  }

  public var kind: Kind
  /// How many requests wait; present and strictly positive only when `kind == .requests`.
  public var count: Int?
  /// The session's title, while the device wants details.
  public var title: String?
  /// What the newest request asks, or how the turn ended.
  public var text: String?
  /// Visual tone for `.feedback` states ("sending", "allow", "deny", "option", "gone").
  public var feedbackTone: String?
  /// Parsed visual tone for `.feedback` cards.
  public var resolvedFeedbackTone: LiveActivityFeedbackTone {
    LiveActivityFeedbackTone(rawTone: feedbackTone)
  }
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
      (title, text) = content.shownText
      facts = content.facts
      sessionId = content.sessionId
      if let sessionId, let requestId = facts.requestId {
        let requestText = (title != nil && !facts.redacted) ? LiveActivityFeedback.normalizeText(text) : nil
        if facts.risk == .destructive {
          // Destructive permissions only offer Deny and Open on the Lock Screen and Dynamic Island.
          let denyId = facts.denyOnly?.optionId ?? facts.actions?.deny?.optionId
          answer = PushNotice(
            host: content.host, hostName: content.hostName, tag: content.tag, kind: .permission,
            sessionId: sessionId, agentId: facts.agentId, requestId: requestId, deny: denyId,
            requestText: requestText)
        } else if facts.requireFaceIDToAllow {
          // Face ID approval lock hides Allow while keeping Deny available without unlocking.
          let denyId = facts.denyOnly?.optionId ?? facts.actions?.deny?.optionId
          if denyId != nil || facts.actions != nil {
            answer = PushNotice(
              host: content.host, hostName: content.hostName, tag: content.tag, kind: .permission,
              sessionId: sessionId, agentId: facts.agentId, requestId: requestId, deny: denyId,
              requestText: requestText)
          }
        } else if let actions = facts.actions {
          answer = PushNotice(
            host: content.host, hostName: content.hostName, tag: content.tag, kind: .permission,
            sessionId: sessionId, agentId: facts.agentId, requestId: requestId, allow: actions.allow.optionId,
            deny: actions.deny?.optionId, requestText: requestText)
        } else if let denyOnly = facts.denyOnly {
          // Face ID approval lock hides Allow while keeping Deny available without unlocking.
          answer = PushNotice(
            host: content.host, hostName: content.hostName, tag: content.tag, kind: .permission,
            sessionId: sessionId, agentId: facts.agentId, requestId: requestId, deny: denyOnly.optionId,
            requestText: requestText)
        } else if facts.quickOptions != nil {
          // Question quick options or requests without binary actions still need session and
          // request identifiers so LiveActivityIntent can respond to the host.
          answer = PushNotice(
            host: content.host, hostName: content.hostName, tag: content.tag, kind: .permission,
            sessionId: sessionId, agentId: facts.agentId, requestId: requestId, requestText: requestText)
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
      kind = content.facts.waitsOnBackground ? .background : .ended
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
    case .running, .background, .ended: sessionId != nil
    case .limit: facts.resetsAt != nil || facts.window != nil
    case .feedback: title != nil || text != nil
    case .paused, .unavailable: false
    }
  }

  /// What to draw once staleness is applied: an expired `.feedback` card stays `.feedback` instead
  /// of claiming the computer has not been heard from for half an hour.
  public func resolvedKind(isStale: Bool) -> Kind {
    if isStale {
      return kind == .feedback ? .feedback : .paused
    }
    switch kind {
    case .requests:
      guard let count, count > 0 else { return .paused }
      return .requests
    case .unavailable, .paused:
      return .paused
    case .error, .running, .background, .ended, .limit, .feedback:
      return kind
    }
  }

  /// How many requests still wait once a confirmation goes stale without a follow-up push, or nil
  /// when none wait or this is not a stale confirmation.
  public func staleWaitingCount(isStale: Bool) -> Int? {
    guard isStale, kind == .feedback, let remaining = facts.feedbackRemaining, remaining > 0 else {
      return nil
    }
    return remaining
  }

  /// Whether the line under the heading is a command or file path rather than the agent's words.
  public var isCodeRequest: Bool {
    ["execute", "edit"].contains(facts.actionKind)
  }

  /// Whether this is a question whose inline options take the space otherwise used by metadata.
  public var hasQuestionOptions: Bool {
    facts.quickOptions?.target == .question && answer != nil
  }

  /// Whether allowing this request cannot be undone.
  public var isDestructiveRequest: Bool {
    facts.risk == .destructive
  }

  /// Whether a caution line is shown under the command (either destructive warning or host caution).
  public var hasRequestCaution: Bool {
    isDestructiveRequest || facts.caution != nil
  }

  /// What it asks, in words: the agent's, the question, or what kind of thing it wants to do.
  public func requestHeading(
    runCommand: String = "Run a command",
    changeFile: String = "Change a file",
    waitingForYou: String = "Waiting for you"
  ) -> String {
    if let ask = facts.ask { return ask }
    guard let text else { return title ?? waitingForYou }
    switch facts.actionKind {
    case "question", "review": return text
    case "edit": return changeFile
    case "execute": return runCommand
    default: return text
    }
  }

  /// The command or file path shown under `heading`; nil when there is no body or it repeats `heading`.
  public func requestCommand(heading: String) -> String? {
    guard let text, text != heading else { return nil }
    let leads = facts.ask == nil ? ["Run ", "Edit "] : ["Run ", "Edit ", "Delete ", "Move ", "Read ", "Fetch "]
    for lead in leads where text.hasPrefix(lead) { return String(text.dropFirst(lead.count)) }
    return text
  }

  /// Layout fit for a command or file path in either the expanded Dynamic Island or Lock Screen card.
  /// Non-code requests have no command to clip and count as whole. Code requests (`execute` / `edit`)
  /// with no displayable command (nil body or body matching `heading`) never count as whole.
  public func commandFit(heading: String, inIsland: Bool) -> AskedSubject.CardCommandFit {
    guard isCodeRequest else {
      return AskedSubject.CardCommandFit(fitsWhole: true, lines: 1)
    }
    guard let command = requestCommand(heading: heading) else {
      return AskedSubject.CardCommandFit(fitsWhole: false, lines: 1)
    }
    let maxLines: Int
    var width: Double
    if inIsland {
      let hasCaution = !hasQuestionOptions && hasRequestCaution
      maxLines = hasCaution ? 1 : 2
      width = AskedSubject.CardCommandFit.expandedIslandWidth
    } else {
      maxLines = 1
      width = AskedSubject.CardCommandFit.lockScreenWidth
      if let added = facts.diffAdded, let removed = facts.diffRemoved {
        let chars = String(added).count + String(removed).count + 3
        width -= Double(chars) * 8.5 + 14
      } else if let count = facts.diffAdded ?? facts.diffRemoved {
        let chars = String(count).count + 1
        width -= Double(chars) * 8.5 + 8
      }
    }
    return AskedSubject.cardCommandFit(
      command,
      maxLines: maxLines,
      availableWidth: max(0, width),
      isCommand: facts.actionKind == "execute")
  }

  /// Whether all of a command or file path is drawn at a readable size, so Allow may be offered.
  public func isShownWhole(heading: String, inIsland: Bool) -> Bool {
    commandFit(heading: heading, inIsland: inIsland).fitsWhole
  }

  /// Primary action button shown alongside Deny for a permission request. Never offers Allow (with
  /// or without Face ID) unless the command or file path is shown whole and non-destructive.
  public func primaryAction(heading: String, inIsland: Bool) -> LiveActivityPrimaryAction {
    guard let answer, !isDestructiveRequest, isShownWhole(heading: heading, inIsland: inIsland) else {
      return .open
    }
    if facts.requireFaceIDToAllow {
      return .allowOnceWithFaceID
    }
    return answer.allow != nil ? .allowOnce : .open
  }
}

/// Primary action offered beside Deny on a Lock Screen card or expanded Dynamic Island.
public enum LiveActivityPrimaryAction: Hashable, Sendable {
  case allowOnce
  case allowOnceWithFaceID
  case open
}

/// Content and queue counts for a brief `.feedback` confirmation card after answering a request.
public struct LiveActivityFeedback: Equatable, Sendable {
  /// The waiting count before this answer, carried from `"Sending…"` to `"Sent"`.
  public var previousCount: Int
  /// Requests still waiting after this answer (`max(0, previousCount - 1)`).
  public var remaining: Int
  /// The answered request's own text when available; nil when missing or redacted so the card never
  /// borrows another request's text.
  public var bodyText: String?

  public init(
    requestText: String?,
    knownPreviousCount: Int?,
    previousShown: LiveActivityShown
  ) {
    let resolvedCount: Int
    if let knownPreviousCount, knownPreviousCount > 0 {
      resolvedCount = knownPreviousCount
    } else if previousShown.kind == .requests {
      resolvedCount = max(1, previousShown.count ?? 1)
    } else if previousShown.kind == .feedback, let previousRemaining = previousShown.facts.feedbackRemaining {
      resolvedCount = max(1, previousRemaining)
    } else {
      resolvedCount = 1
    }
    previousCount = resolvedCount
    remaining = max(0, resolvedCount - 1)
    bodyText = Self.normalizeText(requestText)
  }

  /// Trims whitespace and caps confirmation text length; empty text becomes nil.
  public static func normalizeText(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return nil
    }
    if trimmed.utf16.count <= AttentionParts.maxText { return trimmed }
    return String(trimmed.prefix(AttentionParts.maxText))
  }
}

/// Which remote request answer is being sent from a Live Activity, widget, or notification button.
public enum LiveActivityAnswerAction: Hashable, Sendable {
  case allowOnce
  case allowOption
  case deny
  case questionChoice
  case questionText
}

/// Visual tone for a `.feedback` Live Activity card.
public enum LiveActivityFeedbackTone: String, Hashable, Sendable {
  case sending
  case allow
  case deny
  case option
  case gone

  public init(rawTone: String?) {
    self = rawTone.flatMap(Self.init(rawValue:)) ?? .allow
  }
}

/// Lifecycle phase of answering a request from a Live Activity or notification button.
public enum LiveActivityAnswerPhase: Hashable, Sendable {
  case sending
  case accepted
  case gone
}

/// Copy key and visual tone for each phase of answering a request:
/// - `.sending` never claims an outcome ("Allowing…", "Denying…", "Sending your answer…").
/// - `.accepted` shows the outcome only once the computer accepts the answer.
/// - `.gone` says "Already answered or withdrawn" when the request is no longer waiting.
public struct LiveActivityAnswerDisplay: Equatable, Sendable {
  public var tone: LiveActivityFeedbackTone
  public var headingKey: String
  public var pillKey: String?
  public var showsRemainingSubnote: Bool

  public static func display(for action: LiveActivityAnswerAction, phase: LiveActivityAnswerPhase) -> Self {
    switch phase {
    case .sending:
      let headingKey =
        switch action {
        case .allowOnce, .allowOption: "Allowing…"
        case .deny: "Denying…"
        case .questionChoice, .questionText: "Sending your answer…"
        }
      return Self(tone: .sending, headingKey: headingKey, pillKey: nil, showsRemainingSubnote: false)
    case .accepted:
      switch action {
      case .allowOnce:
        return Self(tone: .allow, headingKey: "Allowed once", pillKey: "Sent", showsRemainingSubnote: true)
      case .allowOption:
        return Self(tone: .allow, headingKey: "Allowed", pillKey: "Sent", showsRemainingSubnote: true)
      case .deny:
        return Self(tone: .deny, headingKey: "Denied", pillKey: "Sent", showsRemainingSubnote: true)
      case .questionChoice:
        return Self(tone: .option, headingKey: "Choice sent", pillKey: "Sent", showsRemainingSubnote: true)
      case .questionText:
        return Self(tone: .option, headingKey: "Answer sent", pillKey: "Sent", showsRemainingSubnote: true)
      }
    case .gone:
      return Self(
        tone: .gone, headingKey: "Already answered or withdrawn", pillKey: nil, showsRemainingSubnote: false)
    }
  }

  /// Whether a local notification should inform the user that an already-gone request's answer
  /// was not used (always for notification action buttons, or when no Live Activity was active).
  public static func shouldNotifyGone(fromNotification: Bool, hadActiveLiveActivity: Bool) -> Bool {
    fromNotification || !hadActiveLiveActivity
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
