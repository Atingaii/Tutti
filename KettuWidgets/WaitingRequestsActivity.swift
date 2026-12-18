import ActivityKit
import AppIntents
import KettuKit
import SwiftUI
import WidgetKit
import os

/// Live Activity (Lock Screen banner + Dynamic Island) driven by either local App Group snapshots
/// or sealed APNs pushes decrypted with the dedicated Live Activity key.
///
/// Unified priority order: waiting > error > running > ended > limit, plus brief local `.feedback`
/// confirmation after interactive taps and an actionable `.paused` state when stale/disconnected.
struct WaitingRequestsActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: WaitingRequestsAttributes.self) { context in
      let shown = LiveShown(context.state, isStale: context.isStale)
      ActivityCard(shown: shown)
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 15, trailing: 16))
        .environment(\.colorScheme, .dark)
        .activityBackgroundTint(LiveInk.ground)
        .activitySystemActionForegroundColor(.white)
        .widgetURL(shown.url)
    } dynamicIsland: { context in
      let shown = LiveShown(context.state, isStale: context.isStale)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          IslandExpandedLeading(shown: shown)
            .environment(\.colorScheme, .dark)
            .padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          IslandExpandedTrailing(shown: shown)
            .environment(\.colorScheme, .dark)
            .padding(.trailing, 4)
        }
        DynamicIslandExpandedRegion(.bottom) {
          IslandExpandedBottom(shown: shown)
            .environment(\.colorScheme, .dark)
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        }
      } compactLeading: {
        IslandLeading(shown: shown).environment(\.colorScheme, .dark)
      } compactTrailing: {
        IslandTrailing(shown: shown).environment(\.colorScheme, .dark)
      } minimal: {
        IslandMinimal(shown: shown).environment(\.colorScheme, .dark)
      }
      .widgetURL(shown.url)
      .keylineTint(shown.keylineTint)
    }
  }
}

/// Shared dark-glass color tokens for the Dynamic Island and Lock Screen Live Activity surfaces.
enum LiveInk {
  static let ground = Color(red: 14 / 255, green: 16 / 255, blue: 22 / 255).opacity(0.80)
  static let primary = Color.white
  static let secondary = Color.white.opacity(0.76)
  static let tertiary = Color.white.opacity(0.56)
  static let faint = Color.white.opacity(0.38)
  static let surface = Color.white.opacity(0.14)
  static let well = Color.white.opacity(0.10)
  static let wellBorder = Color.white.opacity(0.08)
  static let primaryFill = Color(red: 91 / 255, green: 154 / 255, blue: 1).opacity(0.30)
  static let primaryText = Color(hex: 0xC2DCFF)
  static let danger = Color(hex: 0xFF6E66)
  static let dangerFill = Color(hex: 0xFF5F57).opacity(0.20)
  static let dangerText = Color(hex: 0xFF9C97)
  static let dangerWell = Color(hex: 0xFF5F57).opacity(0.14)
  static let dangerWellText = Color(hex: 0xFFB4AE)
  static let success = Color(hex: 0x43CB8C)
  static let successFill = Color(hex: 0x43CB8C).opacity(0.20)
  static let successText = Color(hex: 0x7CE6B4)
  static let attention = Color(hex: 0xFA6E28)
  static let attentionFill = Color(hex: 0xFA6E28).opacity(0.22)
  static let attentionText = Color(hex: 0xFF9F6D)
  static let fox = Color(hex: 0xFF6A2B)
  static let control = Color(hex: 0x69A7FF)
  static let runFill = Color(hex: 0x69A7FF).opacity(0.18)
  static let runText = Color(hex: 0xA7CCFF)
  static let bad = Color(hex: 0xFF5F57)
  static let add = Color(hex: 0x5CC08E)
  static let del = Color(hex: 0xFF7E78)
  static let track = Color.white.opacity(0.20)
}

/// View model wrapping a decoded Live Activity state, deep-link URL, privacy flag, and compact copy.
struct LiveShown {
  private static let logger = Logger(subsystem: "cn.sparkon.tutti.ios.widgets", category: "live-activity")

  var shown: LiveActivityShown
  var url: URL?
  var host: PushHosts.Host?
  var localPlatform: String?
  var isStale: Bool

  init(_ state: WaitingRequestsAttributes.ContentState, isStale: Bool = false) {
    self.isStale = isStale
    if let marker = LocalActivitySnapshot.parseStateMarker(state.sealed) {
      let matched = AppGroup.container.flatMap {
        AppGroupFile.liveActivity(in: $0).read()?.entry(hostId: marker.hostId, token: marker.token)
      }
      let content = matched.flatMap { PushContent(localJSON: $0.payload) }
      if content == nil {
        Self.logger.info("Local Live Activity token missing from snapshot; rendering sync-paused state")
      }
      shown = LiveActivityShown(content)
      host = nil
      localPlatform = matched?.platform
      url = Self.link(shown, appId: matched?.appHostId, isStale: isStale)
      return
    }
    let content = Self.open(state.sealed)
    shown = LiveActivityShown(content)
    host = content.flatMap { content in
      AppGroup.container.flatMap { AppGroupFile.pushHosts(in: $0).read()?.host(content.host) }
    }
    localPlatform = nil
    url = Self.link(shown, appId: host?.appId, isStale: isStale)
  }

  init(shown: LiveActivityShown, host: PushHosts.Host? = nil, isStale: Bool = false) {
    self.shown = shown
    self.host = host
    self.localPlatform = nil
    self.isStale = isStale
    url = Self.link(shown, appId: host?.appId, isStale: isStale)
  }

  private static func open(_ sealed: String) -> PushContent? {
    #if DEBUG
      if sealed.hasPrefix("gallery:"), let data = Data(base64Encoded: String(sealed.dropFirst(8))),
        let json = try? JSONDecoder().decode(JSONValue.self, from: data)
      {
        return PushContent.unsealed(json)
      }
    #endif
    return PushOpener.sharedForLiveActivity()?.open(sealed)
  }

  /// Resolves the tap destination URL: usage page for limits, session page for session states,
  /// or home for sync-paused fallback so tapping "Sync in Tutti" always opens the app cleanly.
  private static func link(_ shown: LiveActivityShown, appId: String?, isStale: Bool) -> URL? {
    if isStale || shown.kind == .unavailable || shown.kind == .paused {
      return URL(string: "kettu://home")
    }
    guard let appId else { return URL(string: "kettu://home") }
    var link = URLComponents()
    link.scheme = "kettu"
    if shown.kind == .limit {
      link.host = "usage"
      link.queryItems = [URLQueryItem(name: "host", value: appId)]
    } else if let sessionId = shown.sessionId {
      link.host = "session"
      link.queryItems = [URLQueryItem(name: "host", value: appId), URLQueryItem(name: "id", value: sessionId)]
    } else {
      link.host = "home"
    }
    return link.url
  }

  /// Effective display kind: maps expired (`isStale`), empty, or undecodable payloads to the
  /// actionable `.paused` ("Sync paused") state so no blank placeholder island ever lingers.
  var effectiveKind: LiveActivityShown.Kind {
    if isStale {
      return .paused
    }
    switch shown.kind {
    case .requests:
      guard let count = shown.count, count > 0 else { return .paused }
      return .requests
    case .unavailable, .paused:
      return .paused
    case .error, .running, .ended, .limit, .feedback:
      return shown.kind
    }
  }

  /// Dynamic Island keyline tint matching the semantic state.
  var keylineTint: Color {
    switch effectiveKind {
    case .requests: LiveInk.attention
    case .error, .limit: LiveInk.bad
    case .running: LiveInk.control
    case .ended: LiveInk.success
    case .feedback: isDenyFeedback ? LiveInk.bad : LiveInk.success
    case .paused, .unavailable: LiveInk.faint
    }
  }

  var isDenyFeedback: Bool { shown.feedbackTone == "deny" }

  /// Whether Lock Screen details are hidden across any state (explicit `redacted` flag or
  /// host-redacted payload missing titles/details).
  var isPrivacyHidden: Bool {
    if shown.facts.redacted { return true }
    switch effectiveKind {
    case .requests:
      return shown.text == nil && shown.title == nil
    case .running, .error, .ended:
      return shown.title == nil && shown.text == nil && shown.facts.agentId == nil
    case .limit:
      return shown.facts.planLabel == nil && shown.facts.redacted
    case .feedback, .paused, .unavailable:
      return false
    }
  }

  /// Waiting request count label with proper English singular/plural grammar.
  var countLine: String {
    let count = max(1, shown.count ?? 1)
    if count == 1 {
      return String(localized: "1 needs you")
    }
    return String(localized: "\(count) need you")
  }

  var ask: String? { shown.text ?? shown.title }
  var session: String? { shown.text == nil ? nil : shown.title }
  var platform: String? { localPlatform ?? host?.platform }

  /// Short semantic header verb on the leading side of the expanded Dynamic Island.
  var requestHeading: String {
    if isPrivacyHidden { return "Tutti" }
    switch shown.facts.actionKind {
    case "question": return String(localized: "Question")
    case "execute": return String(localized: "Command")
    case "edit": return String(localized: "Edit file")
    case "review": return String(localized: "Review step")
    default:
      if let text = shown.text {
        if text.hasPrefix("Run ") { return String(localized: "Command") }
        if text.hasPrefix("Edit ") { return String(localized: "Edit file") }
      }
      return String(localized: "Needs you")
    }
  }

  /// Semantic icon matching the waiting request kind.
  var requestIcon: ImageResource {
    switch shown.facts.actionKind {
    case "question": return .chatQuestion
    case "edit": return .fileEdit
    case "review": return .review
    case "execute": return .terminal
    default:
      if let text = shown.text, text.hasPrefix("Edit ") { return .fileEdit }
      return .terminal
    }
  }

  /// Strips redundant "Run " / "Edit " prefixes when paired with a matching semantic icon.
  var cleanAskBody: String? {
    guard let text = shown.text else { return nil }
    if text.hasPrefix("Run "), requestIcon == .terminal {
      return String(text.dropFirst(4))
    }
    if text.hasPrefix("Edit "), requestIcon == .fileEdit {
      return String(text.dropFirst(5))
    }
    return text
  }

  /// Full reset label such as "Resets 11:20", including weekday when crossing midnight.
  var resetsLine: String? {
    guard let resetsAt = shown.facts.resetsAt else { return nil }
    let when =
      Calendar.current.isDateInToday(resetsAt)
      ? resetsAt.formatted(date: .omitted, time: .shortened)
      : resetsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    return String(localized: "Resets \(when)")
  }

  /// Ultra-short reset timestamp ("11:20" or "Thu") for the compact Dynamic Island trailing slot.
  var resetsCompact: String? {
    guard let resetsAt = shown.facts.resetsAt else { return nil }
    if Calendar.current.isDateInToday(resetsAt) {
      return resetsAt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())
    }
    return resetsAt.formatted(.dateTime.weekday(.abbreviated))
  }

  /// Plan limit heading ("5-hour limit reached" or "Plan limit reached").
  var limitTitle: String {
    shown.facts.window.map { String(localized: "\($0) limit reached") } ?? String(localized: "Plan limit reached")
  }

  /// Completed turn summary line combining reply summary or changed file count.
  var endedSummary: String? {
    if let text = shown.text, !text.isEmpty { return text }
    if let files = shown.facts.changedFiles, files > 0 {
      return files == 1 ? String(localized: "1 file changed") : String(localized: "\(files) files changed")
    }
    return nil
  }

  /// Human-readable phase fallback when no active tool or plan step title is present.
  var phaseLabel: String? {
    switch shown.facts.phase {
    case "thinking": return String(localized: "Thinking…")
    case "writing": return String(localized: "Writing reply…")
    case "execute": return String(localized: "Running command")
    case "edit": return String(localized: "Editing files")
    case "read": return String(localized: "Reading files")
    case "search": return String(localized: "Searching codebase")
    case "fetch": return String(localized: "Fetching web")
    case "compacting": return String(localized: "Compacting context…")
    case "waiting_background": return String(localized: "Waiting for background task")
    case "working": return String(localized: "Working…")
    default: return nil
    }
  }

  /// Icon for the live running activity slot (preferring tool kind, falling back to phase).
  var runningActivityIcon: ImageResource {
    switch shown.facts.activityKind ?? shown.facts.phase {
    case "execute": return .terminal
    case "edit", "delete", "move": return .fileEdit
    case "read": return .fileView
    case "search": return .search
    case "fetch": return .globe
    case "thinking": return .think
    case "writing": return .edit
    default: return .activity
    }
  }

  /// Whether the running activity text should render in a monospaced font.
  var isRunningMono: Bool {
    switch shown.facts.activityKind {
    case "execute", "edit", "delete", "move", "read": return true
    default: return false
    }
  }

  /// Trailing badge shown when more than one session is running concurrently ("+N running").
  var extraRunningText: String? {
    guard let count = shown.facts.runningCount, count > 1 else { return nil }
    return String(localized: "+\(count - 1) running")
  }

  /// Sync-paused message naming the computer when known, never using the internal term "host".
  var pausedMessage: String {
    if let computer = shown.hostName, !computer.isEmpty {
      return String(localized: "No word from \(computer) for 30 min. Dismiss it, or open Kettu to sync.")
    }
    return String(localized: "No word from your computer for 30 min. Dismiss it, or open Tutti to sync.")
  }
}

extension LiveShown {
  /// Compact duration string: "1m 04s", "45s", "1h 12m".
  static func duration(_ seconds: TimeInterval) -> String {
    let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 3600 ? [.minutes, .seconds] : [.hours, .minutes]
    return Duration.seconds(seconds.rounded()).formatted(.units(allowed: units, width: .narrow))
  }
}

// MARK: Lock Screen Banner

private struct ActivityCard: View {
  let shown: LiveShown

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      switch shown.effectiveKind {
      case .requests: requests
      case .error: errorView
      case .running: running
      case .ended: ended
      case .limit: limit
      case .feedback: feedbackView
      case .paused, .unavailable: pausedView
      }
    }
    .foregroundStyle(LiveInk.primary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// Actionable sync-paused card replacing legacy blank placeholders when stale or disconnected.
  @ViewBuilder private var pausedView: some View {
    HStack(spacing: 8) {
      Image(icon: .wifiOff)
        .font(.system(size: 16))
        .foregroundStyle(LiveInk.tertiary)
      Text("Live Activity sync paused")
        .font(.system(size: 14.5, weight: .semibold))
        .foregroundStyle(LiveInk.primary)
        .lineLimit(1)
      Spacer(minLength: 8)
    }
    Text(shown.pausedMessage)
      .font(.system(size: 13))
      .foregroundStyle(LiveInk.secondary)
      .lineLimit(2)
      .padding(.top, 7)
    HStack(spacing: 8) {
      Button(intent: DismissActivityIntent()) {
        Text("Dismiss")
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(LiveInk.primary)
          .frame(maxWidth: .infinity, minHeight: 34)
          .background(LiveInk.surface, in: Capsule())
      }
      .buttonStyle(.plain)

      Text("Sync in Tutti")
        .font(.system(size: 13.5, weight: .medium))
        .foregroundStyle(LiveInk.primaryText)
        .frame(maxWidth: .infinity, minHeight: 34)
        .background(LiveInk.primaryFill, in: Capsule())
    }
    .padding(.top, 10)
  }

  /// Brief 1.2s optimistic confirmation banner rendered right after tapping an interactive action.
  @ViewBuilder private var feedbackView: some View {
    let deny = shown.isDenyFeedback
    HStack(spacing: 8) {
      LiveMark(agentId: shown.shown.facts.agentId, size: 20)
      Text(verbatim: shown.shown.title ?? (deny ? String(localized: "Denied") : String(localized: "Sent")))
        .font(.system(size: 14.5, weight: .semibold))
        .foregroundStyle(deny ? LiveInk.dangerText : LiveInk.success)
        .lineLimit(1)
      Spacer(minLength: 8)
      if let pill = shown.shown.facts.feedbackPill {
        Text(verbatim: pill)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(LiveInk.tertiary)
          .lineLimit(1)
      }
    }
    if let body = shown.shown.text {
      HStack(spacing: 7) {
        Image(icon: deny ? .close : .checkCircle)
          .font(.system(size: 15))
          .foregroundStyle(deny ? LiveInk.danger : LiveInk.success)
        Text(verbatim: body)
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(deny ? LiveInk.dangerWellText : LiveInk.successText)
          .lineLimit(1)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        deny ? LiveInk.dangerWell : LiveInk.successFill,
        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
      )
      .padding(.top, 9)
    }
    HostLine(
      session: shown.shown.facts.feedbackSubnote,
      hostName: shown.shown.hostName, platform: shown.platform
    )
    .padding(.top, 7)
  }

  /// Waiting permission / question banner with full privacy redaction and Face ID lock support.
  @ViewBuilder private var requests: some View {
    if shown.isPrivacyHidden {
      HStack(spacing: 8) {
        LiveMark(agentId: nil, size: 20)
        WaitHaloDot(size: 7, color: LiveInk.attention)
        Text(shown.countLine)
          .font(.system(size: 14.5, weight: .semibold))
          .lineLimit(1)
        Spacer(minLength: 8)
        if let since = shown.shown.facts.since {
          Text(
            "Waiting \(Text(.currentDate, format: .offset(to: since, allowedFields: [.hour, .minute], maxFieldCount: 1, sign: .never)))"
          )
          .font(.system(size: 12.5, weight: .medium))
          .monospacedDigit()
          .foregroundStyle(LiveInk.tertiary)
          .lineLimit(1)
          .multilineTextAlignment(.trailing)
        } else if let host = shown.shown.hostName {
          Text(verbatim: host)
            .font(.system(size: 12.5))
            .foregroundStyle(LiveInk.tertiary)
            .lineLimit(1)
        }
      }
      PrivacyWell(
        text: String(localized: "Lock Screen details hidden · Tap to open Tutti"),
        iconColor: LiveInk.attention
      )
      .padding(.top, 10)
    } else {
      HStack(spacing: 8) {
        LiveMark(agentId: shown.shown.facts.agentId, size: 20)
        WaitHaloDot(size: 7, color: LiveInk.attention)
        Text(shown.countLine)
          .font(.system(size: 14.5, weight: .semibold))
          .lineLimit(1)
        Spacer(minLength: 8)
        if let since = shown.shown.facts.since {
          Text(
            "Waiting \(Text(.currentDate, format: .offset(to: since, allowedFields: [.hour, .minute], maxFieldCount: 1, sign: .never)))"
          )
          .font(.system(size: 12.5, weight: .medium))
          .monospacedDigit()
          .foregroundStyle(LiveInk.tertiary)
          .lineLimit(1)
          .multilineTextAlignment(.trailing)
        }
      }
      if let body = shown.cleanAskBody ?? shown.ask {
        RequestWell(
          text: body,
          mono: shown.requestIcon == .terminal || shown.requestIcon == .fileEdit,
          diffAdded: shown.shown.facts.diffAdded,
          diffRemoved: shown.shown.facts.diffRemoved
        )
        .padding(.top, 9)
      }
      let quick = shown.shown.facts.quickOptions
      let hidesHostLine =
        quick != nil && (quick?.items.count ?? 0) >= 2 && !shown.shown.facts.requireFaceIDToAllow
        && shown.shown.facts.risk != .destructive
      if !hidesHostLine {
        HostLine(session: shown.session, hostName: shown.shown.hostName, platform: shown.platform)
          .padding(.top, 6)
      }
      if shown.shown.facts.risk == .destructive {
        DestructiveButtons(answer: shown.shown.answer, height: 39).padding(.top, 11)
      } else if shown.shown.facts.requireFaceIDToAllow {
        FaceIDLockedButtons(answer: shown.shown.answer, height: 39).padding(.top, 11)
      } else if let quick, let answer = shown.shown.answer {
        QuickOptionsView(answer: answer, quick: quick, compact: false).padding(.top, 10)
      } else if let answer = shown.shown.answer {
        AnswerButtons(answer: answer, height: 39).padding(.top, 11)
      } else {
        OpenInAppBannerButton(height: 39).padding(.top, 11)
      }
    }
  }

  /// Running session card with native ticking timer, mini step trail, and privacy redaction.
  @ViewBuilder private var running: some View {
    HStack(spacing: 8) {
      LiveMark(agentId: shown.isPrivacyHidden ? nil : shown.shown.facts.agentId, size: 20)
      RunPulseDot(size: 7)
      Text(
        verbatim: shown.isPrivacyHidden
          ? String(localized: "Running session") : (shown.shown.title ?? String(localized: "Running"))
      )
      .font(.system(size: 14.5, weight: .semibold))
      .lineLimit(1)
      Spacer(minLength: 8)
      if let started = shown.shown.facts.turnStartedAt {
        LiveElapsedTimer(started: started)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(LiveInk.runText)
          .layoutPriority(1)
      }
    }

    if shown.isPrivacyHidden {
      PrivacyWell(text: String(localized: "Details hidden · Tap to view")).padding(.top, 9)
    } else if let plan = shown.shown.facts.plan {
      PlanStepTrailCard(shown: shown, plan: plan, compact: false)
        .padding(.top, 9)
    } else if let text = shown.shown.text, !text.isEmpty {
      RunningActivityWell(icon: shown.runningActivityIcon, text: text, mono: shown.isRunningMono)
        .padding(.top, 9)
    } else if let phase = shown.phaseLabel {
      RunningActivityWell(icon: shown.runningActivityIcon, text: phase, mono: false)
        .padding(.top, 9)
    }

    HostLine(
      session: nil,
      hostName: shown.shown.hostName,
      platform: shown.platform,
      projectName: shown.isPrivacyHidden ? nil : shown.shown.facts.projectName,
      trailingText: shown.extraRunningText
    )
    .padding(.top, 7)
  }

  /// Finished turn banner with duration, summary, privacy redaction, and one-tap Dismiss.
  @ViewBuilder private var ended: some View {
    HStack(spacing: 8) {
      LiveMark(agentId: shown.isPrivacyHidden ? nil : shown.shown.facts.agentId, size: 20)
      Text(
        verbatim: shown.isPrivacyHidden
          ? String(localized: "Turn finished") : (shown.shown.title ?? String(localized: "Session"))
      )
      .font(.system(size: 14.5, weight: .semibold))
      .lineLimit(1)
      Spacer(minLength: 8)
      if let worked = shown.shown.facts.worked {
        Text(verbatim: LiveShown.duration(worked))
          .font(.system(size: 12.5, weight: .medium))
          .monospacedDigit()
          .foregroundStyle(LiveInk.successText)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      } else {
        Text("Now")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(LiveInk.tertiary)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
    }
    if shown.isPrivacyHidden {
      PrivacyWell(text: String(localized: "A turn finished · Auto-dismisses in 2m")).padding(.top, 9)
    } else {
      HStack(spacing: 7) {
        Image(icon: .checkCircle).font(.system(size: 17)).foregroundStyle(LiveInk.success)
        if let summary = shown.endedSummary {
          Text("Finished · \(summary)")
            .foregroundStyle(LiveInk.successText)
            .lineLimit(1)
        } else {
          Text("Finished")
            .foregroundStyle(LiveInk.successText)
            .lineLimit(1)
        }
      }
      .font(.system(size: 13.5, weight: .medium))
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(LiveInk.successFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .padding(.top, 9)
    }
    HStack(spacing: 8) {
      HostLine(
        session: nil,
        hostName: shown.shown.hostName,
        platform: shown.platform,
        projectName: shown.isPrivacyHidden ? nil : shown.shown.facts.projectName)
      Spacer(minLength: 6)
      DismissPillButton(title: String(localized: "Dismiss"), dismissKey: shown.shown.facts.dismissKey)
    }
    .padding(.top, 7)
  }

  /// Failed turn banner with exit code, error summary, privacy redaction, and one-tap Dismiss.
  @ViewBuilder private var errorView: some View {
    HStack(spacing: 8) {
      LiveMark(agentId: shown.isPrivacyHidden ? nil : shown.shown.facts.agentId, size: 20)
      Text(
        verbatim: shown.isPrivacyHidden
          ? String(localized: "Session failed") : (shown.shown.title ?? String(localized: "Session"))
      )
      .font(.system(size: 14.5, weight: .semibold))
      .lineLimit(1)
      Spacer(minLength: 8)
      if let code = shown.shown.facts.exitCode {
        Text("Exit \(code)")
          .font(.system(size: 12.5, weight: .semibold))
          .monospacedDigit()
          .foregroundStyle(LiveInk.danger)
      } else {
        Text("Failed")
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(LiveInk.danger)
      }
    }
    if shown.isPrivacyHidden {
      HStack(spacing: 7) {
        Image(icon: .lock).font(.system(size: 14)).foregroundStyle(LiveInk.dangerText)
        Text("A session failed · Tap to inspect")
          .font(.system(size: 13))
          .foregroundStyle(LiveInk.dangerWellText)
          .lineLimit(1)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(LiveInk.dangerWell, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .padding(.top, 9)
    } else {
      HStack(spacing: 7) {
        Image(icon: .alert).font(.system(size: 15)).foregroundStyle(LiveInk.danger)
        Text(verbatim: shown.shown.text ?? String(localized: "Turn failed"))
          .font(.system(size: 13, design: .monospaced))
          .foregroundStyle(LiveInk.dangerWellText)
          .lineLimit(1)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(LiveInk.dangerWell, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .padding(.top, 9)
    }
    HStack(spacing: 8) {
      HostLine(
        session: nil,
        hostName: shown.shown.hostName,
        platform: shown.platform,
        projectName: shown.isPrivacyHidden ? nil : shown.shown.facts.projectName)
      Spacer(minLength: 6)
      DismissPillButton(title: String(localized: "Dismiss"), dismissKey: shown.shown.facts.dismissKey)
    }
    .padding(.top, 7)
  }

  /// Session-blocking plan limit banner with reset time, paused count, and one-tap Got it dismiss.
  @ViewBuilder private var limit: some View {
    HStack(spacing: 8) {
      LimitRing(percent: 100, size: 19, width: 2.8)
      Text(shown.limitTitle)
        .font(.system(size: 14.5, weight: .semibold))
        .lineLimit(1)
      Spacer(minLength: 8)
      if let resets = shown.resetsLine {
        Text(verbatim: resets)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(LiveInk.dangerText)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
    }
    if !shown.isPrivacyHidden, shown.shown.facts.planLabel != nil || shown.shown.facts.agentId != nil {
      HStack(spacing: 7) {
        if let agentId = shown.shown.facts.agentId {
          AgentMark(agentId, size: 17)
        }
        Text(verbatim: shown.shown.facts.planLabel ?? shown.shown.title ?? String(localized: "Plan limits"))
          .font(.system(size: 14, weight: .medium))
          .lineLimit(1)
        Spacer(minLength: 8)
        if let paused = shown.shown.facts.pausedSessions {
          Text(paused == 1 ? String(localized: "1 session paused") : String(localized: "\(paused) sessions paused"))
            .font(.system(size: 12.5))
            .foregroundStyle(LiveInk.secondary)
        }
      }
      .padding(.top, 8)
    }
    Capsule()
      .fill(LiveInk.bad)
      .frame(height: 5)
      .padding(.top, 8)
    HStack(spacing: 8) {
      HostLine(
        session: String(localized: "Tap to open Usage"),
        hostName: shown.shown.hostName, platform: shown.platform, sessionLast: true)
      Spacer(minLength: 6)
      DismissPillButton(title: String(localized: "Got it"), dismissKey: shown.shown.facts.dismissKey)
    }
    .padding(.top, 8)
  }
}

// MARK: Dynamic Island Expanded Regions

/// Expanded top-leading region beside the camera cutout.
private struct IslandExpandedLeading: View {
  let shown: LiveShown

  var body: some View {
    HStack(spacing: 6) {
      switch shown.effectiveKind {
      case .requests:
        LiveMark(agentId: shown.isPrivacyHidden ? nil : shown.shown.facts.agentId, size: 19)
        Text(shown.requestHeading)
          .foregroundStyle(LiveInk.primary)
      case .running:
        LiveMark(agentId: shown.isPrivacyHidden ? nil : shown.shown.facts.agentId, size: 19)
        Text("Running")
          .foregroundStyle(LiveInk.primary)
      case .ended:
        LiveMark(agentId: shown.isPrivacyHidden ? nil : shown.shown.facts.agentId, size: 19)
        Text("Finished")
          .foregroundStyle(LiveInk.success)
      case .error:
        LiveMark(agentId: shown.isPrivacyHidden ? nil : shown.shown.facts.agentId, size: 19)
        Text("Failed")
          .foregroundStyle(LiveInk.danger)
      case .limit:
        LimitRing(percent: 100, size: 18, width: 2.6)
        Text("Limit hit")
          .foregroundStyle(LiveInk.primary)
      case .feedback:
        LiveMark(agentId: shown.shown.facts.agentId, size: 19)
        Text(
          verbatim: shown.shown.title
            ?? (shown.isDenyFeedback ? String(localized: "Denied") : String(localized: "Sent"))
        )
        .foregroundStyle(shown.isDenyFeedback ? LiveInk.dangerText : LiveInk.success)
      case .paused, .unavailable:
        LiveMark(agentId: nil, size: 19).opacity(0.75)
        Text("Sync paused")
          .foregroundStyle(LiveInk.secondary)
      }
    }
    .font(.system(size: 14, weight: .semibold))
    .lineLimit(1)
    .minimumScaleFactor(0.8)
  }
}

/// Expanded top-trailing region beside the camera cutout.
private struct IslandExpandedTrailing: View {
  let shown: LiveShown

  var body: some View {
    switch shown.effectiveKind {
    case .requests:
      HStack(spacing: 5) {
        Circle().fill(LiveInk.attention).frame(width: 6, height: 6)
        Text(shown.countLine)
      }
      .font(.system(size: 12, weight: .semibold))
      .monospacedDigit()
      .foregroundStyle(LiveInk.attentionText)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(LiveInk.attentionFill, in: Capsule())
      .lineLimit(1)
    case .running:
      HStack(spacing: 5) {
        RunPulseDot(size: 6)
        if let started = shown.shown.facts.turnStartedAt {
          LiveElapsedTimer(started: started)
        } else if let plan = shown.shown.facts.plan {
          Text(verbatim: "\(min(plan.done + 1, plan.total))/\(plan.total)").monospacedDigit()
        }
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(LiveInk.runText)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(LiveInk.runFill, in: Capsule())
      .lineLimit(1)
    case .ended:
      HStack(spacing: 4) {
        Image(icon: .checkCircle).font(.system(size: 12))
        if let worked = shown.shown.facts.worked {
          Text(verbatim: LiveShown.duration(worked)).monospacedDigit()
        } else {
          Text("Now")
        }
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(LiveInk.successText)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(LiveInk.successFill, in: Capsule())
      .lineLimit(1)
    case .error:
      HStack(spacing: 4) {
        Image(icon: .alert).font(.system(size: 12))
        if let code = shown.shown.facts.exitCode {
          Text("Exit \(code)").monospacedDigit()
        } else {
          Text("Error")
        }
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(LiveInk.dangerText)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(LiveInk.dangerFill, in: Capsule())
      .lineLimit(1)
    case .limit:
      if let resets = shown.resetsLine {
        Text(verbatim: resets)
          .font(.system(size: 11.5, weight: .semibold))
          .monospacedDigit()
          .foregroundStyle(LiveInk.dangerText)
          .padding(.horizontal, 7)
          .padding(.vertical, 3.5)
          .background(LiveInk.dangerFill, in: Capsule())
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
    case .feedback:
      let deny = shown.isDenyFeedback
      HStack(spacing: 4) {
        Image(icon: deny ? .close : .checkCircle).font(.system(size: 11.5))
        Text(verbatim: shown.shown.facts.feedbackPill ?? String(localized: "Sent"))
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(deny ? LiveInk.dangerText : LiveInk.successText)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(deny ? LiveInk.dangerFill : LiveInk.successFill, in: Capsule())
      .lineLimit(1)
    case .paused, .unavailable:
      HStack(spacing: 4) {
        Image(icon: .wifiOff).font(.system(size: 11.5))
        Text("Stale")
      }
      .font(.system(size: 11.5, weight: .semibold))
      .foregroundStyle(LiveInk.secondary)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(LiveInk.surface, in: Capsule())
      .lineLimit(1)
    }
  }
}

/// Expanded full-width bottom region (strictly budgeted within iOS's ~160pt expanded height limit).
private struct IslandExpandedBottom: View {
  let shown: LiveShown

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      switch shown.effectiveKind {
      case .requests:
        if shown.isPrivacyHidden {
          PrivacyWell(text: String(localized: "Details hidden · Tap to open Tutti"))
          footerRow {
            HostLine(session: nil, hostName: shown.shown.hostName, platform: shown.platform)
          }
        } else {
          let quick = shown.shown.facts.quickOptions
          let compactQuestion = quick?.target == .question
          if compactQuestion, let body = shown.cleanAskBody ?? shown.ask {
            Text(verbatim: body)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(LiveInk.primary)
              .lineLimit(quick?.items.isEmpty == true ? 2 : 1)
          } else if let body = shown.cleanAskBody ?? shown.ask {
            RequestWell(
              text: body,
              mono: shown.requestIcon == .terminal || shown.requestIcon == .fileEdit,
              diffAdded: shown.shown.facts.diffAdded,
              diffRemoved: shown.shown.facts.diffRemoved,
              compact: true
            )
          }
          if quick == nil || (quick?.items.count ?? 0) <= 1 || shown.shown.facts.requireFaceIDToAllow
            || shown.shown.facts.risk == .destructive
          {
            HostLine(session: shown.session, hostName: shown.shown.hostName, platform: shown.platform)
          }
          if shown.shown.facts.risk == .destructive {
            DestructiveButtons(answer: shown.shown.answer, height: 35)
          } else if shown.shown.facts.requireFaceIDToAllow {
            FaceIDLockedButtons(answer: shown.shown.answer, height: 35)
          } else if let quick, let answer = shown.shown.answer {
            QuickOptionsView(answer: answer, quick: quick, compact: true)
          } else if let answer = shown.shown.answer {
            AnswerButtons(answer: answer, height: 35)
          } else {
            OpenInAppBannerButton(height: 35)
          }
        }

      case .feedback:
        let deny = shown.isDenyFeedback
        if let body = shown.shown.text {
          HStack(spacing: 7) {
            Image(icon: deny ? .close : .checkCircle)
              .font(.system(size: 14))
              .foregroundStyle(deny ? LiveInk.danger : LiveInk.success)
            Text(verbatim: body)
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(deny ? LiveInk.dangerWellText : LiveInk.successText)
              .lineLimit(1)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            deny ? LiveInk.dangerWell : LiveInk.successFill,
            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        footerRow {
          HostLine(
            session: shown.shown.facts.feedbackSubnote,
            hostName: shown.shown.hostName, platform: shown.platform)
        }

      case .running:
        if shown.isPrivacyHidden {
          PrivacyWell(text: String(localized: "Session running · Details hidden"))
          footerRow {
            HostLine(
              session: nil,
              hostName: shown.shown.hostName,
              platform: shown.platform,
              trailingText: shown.extraRunningText)
          }
        } else {
          Text(verbatim: shown.shown.title ?? String(localized: "Running"))
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1)
          if let plan = shown.shown.facts.plan {
            PlanStepTrailCard(shown: shown, plan: plan, compact: true)
          } else if let text = shown.shown.text, !text.isEmpty {
            RunningActivityWell(icon: shown.runningActivityIcon, text: text, mono: shown.isRunningMono, compact: true)
          } else if let phase = shown.phaseLabel {
            RunningActivityWell(icon: shown.runningActivityIcon, text: phase, mono: false, compact: true)
          }
          footerRow {
            HostLine(
              session: nil,
              hostName: shown.shown.hostName,
              platform: shown.platform,
              projectName: shown.shown.facts.projectName,
              trailingText: shown.extraRunningText)
          }
        }

      case .ended:
        if shown.isPrivacyHidden {
          PrivacyWell(text: String(localized: "A turn finished · Auto-dismisses in 2m"))
          footerRow {
            HStack(spacing: 8) {
              HostLine(session: nil, hostName: shown.shown.hostName, platform: shown.platform)
              Spacer(minLength: 6)
              DismissPillButton(title: String(localized: "Dismiss"), dismissKey: shown.shown.facts.dismissKey)
            }
          }
        } else {
          Text(verbatim: shown.shown.title ?? String(localized: "Session"))
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1)
          HStack(spacing: 8) {
            Text(verbatim: shown.endedSummary ?? String(localized: "Turn finished"))
              .font(.system(size: 12.5))
              .foregroundStyle(LiveInk.secondary)
              .lineLimit(1)
            Spacer(minLength: 6)
            DismissPillButton(title: String(localized: "Dismiss"), dismissKey: shown.shown.facts.dismissKey)
          }
          footerRow {
            HostLine(
              session: nil,
              hostName: shown.shown.hostName,
              platform: shown.platform,
              projectName: shown.shown.facts.projectName)
          }
        }

      case .error:
        if shown.isPrivacyHidden {
          HStack(spacing: 7) {
            Image(icon: .lock).font(.system(size: 13.5)).foregroundStyle(LiveInk.dangerText)
            Text("A session failed · Tap to inspect")
              .font(.system(size: 13))
              .foregroundStyle(LiveInk.dangerWellText)
              .lineLimit(1)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(LiveInk.dangerWell, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
          footerRow {
            HStack(spacing: 8) {
              HostLine(session: nil, hostName: shown.shown.hostName, platform: shown.platform)
              Spacer(minLength: 6)
              DismissPillButton(title: String(localized: "Dismiss"), dismissKey: shown.shown.facts.dismissKey)
            }
          }
        } else {
          Text(verbatim: shown.shown.title ?? String(localized: "Session"))
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1)
          Text(verbatim: shown.shown.text ?? String(localized: "Turn failed"))
            .font(.system(size: 12.5, design: .monospaced))
            .foregroundStyle(LiveInk.dangerWellText)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LiveInk.dangerWell, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
          footerRow {
            HStack(spacing: 8) {
              HostLine(
                session: nil,
                hostName: shown.shown.hostName,
                platform: shown.platform,
                projectName: shown.shown.facts.projectName)
              Spacer(minLength: 6)
              DismissPillButton(title: String(localized: "Dismiss"), dismissKey: shown.shown.facts.dismissKey)
            }
          }
        }

      case .limit:
        HStack(spacing: 7) {
          if !shown.isPrivacyHidden, let agentId = shown.shown.facts.agentId {
            AgentMark(agentId, size: 16)
          }
          let detail =
            shown.isPrivacyHidden
            ? shown.limitTitle
            : [shown.shown.facts.planLabel, shown.shown.facts.window].compactMap(\.self).joined(separator: " · ")
          Text(verbatim: detail.isEmpty ? shown.limitTitle : detail)
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
          Spacer(minLength: 6)
          Text(verbatim: "100%")
            .font(.system(size: 14, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(LiveInk.bad)
        }
        Capsule().fill(LiveInk.bad).frame(height: 5)
        footerRow {
          HStack(spacing: 8) {
            HostLine(
              session: shown.shown.facts.pausedSessions.map {
                $0 == 1 ? String(localized: "1 session paused") : String(localized: "\($0) sessions paused")
              } ?? String(localized: "Tap to open Usage"),
              hostName: shown.shown.hostName, platform: shown.platform, sessionLast: true)
            Spacer(minLength: 6)
            DismissPillButton(title: String(localized: "Got it"), dismissKey: shown.shown.facts.dismissKey)
          }
        }

      case .paused, .unavailable:
        Text(shown.pausedMessage)
          .font(.system(size: 12.5))
          .foregroundStyle(LiveInk.secondary)
          .lineLimit(2)
        HStack(spacing: 8) {
          Button(intent: DismissActivityIntent()) {
            Text("Dismiss")
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(LiveInk.primary)
              .frame(maxWidth: .infinity, minHeight: 33)
              .background(LiveInk.surface, in: Capsule())
          }
          .buttonStyle(.plain)

          Text("Sync in Tutti")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(LiveInk.primaryText)
            .frame(maxWidth: .infinity, minHeight: 33)
            .background(LiveInk.primaryFill, in: Capsule())
        }
      }
    }
    .foregroundStyle(LiveInk.primary)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, 2)
  }

  /// Insets bottom footer rows inward and slightly upward so leading OS glyphs and trailing pills
  /// stay clear of the Dynamic Island's continuous bottom corner clip mask without squeezing taller
  /// interactive button stacks.
  private func footerRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
      .padding(.horizontal, 8)
      .padding(.bottom, 4)
  }
}

// MARK: Dynamic Island Compact & Minimal

/// Compact leading slot: agent mark (or Kettu mark when privacy-hidden/paused, red ring for limit).
private struct IslandLeading: View {
  let shown: LiveShown

  var body: some View {
    if shown.effectiveKind == .limit {
      LimitRing(percent: 100, size: 16, width: 2.5).padding(.leading, 2)
    } else if shown.effectiveKind == .paused || shown.effectiveKind == .unavailable {
      LiveMark(agentId: nil, size: 18).opacity(0.65).padding(.leading, 2)
    } else {
      LiveMark(agentId: shown.isPrivacyHidden ? nil : shown.shown.facts.agentId, size: 18).padding(.leading, 2)
    }
  }
}

/// Compact trailing slot: strictly bounded so the status bar time is never squeezed, with adaptive
/// horizontal fallbacks for narrow slots such as vertical Dynamic Islands.
private struct IslandTrailing: View {
  let shown: LiveShown

  var body: some View {
    Group {
      switch shown.effectiveKind {
      case .requests:
        if let count = shown.shown.count, count > 0 {
          WaitingCount(count: count)
            .padding(.trailing, 2)
        }
      case .error:
        Image(icon: .alert)
          .font(.system(size: 15.5))
          .foregroundStyle(LiveInk.bad)
          .padding(.trailing, 2)
      case .running:
        if let plan = shown.shown.facts.plan {
          runningPlan(plan)
        } else if let started = shown.shown.facts.turnStartedAt {
          runningTimer(started)
        } else {
          RunPulseDot(size: 7)
            .padding(.trailing, 2)
        }
      case .ended:
        Image(icon: .checkCircle)
          .font(.system(size: 15.5))
          .foregroundStyle(LiveInk.success)
          .padding(.trailing, 2)
      case .limit:
        if let short = shown.resetsCompact {
          Text(verbatim: short)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(LiveInk.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.trailing, 2)
        } else {
          Text(verbatim: "100%")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(LiveInk.dangerText)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.trailing, 2)
        }
      case .feedback:
        Image(icon: shown.isDenyFeedback ? .close : .checkCircle)
          .font(.system(size: 15.5))
          .foregroundStyle(shown.isDenyFeedback ? LiveInk.danger : LiveInk.success)
          .padding(.trailing, 2)
      case .paused, .unavailable:
        Image(icon: .wifiOff)
          .font(.system(size: 14))
          .foregroundStyle(LiveInk.tertiary)
          .padding(.trailing, 2)
      }
    }
    .font(.system(size: 13, weight: .semibold))
    .monospacedDigit()
    .foregroundStyle(LiveInk.primary)
  }

  /// Renders running plan progress with full ring + count on standard horizontal Dynamic Islands
  /// and tighter fallbacks on narrow slots so digits are never clipped.
  private func runningPlan(_ plan: ActivityFacts.Plan) -> some View {
    let label =
      plan.done >= plan.total ? "\(plan.total)/\(plan.total)" : "\(min(plan.done + 1, plan.total))/\(plan.total)"
    return ViewThatFits(in: .horizontal) {
      HStack(spacing: 4.5) {
        PlanProgressRing(done: plan.done, total: plan.total, size: 14.5, width: 2.2, track: LiveInk.track)
        Text(verbatim: label)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
      .padding(.trailing, 2)

      HStack(spacing: 2.5) {
        PlanProgressRing(done: plan.done, total: plan.total, size: 11, width: 1.8, track: LiveInk.track)
        Text(verbatim: label)
          .font(.system(size: 11, weight: .semibold))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }

      Text(verbatim: label)
        .font(.system(size: 11.5, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.65)
    }
  }

  /// Renders running elapsed time with pulse dot + timer on standard horizontal Dynamic Islands,
  /// falling back to a centered shrinkable timer without the pulse dot on narrow slots.
  private func runningTimer(_ started: Date) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 4) {
        RunPulseDot(size: 6)
        LiveElapsedTimer(started: started, compact: true)
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(LiveInk.runText)
      }
      .padding(.trailing, 2)

      LiveElapsedTimer(started: started, compact: true, allowsShrinking: true, centered: true)
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(LiveInk.runText)
    }
  }
}

/// Minimal circular badge shown when another app occupies the main Dynamic Island pill.
private struct IslandMinimal: View {
  let shown: LiveShown

  var body: some View {
    switch shown.effectiveKind {
    case .requests:
      if let count = shown.shown.count, count > 0 {
        WaitingCount(count: count, compact: true)
      }
    case .error:
      Image(icon: .alert).font(.system(size: 15.5)).foregroundStyle(LiveInk.bad)
    case .running:
      if let plan = shown.shown.facts.plan {
        PlanProgressRing(done: plan.done, total: plan.total, size: 16, width: 2.4, track: LiveInk.track)
      } else {
        RunPulseDot(size: 8)
      }
    case .ended:
      Image(icon: .checkCircle).font(.system(size: 15.5)).foregroundStyle(LiveInk.success)
    case .limit:
      LimitRing(percent: 100, size: 16, width: 2.4)
    case .feedback:
      Image(icon: shown.isDenyFeedback ? .close : .checkCircle)
        .font(.system(size: 15.5))
        .foregroundStyle(shown.isDenyFeedback ? LiveInk.danger : LiveInk.success)
    case .paused, .unavailable:
      Image(icon: .wifiOff).font(.system(size: 14.5)).foregroundStyle(LiveInk.tertiary)
    }
  }
}

// MARK: Shared Subcomponents

/// Static fox-orange halo dot for pending requests on dark surfaces.
private struct WaitHaloDot: View {
  let size: CGFloat
  let color: Color

  var body: some View {
    Circle()
      .fill(color)
      .frame(width: size, height: size)
      .padding(2.5)
      .background(color.opacity(0.28), in: Circle())
      .accessibilityHidden(true)
  }
}

/// Crisp blue status dot with subtle halo for active running states (replaces static dot matrix).
private struct RunPulseDot: View {
  let size: CGFloat

  var body: some View {
    Circle()
      .fill(LiveInk.control)
      .frame(width: size, height: size)
      .padding(2)
      .background(LiveInk.control.opacity(0.26), in: Circle())
      .accessibilityHidden(true)
  }
}

private struct LiveElapsedTimer: View {
  let started: Date
  var compact = false
  var allowsShrinking = false
  var centered = false

  private static func sizingSample(elapsed: TimeInterval, compact: Bool) -> String {
    if !compact {
      if elapsed >= 360_000 { return "888:88:88" }
      if elapsed >= 36_000 { return "88:88:88" }
    }
    if elapsed >= 3_600 { return "8:88:88" }
    if elapsed >= 600 { return "88:88" }
    return "8:88"
  }

  var body: some View {
    let sample = Self.sizingSample(elapsed: max(0, Date.now.timeIntervalSince(started)), compact: compact)
    let overlayAlignment: Alignment = centered ? .center : .leading
    let textAlignment: TextAlignment = centered ? .center : .leading
    Group {
      if allowsShrinking {
        // Avoid horizontal fixedSize so narrow Dynamic Island slots can compress the timer via
        // minimumScaleFactor instead of clipping horizontally.
        Text(verbatim: sample)
          .lineLimit(1)
          .minimumScaleFactor(0.65)
          .hidden()
          .overlay(alignment: overlayAlignment) {
            Text(timerInterval: started...Date.distantFuture, countsDown: false)
              .lineLimit(1)
              .minimumScaleFactor(0.65)
              .multilineTextAlignment(textAlignment)
          }
      } else {
        Text(verbatim: sample)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
          .hidden()
          .padding(.trailing, 1)
          .overlay(alignment: overlayAlignment) {
            Text(timerInterval: started...Date.distantFuture, countsDown: false)
              .lineLimit(1)
              .minimumScaleFactor(0.65)
              .multilineTextAlignment(textAlignment)
          }
      }
    }
    .monospacedDigit()
  }
}

/// Privacy-hidden detail well shared across waiting, running, and ended states.
private struct PrivacyWell: View {
  let text: String
  var iconColor: Color = LiveInk.tertiary

  var body: some View {
    HStack(spacing: 6) {
      Image(icon: .lock).font(.system(size: 13.5)).foregroundStyle(iconColor)
      Text(verbatim: text)
        .font(.system(size: 12.5))
        .foregroundStyle(LiveInk.secondary)
        .lineLimit(1)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(LiveInk.well, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .strokeBorder(LiveInk.wellBorder, lineWidth: 0.5)
    )
  }
}

/// Compact pill button invoking `DismissActivityIntent` on terminal states (`error`, `ended`, `limit`).
private struct DismissPillButton: View {
  let title: String
  let dismissKey: String?

  var body: some View {
    Button(intent: DismissActivityIntent(dismissKey: dismissKey)) {
      Text(verbatim: title)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(LiveInk.secondary)
        .padding(.horizontal, 9)
        .frame(minHeight: 24)
        .background(LiveInk.well, in: Capsule())
    }
    .buttonStyle(.plain)
    .fixedSize(horizontal: true, vertical: false)
  }
}

/// Fallback full-width capsule guiding the user into Kettu when inline buttons are unavailable.
private struct OpenInAppBannerButton: View {
  let height: CGFloat

  var body: some View {
    HStack(spacing: 6) {
      Image(icon: .external).font(.system(size: 14))
      Text("Open in Tutti")
    }
    .font(.system(size: 14, weight: .medium))
    .foregroundStyle(LiveInk.primaryText)
    .frame(maxWidth: .infinity, minHeight: height)
    .background(LiveInk.primaryFill, in: Capsule())
  }
}

/// Action row for destructive permissions: offers only Deny and neutral Open, never inline Allow.
private struct DestructiveButtons: View {
  let answer: PushNotice?
  let height: CGFloat

  var body: some View {
    HStack(spacing: 8) {
      if let answer, answer.deny != nil {
        Button(intent: DenyRequestIntent(answer)) {
          HStack(spacing: 5) {
            Image(icon: .close).font(.system(size: 14.5)).foregroundStyle(LiveInk.danger)
            Text("Deny")
          }
          .frame(maxWidth: .infinity, minHeight: height)
          .background(LiveInk.surface, in: Capsule())
        }
        .buttonStyle(.plain)
      }
      Text("Open")
        .foregroundStyle(LiveInk.primary)
        .frame(maxWidth: .infinity, minHeight: height)
        .background(LiveInk.surface, in: Capsule())
    }
    .font(.system(size: 14.5, weight: .medium))
  }
}

/// Action row when Face ID approval lock is enabled: keeps Deny unlocked and turns Allow into
/// "Open to allow" (deep-linking into the app where Face ID gates the approval).
private struct FaceIDLockedButtons: View {
  let answer: PushNotice?
  let height: CGFloat

  var body: some View {
    HStack(spacing: 8) {
      if let answer, answer.deny != nil {
        Button(intent: DenyRequestIntent(answer)) {
          HStack(spacing: 5) {
            Image(icon: .close).font(.system(size: 14.5)).foregroundStyle(LiveInk.danger)
            Text("Deny")
          }
          .frame(maxWidth: .infinity, minHeight: height)
          .background(LiveInk.surface, in: Capsule())
        }
        .buttonStyle(.plain)
      }
      HStack(spacing: 5) {
        Image(icon: .lock).font(.system(size: 13.5))
        Text("Open to allow")
      }
      .foregroundStyle(LiveInk.primaryText)
      .frame(maxWidth: .infinity, minHeight: height)
      .background(LiveInk.primaryFill, in: Capsule())
    }
    .font(.system(size: 14, weight: .medium))
  }
}

/// Request detail well: Kettu fox mark + command/file/question text + optional diff line counts.
private struct RequestWell: View {
  let text: String
  var mono = true
  var diffAdded: Int?
  var diffRemoved: Int?
  var compact = false

  var body: some View {
    HStack(spacing: 8) {
      LiveFoxMark(size: compact ? 15 : 17)
      Text(verbatim: text)
        .font(mono ? .system(size: compact ? 13 : 13.5, design: .monospaced) : .system(size: 13.5))
        .foregroundStyle(LiveInk.primary)
        .lineLimit(1)
      if diffAdded != nil || diffRemoved != nil {
        Spacer(minLength: 4)
        HStack(spacing: 4) {
          if let added = diffAdded {
            Text(verbatim: "+\(added)").foregroundStyle(LiveInk.add)
          }
          if let removed = diffRemoved {
            Text(verbatim: "-\(removed)").foregroundStyle(LiveInk.del)
          }
        }
        .font(.system(size: 12, weight: .semibold, design: .monospaced))
        .fixedSize(horizontal: true, vertical: false)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, compact ? 7 : 8)
    .frame(maxWidth: .infinity, minHeight: compact ? 32 : 36, alignment: .leading)
    .background(LiveInk.well, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .strokeBorder(LiveInk.wellBorder, lineWidth: 0.5)
    )
  }
}

/// Live tool/phase well shown while a session runs without a Plan.
private struct RunningActivityWell: View {
  let icon: ImageResource
  let text: String
  var mono = false
  var compact = false

  var body: some View {
    HStack(spacing: 6) {
      Image(icon: icon)
        .font(.system(size: compact ? 12 : 13))
        .foregroundStyle(LiveInk.control)
      Text(verbatim: text)
        .font(mono ? .system(size: compact ? 12 : 12.5, design: .monospaced) : .system(size: compact ? 12.5 : 13))
        .foregroundStyle(LiveInk.primary)
        .lineLimit(1)
    }
    .padding(.horizontal, 9)
    .padding(.vertical, compact ? 5.5 : 7)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(LiveInk.well, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(LiveInk.wellBorder, lineWidth: 0.5)
    )
  }
}

/// Mini step trail card for running sessions with a Plan (including 4/4 wrap-up rendering).
private struct PlanStepTrailCard: View {
  let shown: LiveShown
  let plan: ActivityFacts.Plan
  let compact: Bool

  private var allDone: Bool { plan.done >= plan.total }
  private var activeStepNumber: Int { min(plan.done + 1, plan.total) }
  private var ratioText: String { allDone ? "\(plan.total)/\(plan.total)" : "\(activeStepNumber)/\(plan.total)" }
  private var liveToolText: String? {
    guard let text = shown.shown.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
      return nil
    }
    return text
  }
  private var lastDoneText: String? {
    guard let text = plan.lastCompleted?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
      return nil
    }
    return text
  }
  private var currentStepText: String {
    if let cur = plan.current?.trimmingCharacters(in: .whitespacesAndNewlines), !cur.isEmpty {
      return cur
    }
    return shown.phaseLabel ?? String(localized: "Moving to next step")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: compact ? 5 : 6) {
      if allDone {
        HStack(spacing: 7) {
          ZStack {
            Circle().fill(LiveInk.success.opacity(0.22))
            Image(icon: .check)
              .font(.system(size: 8.5, weight: .bold))
              .foregroundStyle(LiveInk.success)
          }
          .frame(width: 15, height: 15)

          Text(verbatim: lastDoneText ?? String(localized: "All \(plan.total) steps completed"))
            .font(.system(size: compact ? 12 : 12.5))
            .foregroundStyle(LiveInk.secondary)
            .lineLimit(1)

          Spacer(minLength: 6)

          Text(verbatim: ratioText)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(LiveInk.success)
        }

        HStack(spacing: 7) {
          ZStack {
            Circle().fill(LiveInk.control.opacity(0.22))
            Image(icon: shown.runningActivityIcon)
              .font(.system(size: 8.5, weight: .semibold))
              .foregroundStyle(LiveInk.control)
          }
          .frame(width: 15, height: 15)

          Text(verbatim: liveToolText ?? shown.phaseLabel ?? String(localized: "Wrapping up…"))
            .font(
              liveToolText != nil && shown.isRunningMono
                ? .system(size: compact ? 12 : 12.5, weight: .medium, design: .monospaced)
                : .system(size: compact ? 12.5 : 13, weight: .medium)
            )
            .foregroundStyle(LiveInk.primary)
            .lineLimit(1)

          Spacer(minLength: 6)

          Text("Wrapping up")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(LiveInk.control)
            .fixedSize(horizontal: true, vertical: false)
        }
      } else {
        if let prev = lastDoneText, !compact || liveToolText == nil {
          HStack(spacing: 7) {
            ZStack {
              Circle().fill(LiveInk.success.opacity(0.22))
              Image(icon: .check)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(LiveInk.success)
            }
            .frame(width: 15, height: 15)

            Text(verbatim: prev)
              .font(.system(size: compact ? 11.5 : 12))
              .foregroundStyle(LiveInk.tertiary)
              .lineLimit(1)

            Spacer(minLength: 6)

            Text("Done")
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(LiveInk.tertiary)
          }
        }

        HStack(spacing: 7) {
          ZStack {
            Circle().fill(LiveInk.fox.opacity(0.26))
            Text(verbatim: "\(activeStepNumber)")
              .font(.system(size: 9.5, weight: .bold).monospacedDigit())
              .foregroundStyle(LiveInk.attentionText)
          }
          .frame(width: 15, height: 15)

          Text(verbatim: currentStepText)
            .font(.system(size: compact ? 12.5 : 13, weight: .semibold))
            .foregroundStyle(LiveInk.primary)
            .lineLimit(1)

          Spacer(minLength: 6)

          Text(verbatim: ratioText)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(LiveInk.attentionText)
        }

        if let tool = liveToolText {
          HStack(spacing: 6) {
            Image(icon: shown.runningActivityIcon)
              .font(.system(size: 11))
              .foregroundStyle(LiveInk.control)
              .frame(width: 15)
            Text(verbatim: tool)
              .font(
                shown.isRunningMono
                  ? .system(size: 11.5, design: .monospaced)
                  : .system(size: 12)
              )
              .foregroundStyle(LiveInk.secondary)
              .lineLimit(1)
          }
          .padding(.top, 4)
          .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
          }
        }
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, compact ? 6.5 : 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(LiveInk.well, in: RoundedRectangle(cornerRadius: 11.5, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 11.5, style: .continuous)
        .strokeBorder(LiveInk.wellBorder, lineWidth: 0.5)
    )
  }
}

/// Attribution footer row showing session title, host platform + name, project folder, and "+N" badge.
private struct HostLine: View {
  let session: String?
  let hostName: String?
  let platform: String?
  var projectName: String? = nil
  var sessionLast = false
  var trailingText: String? = nil

  var body: some View {
    HStack(spacing: 5) {
      if !sessionLast, let session {
        Text(verbatim: session).lineLimit(1)
        if hostName != nil { Text(verbatim: "·").foregroundStyle(LiveInk.faint) }
      }
      if let hostName {
        PlatformLogo(platform: platform, size: 11.5)
        Text(verbatim: hostName).lineLimit(1).layoutPriority(1)
      }
      if let projectName {
        if hostName != nil { Text(verbatim: "·").foregroundStyle(LiveInk.faint) }
        Image(icon: .folder).font(.system(size: 12)).foregroundStyle(LiveInk.control)
        Text(verbatim: projectName).lineLimit(1)
      }
      if sessionLast, let session {
        if hostName != nil || projectName != nil { Text(verbatim: "·").foregroundStyle(LiveInk.faint) }
        Text(verbatim: session).lineLimit(1)
      }
      if let trailingText {
        Spacer(minLength: 6)
        Text(verbatim: trailingText)
          .font(.system(size: 11, weight: .semibold).monospacedDigit())
          .foregroundStyle(LiveInk.secondary)
          .padding(.horizontal, 7)
          .padding(.vertical, 2)
          .background(LiveInk.surface, in: Capsule())
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
    }
    .font(.system(size: 12.5))
    .foregroundStyle(LiveInk.secondary)
  }
}

/// Binary permission capsules (Deny without unlock / Allow once with unlock).
private struct AnswerButtons: View {
  let answer: PushNotice
  let height: CGFloat

  var body: some View {
    HStack(spacing: 8) {
      if answer.deny != nil {
        Button(intent: DenyRequestIntent(answer)) {
          HStack(spacing: 5) {
            Image(icon: .close).font(.system(size: 15)).foregroundStyle(LiveInk.danger)
            Text("Deny")
          }
          .frame(maxWidth: .infinity, minHeight: height)
          .background(LiveInk.surface, in: Capsule())
        }
        .buttonStyle(.plain)
      }
      Button(intent: AllowRequestIntent(answer)) {
        HStack(spacing: 5) {
          Image(icon: .check).font(.system(size: 15))
          Text("Allow once")
        }
        .foregroundStyle(LiveInk.primaryText)
        .frame(maxWidth: .infinity, minHeight: height)
        .background(LiveInk.primaryFill, in: Capsule())
      }
      .buttonStyle(.plain)
    }
    .font(.system(size: 14.5, weight: .medium))
  }
}

/// Quick options layout for single-select questions (2-3 inline, 4+ overflow) and 3-way permissions.
/// Uses unlocked `DenyPermissionOptionIntent` for permission deny buttons.
private struct QuickOptionsView: View {
  let answer: PushNotice
  let quick: LiveQuickOptions
  let compact: Bool

  /// Estimates label display width (CJK = 2, ASCII = 1) to pick side-by-side vs stacked 2-option layout.
  private static func isShortLabel(_ text: String) -> Bool {
    var width = 0
    for scalar in text.unicodeScalars {
      width += scalar.value > 0x2E7F ? 2 : 1
      if width > 16 { return false }
    }
    return true
  }

  private var isPermissionTriple: Bool {
    quick.target == .permission && quick.items.count == 3
  }

  private var isOverflowSinglePick: Bool {
    quick.target == .question && quick.items.count == 1 && quick.total > 1
  }

  var body: some View {
    if quick.items.isEmpty {
      openAppBar(
        text: quick.questionCount > 1
          ? String(localized: "Answer in Kettu (\(quick.questionCount))")
          : (quick.multiSelect
            ? String(localized: "Choose in Tutti")
            : String(localized: "View all \(quick.total) options")),
        height: compact ? 34 : 38
      )
    } else if isPermissionTriple {
      let allow = quick.items.first { $0.style == .allow } ?? quick.items[0]
      let deny = quick.items.first { $0.style == .deny } ?? quick.items[1]
      let always = quick.items.first { $0.style == .recommended } ?? quick.items[2]
      VStack(spacing: compact ? 5 : 6) {
        HStack(spacing: 7) {
          optionButton(deny, index: nil, centered: true, height: compact ? 32 : 36)
          optionButton(allow, index: nil, centered: true, height: compact ? 32 : 36)
        }
        optionButton(always, index: nil, centered: false, height: compact ? 28 : 32)
      }
    } else if isOverflowSinglePick {
      VStack(spacing: compact ? 5 : 6) {
        optionButton(quick.items[0], index: 1, centered: false, height: compact ? 31 : 35)
        openAppBar(
          text: String(localized: "View all \(quick.total) options"),
          height: compact ? 27 : 31
        )
      }
    } else if quick.items.count == 2
      && !quick.items.contains(where: { $0.style == .recommended })
      && quick.items.allSatisfy({ Self.isShortLabel($0.label) })
    {
      HStack(spacing: 8) {
        optionButton(quick.items[0], index: nil, centered: true, height: compact ? 35 : 39)
        optionButton(quick.items[1], index: nil, centered: true, height: compact ? 35 : 39)
      }
    } else {
      let rowHeight: CGFloat =
        quick.items.count >= 3
        ? (compact ? 27 : 32)
        : (compact ? 31 : 35)
      VStack(spacing: compact ? 4.5 : 6) {
        ForEach(Array(quick.items.enumerated()), id: \.element.id) { idx, item in
          optionButton(item, index: idx + 1, centered: false, height: rowHeight)
        }
      }
    }
  }

  @ViewBuilder
  private func optionButton(_ item: LiveQuickOption, index: Int?, centered: Bool, height: CGFloat) -> some View {
    if quick.target == .question {
      Button(intent: AnswerQuestionOptionIntent(answer, optionId: item.id)) {
        optionLabel(item, index: index, centered: centered, height: height)
      }
      .buttonStyle(.plain)
    } else if item.style == .deny {
      // Permission deny never requires unlocking the phone.
      Button(intent: DenyPermissionOptionIntent(answer, optionId: item.id)) {
        optionLabel(item, index: index, centered: centered, height: height)
      }
      .buttonStyle(.plain)
    } else {
      Button(intent: AnswerPermissionOptionIntent(answer, optionId: item.id, allows: true)) {
        optionLabel(item, index: index, centered: centered, height: height)
      }
      .buttonStyle(.plain)
    }
  }

  private func optionLabel(_ item: LiveQuickOption, index: Int?, centered: Bool, height: CGFloat) -> some View {
    let fg: Color =
      switch item.style {
      case .recommended: LiveInk.primaryText
      case .allow: LiveInk.attentionText
      case .deny: LiveInk.dangerText
      case .normal: LiveInk.primary
      }
    let bg: Color =
      switch item.style {
      case .recommended: LiveInk.primaryFill
      case .allow: LiveInk.attentionFill
      case .deny: LiveInk.dangerFill
      case .normal: LiveInk.surface
      }
    return HStack(spacing: 6) {
      if let index {
        Text(verbatim: "\(index)")
          .font(.system(size: 10.5, weight: .bold, design: .monospaced))
          .frame(width: 17, height: 17)
          .background(
            Color.white.opacity(item.style == .recommended ? 0.22 : 0.14),
            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      } else if item.style == .deny {
        Image(icon: .close).font(.system(size: 13.5)).foregroundStyle(LiveInk.danger)
      } else if item.style == .allow {
        Image(icon: .check).font(.system(size: 13.5))
      } else if item.style == .recommended, quick.target == .permission {
        Image(icon: .check).font(.system(size: 12.5))
      }

      Text(verbatim: item.label)
        .font(.system(size: compact ? 12.5 : 13.5, weight: .semibold))
        .lineLimit(1)

      if !centered {
        Spacer(minLength: 4)
      }

      if item.style == .recommended, quick.target == .question {
        Text("Recommended")
          .font(.system(size: 10, weight: .semibold))
          .padding(.horizontal, 6)
          .padding(.vertical, 1.5)
          .background(Color.white.opacity(0.18), in: Capsule())
      }
    }
    .foregroundStyle(fg)
    .padding(.horizontal, 10)
    .frame(maxWidth: .infinity, minHeight: height)
    .background(bg, in: RoundedRectangle(cornerRadius: centered ? height / 2 : 10, style: .continuous))
  }

  private func openAppBar(text: String, height: CGFloat) -> some View {
    HStack(spacing: 5) {
      Text(verbatim: text)
        .font(.system(size: compact ? 12 : 13, weight: .medium))
        .lineLimit(1)
      Image(icon: .external)
        .font(.system(size: 12))
    }
    .foregroundStyle(LiveInk.secondary)
    .frame(maxWidth: .infinity, minHeight: height)
    .background(LiveInk.well, in: Capsule())
  }
}

/// Attention dot and positive pending request count for compact and minimal Dynamic Island views.
private struct WaitingCount: View {
  let count: Int
  var compact = false

  var body: some View {
    HStack(spacing: compact ? 3.5 : 4.5) {
      Circle()
        .fill(LiveInk.attention)
        .frame(width: 7, height: 7)
        .padding(compact ? 1.5 : 2)
        .background(LiveInk.attention.opacity(0.28), in: Circle())
      Text(count, format: .number)
        .font(.system(size: 13, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(LiveInk.primary)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(count == 1 ? Text("1 needs you") : Text("\(count) need you"))
  }
}

/// Agent brand icon, falling back to the Kettu app icon when redacted or unspecified.
private struct LiveMark: View {
  let agentId: String?
  let size: CGFloat

  var body: some View {
    if let agentId {
      AgentMark(agentId, size: size)
    } else {
      Image(.kettuIcon)
        .resizable()
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        .accessibilityHidden(true)
    }
  }
}

/// Kettu's flat vector fox mark for dark Live Activity request wells.
private struct LiveFoxMark: View {
  let size: CGFloat

  var body: some View {
    ZStack {
      ForEach(Array(Self.parts.enumerated()), id: \.offset) { _, part in
        VectorShape(path: part.path, viewBox: Self.viewBox).fill(part.color)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }

  private static let viewBox = CGRect(x: 296.5, y: 303, width: 648, height: 648)

  private static let parts: [(path: CGPath, color: Color)] = [
    (
      "M 328 324.5 C 353 323.5 493.8 388.3 559.5 494.5 C 526 560.5 425 635.5 350.5 638.5 C 311.5 583.8 292.6 489.2 300 408 C 307.2 358.1 316.5 325.1 328 324.5 Z",
      0xFF9452
    ),
    (
      "M 328 324.5 C 382 369.5 426 446.5 454.5 540.5 C 425 580 380 617 350.5 638.5 C 311.5 583.8 292.6 489.2 300 408 C 307.2 358.1 316.5 325.1 328 324.5 Z",
      0xFFD2B2
    ),
    (
      "M 912 324.5 C 887 323.5 746.2 388.3 680.5 494.5 C 714 560.5 815 635.5 889.5 638.5 C 928.5 583.8 947.4 489.2 940 408 C 932.8 358.1 923.5 325.1 912 324.5 Z",
      0xFF7F3E
    ),
    (
      "M 912 324.5 C 858 369.5 814 446.5 785.5 540.5 C 815 580 860 617 889.5 638.5 C 928.5 583.8 947.4 489.2 940 408 C 932.8 358.1 923.5 325.1 912 324.5 Z",
      0xFFC29E
    ),
    (
      "M 362 633 C 417.3 543.8 521.9 488 620 488 C 718.1 488 822.7 543.8 878 633 C 882 651 861.6 709.9 847.6 719.9 C 786.5 754.8 730.1 804.6 687.6 847.9 C 657.2 879.4 630 928 620 928 C 610 928 582.8 879.4 552.4 847.9 C 509.9 804.6 453.5 754.8 392.4 719.9 C 378.4 709.9 358 651 362 633 Z",
      0xFF6A2B
    ),
    (
      "M 360.5 624.5 C 413.1 605.5 475.4 636.9 512.5 675.5 C 589.4 755.3 595 844.1 620 922 L 624 925 L 626.9 928.8 C 622.9 929.5 623 929.5 620 929.5 C 590.6 929.5 568.5 890.1 539.5 860.5 C 497.5 817.6 443.1 769.4 383.5 735.5 C 359.9 722.1 339.5 712.3 323.5 700.5 C 306.7 688.1 309.8 670 319.5 657.5 C 330.1 643.8 345.8 629.8 360.5 624.5 Z",
      0xFFE6D2
    ),
    (
      "M 879.5 624.5 C 826.9 605.5 764.6 636.9 727.5 675.5 C 650.6 755.3 645 844.1 620 922 L 616 925 L 613.1 928.8 C 617.1 929.5 617 929.5 620 929.5 C 649.4 929.5 671.5 890.1 700.5 860.5 C 742.5 817.6 796.9 769.4 856.5 735.5 C 880.1 722.1 900.5 712.3 916.5 700.5 C 933.3 688.1 930.2 670 920.5 657.5 C 909.9 643.8 894.2 629.8 879.5 624.5 Z",
      0xFFDAC0
    ),
  ].map { (SVGPath.parse($0.0), Color(hex: $0.1)) }
}

/// Host operating system glyph mapping.
struct PlatformLogo: View {
  let platform: String?
  let size: CGFloat

  var body: some View {
    if let system = HostSystem(platform) {
      HostIcon(HostInfo(id: "", name: "", kind: .desktop, system: system.name), size: size)
    }
  }
}
