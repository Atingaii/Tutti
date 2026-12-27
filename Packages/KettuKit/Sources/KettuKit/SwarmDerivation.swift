import Foundation

// Pure Swarm derivation helpers matching `src/shared/swarm.ts` in KettuAI/Kettu:
// member palette assignment, post parsing/title stripping, activity counts, timeline window span,
// lanes block & handoff derivation, shared board message derivation, and sidebar member derivation.

/// Default shared message board channel name.
public let defaultSwarmChannel = "general"

/// Semantic palette key for a Swarm member mark across lanes, board, and session list rows.
public enum SwarmMemberColorKey: String, Codable, Hashable, Sendable, CaseIterable {
  case blue
  case purple
  case green
  case cyan
  case pink

  /// Join-order color cycle for non-coordinator members (coordinator is fixed blue).
  public static let workerCycle: [SwarmMemberColorKey] = [.purple, .green, .cyan, .pink]
}

/// Pending approval request owned by a Swarm member's Kettu session.
public struct SwarmPendingApproval: Codable, Hashable, Sendable {
  public var memberName: String
  public var sessionId: String
  public var entryId: String
  public var requestId: String?
  public var title: String
  public var ask: String?
  /// What a plain permission asks about, for the popover to show; nil for the other requests.
  public var subject: AskedSubject?
  public var requestedAt: Double
  public var approveOptionId: String?
  public var rejectOptionId: String?

  public init(
    memberName: String,
    sessionId: String,
    entryId: String,
    requestId: String? = nil,
    title: String,
    ask: String? = nil,
    requestedAt: Double,
    approveOptionId: String? = nil,
    rejectOptionId: String? = nil,
    subject: AskedSubject? = nil
  ) {
    self.memberName = memberName
    self.sessionId = sessionId
    self.entryId = entryId
    self.requestId = requestId
    self.title = title
    self.ask = ask
    self.requestedAt = requestedAt
    self.approveOptionId = approveOptionId
    self.rejectOptionId = rejectOptionId
    self.subject = subject
  }
}

/// Block status on the Swarm member lanes timeline.
public enum SwarmLaneTaskStatus: String, Codable, Hashable, Sendable {
  case done
  case running
  case waiting
  case failed
}

/// Member lane descriptor with deterministic color key.
public struct SwarmLaneAgent: Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var role: SwarmMemberRole
  public var model: String?
  public var colorKey: SwarmMemberColorKey

  public init(
    id: String,
    name: String,
    role: SwarmMemberRole,
    model: String? = nil,
    colorKey: SwarmMemberColorKey
  ) {
    self.id = id
    self.name = name
    self.role = role
    self.model = model
    self.colorKey = colorKey
  }
}

/// Single work stretch block derived for a member's lane.
public struct SwarmLaneTask: Hashable, Sendable, Identifiable {
  public var id: String
  public var agentId: String
  public var title: String
  public var status: SwarmLaneTaskStatus
  public var start: Double
  public var end: Double?
  public var handoffTo: [String]
  public var ask: String?
  public var summary: [String]?
  public var postSeq: Int?
  public var approval: SwarmPendingApproval?

  public init(
    id: String,
    agentId: String,
    title: String,
    status: SwarmLaneTaskStatus,
    start: Double,
    end: Double? = nil,
    handoffTo: [String] = [],
    ask: String? = nil,
    summary: [String]? = nil,
    postSeq: Int? = nil,
    approval: SwarmPendingApproval? = nil
  ) {
    self.id = id
    self.agentId = agentId
    self.title = title
    self.status = status
    self.start = start
    self.end = end
    self.handoffTo = handoffTo
    self.ask = ask
    self.summary = summary
    self.postSeq = postSeq
    self.approval = approval
  }
}

/// Complete derived lanes model shared by the Swarm panel and top-bar counts.
public struct SwarmLanesResult: Hashable, Sendable {
  public var agents: [SwarmLaneAgent]
  public var tasks: [SwarmLaneTask]
  public var workingCount: Int
  public var needsYouCount: Int
  public var startedAt: Double
  public var latestActivityAt: Double
  public var now: Double

  public init(
    agents: [SwarmLaneAgent],
    tasks: [SwarmLaneTask],
    workingCount: Int,
    needsYouCount: Int,
    startedAt: Double,
    latestActivityAt: Double,
    now: Double
  ) {
    self.agents = agents
    self.tasks = tasks
    self.workingCount = workingCount
    self.needsYouCount = needsYouCount
    self.startedAt = startedAt
    self.latestActivityAt = latestActivityAt
    self.now = now
  }
}

/// Activity counts shared by the session header entry and lanes header.
public struct SwarmActivityCounts: Hashable, Sendable {
  public var workingCount: Int
  public var needsYouCount: Int

  public init(workingCount: Int, needsYouCount: Int) {
    self.workingCount = workingCount
    self.needsYouCount = needsYouCount
  }
}

/// Board message kind matching the shared collaboration stream.
public enum SwarmBoardMessageKind: String, Codable, Hashable, Sendable {
  case ask
  case reply
  case handoff
  case share
  case question
  case spawn
}

/// Derived board message entry for the shared message board.
public struct SwarmBoardMessage: Hashable, Sendable, Identifiable {
  public var id: String
  public var seq: Int
  public var channel: String
  public var from: String
  public var to: [String]
  public var kind: SwarmBoardMessageKind
  public var text: String
  public var at: String?
  public var replyTo: String?

  public init(
    id: String,
    seq: Int,
    channel: String,
    from: String,
    to: [String],
    kind: SwarmBoardMessageKind,
    text: String,
    at: String? = nil,
    replyTo: String? = nil
  ) {
    self.id = id
    self.seq = seq
    self.channel = channel
    self.from = from
    self.to = to
    self.kind = kind
    self.text = text
    self.at = at
    self.replyTo = replyTo
  }

  /// Whether this message involves `memberId` (sent by, addressed to, or broadcast to others).
  public func involves(_ memberId: String) -> Bool {
    let key = memberId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !key.isEmpty else { return true }
    let fromKey = from.lowercased()
    if fromKey == key { return true }
    if to.contains(where: { $0.lowercased() == key }) { return true }
    if to.contains(where: { $0.lowercased() == "all" }) && fromKey != key { return true }
    return false
  }
}

/// Ordered Swarm member row derived for session lists and sidebars.
public struct SwarmSidebarMember: Hashable, Sendable, Identifiable {
  public var name: String
  public var colorKey: SwarmMemberColorKey
  public var sessionId: String?
  public var summary: SessionSummary?
  public var working: Bool
  public var needsYou: Bool

  public var id: String { sessionId ?? name }

  public init(
    name: String,
    colorKey: SwarmMemberColorKey,
    sessionId: String?,
    summary: SessionSummary?,
    working: Bool,
    needsYou: Bool
  ) {
    self.name = name
    self.colorKey = colorKey
    self.sessionId = sessionId
    self.summary = summary
    self.working = working
    self.needsYou = needsYou
  }
}

/// Timeline window constants in milliseconds.
public enum SwarmTimeline {
  public static let minuteMs: Double = 60_000
  public static let panelSpanMs: Double = 12 * minuteMs
  public static let maxMinSpanMs: Double = 10 * minuteMs
  public static let maxMaxSpanMs: Double = 120 * minuteMs
  fileprivate static let unpromptedFallbackMs: Double = minuteMs
  fileprivate static let handoffClockSlackMs: Double = 1_000
  fileprivate static let maxTooltipSummaryLines = 3
}

// MARK: - Regexes & Markdown Code Stripping

private enum SwarmRegex {
  static let fenceOpen = try! NSRegularExpression(pattern: #"^ {0,3}(`{3,}|~{3,})(.*)$"#)
  static let fenceClose = try! NSRegularExpression(pattern: #"^ {0,3}(`{3,}|~{3,})[ \t]*$"#)
  static let mention = try! NSRegularExpression(
    pattern: #"(?<![A-Za-z0-9._%+-])@(#?[A-Za-z0-9][A-Za-z0-9_-]{0,63})(?![A-Za-z0-9_-]|/)"#)
  static let ref = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9_&#/@])#([1-9]\d{0,6})(?![A-Za-z0-9_])"#)
  static let doneTag = try! NSRegularExpression(pattern: #"\[done\]"#, options: .caseInsensitive)
  static let stallTag = try! NSRegularExpression(pattern: #"\[stall(?:ed)?\]"#, options: .caseInsensitive)
  static let coordName = try! NSRegularExpression(pattern: #"^coordinator(?:[-_]\d+)?$"#)
  static let verifierName = try! NSRegularExpression(pattern: #"(?:^|[-_])verifier(?:[-_]\d+)?$"#)
  static let monitorPrefix = try! NSRegularExpression(pattern: #"^monitor(?:[-_].+)$"#)
  static let monitorSuffix = try! NSRegularExpression(pattern: #"(?:^|[-_])monitor(?:[-_]\d+)?$"#)
  static let shortTime = try! NSRegularExpression(pattern: #"^(\d{1,2}):(\d{2})(?::(\d{2}))?$"#)
  static let localDateTime = try! NSRegularExpression(
    pattern: #"^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d+))?)?$"#)

  // Title/summary line cleaners (non-backtracking line-prefix regexes only; inline Markdown
  // stripping uses linear O(N) scanners in `cleanMarkdownLine`).
  static let fenceDelimiter = try! NSRegularExpression(pattern: #"^(?:`{3,}|~{3,})"#)
  static let blockquote = try! NSRegularExpression(pattern: #"^(?:>[ \t]*)+"#)
  static let heading = try! NSRegularExpression(pattern: #"^#{1,6}\s+"#)
  static let listMarker = try! NSRegularExpression(pattern: #"^(?:[-*+]|\d+[.)])\s+"#)
  static let doneOrStallTag = try! NSRegularExpression(
    pattern: #"\[(?:done|stall(?:ed)?)\]"#, options: .caseInsensitive)
  static let whitespaceRun = try! NSRegularExpression(pattern: #"\s+"#)
  static let leadingPunct = try! NSRegularExpression(pattern: #"^[:\-—–·]+\s*"#)

  static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return regex.firstMatch(in: text, range: range) != nil
  }

  static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
  }
}

/// Strips fenced code blocks and inline code spans while preserving newlines and word boundaries.
private func stripMarkdownCode(_ text: String) -> String {
  let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
  let lines = normalized.components(separatedBy: "\n")
  var out: [String] = []
  out.reserveCapacity(lines.count)
  var fence: (char: Character, length: Int)? = nil

  for line in lines {
    let full = NSRange(line.startIndex..<line.endIndex, in: line)
    if let activeFence = fence {
      if let close = SwarmRegex.fenceClose.firstMatch(in: line, range: full),
        let markerRange = Range(close.range(at: 1), in: line)
      {
        let marker = line[markerRange]
        if marker.first == activeFence.char && marker.count >= activeFence.length {
          fence = nil
        }
      }
      out.append("")
    } else {
      if let open = SwarmRegex.fenceOpen.firstMatch(in: line, range: full),
        let markerRange = Range(open.range(at: 1), in: line),
        let infoRange = Range(open.range(at: 2), in: line)
      {
        let marker = line[markerRange]
        let info = line[infoRange]
        if !(marker.first == "`" && info.contains("`")) {
          if let firstChar = marker.first {
            fence = (firstChar, marker.count)
            out.append("")
            continue
          }
        }
      }
      out.append(stripInlineCode(line))
    }
  }
  return out.joined(separator: "\n")
}

private func stripInlineCode(_ line: String) -> String {
  guard line.contains("`") else { return line }
  let chars = Array(line)
  var result = ""
  result.reserveCapacity(chars.count)
  var i = 0
  while i < chars.count {
    if chars[i] != "`" {
      result.append(chars[i])
      i += 1
      continue
    }
    var ticks = 1
    while i + ticks < chars.count && chars[i + ticks] == "`" { ticks += 1 }
    if let close = findClosingTicks(chars, from: i + ticks, count: ticks) {
      result.append(" ")
      i = close + ticks
    } else {
      result.append(contentsOf: chars[i..<(i + ticks)])
      i += ticks
    }
  }
  return result
}

private func findClosingTicks(_ chars: [Character], from: Int, count: Int) -> Int? {
  var i = from
  while i < chars.count {
    if chars[i] != "`" {
      i += 1
      continue
    }
    var len = 1
    while i + len < chars.count && chars[i + len] == "`" { len += 1 }
    if len == count { return i }
    i += len
  }
  return nil
}

// MARK: - Role, Workspace, Mentions, Refs & Kind

/// Normalizes a workspace mode string, falling back to `.inherit`.
public func normalizeSwarmWorkspaceMode(_ value: String?) -> SwarmWorkspaceMode {
  guard let value else { return .inherit }
  switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
  case "share": return .share
  case "branch": return .branch
  default: return .inherit
  }
}

/// Infers a member's semantic role from its name and optional explicit role.
public func inferSwarmMemberRole(_ name: String, explicitRole: String? = nil) -> SwarmMemberRole {
  let rawRole = explicitRole?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
  switch rawRole {
  case "coordinator": return .coordinator
  case "verifier": return .verifier
  case "monitor": return .monitor
  default: break
  }

  let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  if normalized == "coordinator" || SwarmRegex.matches(SwarmRegex.coordName, in: normalized) {
    return .coordinator
  }
  if normalized == "verifier" || SwarmRegex.matches(SwarmRegex.verifierName, in: normalized) {
    return .verifier
  }
  if normalized == "monitor"
    || SwarmRegex.matches(SwarmRegex.monitorPrefix, in: normalized)
    || SwarmRegex.matches(SwarmRegex.monitorSuffix, in: normalized)
  {
    return .monitor
  }
  return .worker
}

/// Parses `@mention` targets outside Markdown code spans, deduplicated in first-seen order.
public func parseSwarmMentions(_ text: String) -> [String] {
  guard text.contains("@") else { return [] }
  let cleaned = stripMarkdownCode(text)
  let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
  var seen: Set<String> = []
  var out: [String] = []
  for match in SwarmRegex.mention.matches(in: cleaned, range: range) {
    guard let capture = Range(match.range(at: 1), in: cleaned) else { continue }
    let target = cleaned[capture].lowercased()
    if seen.insert(target).inserted {
      out.append(target)
    }
  }
  return out
}

/// Parses `#seq` post references outside Markdown code spans, deduplicated in first-seen order.
public func parseSwarmRefs(_ text: String) -> [Int] {
  guard text.contains("#") else { return [] }
  let cleaned = stripMarkdownCode(text)
  let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
  var seen: Set<Int> = []
  var out: [Int] = []
  for match in SwarmRegex.ref.matches(in: cleaned, range: range) {
    guard let capture = Range(match.range(at: 1), in: cleaned),
      let seq = Int(cleaned[capture]), seq > 0
    else { continue }
    if seen.insert(seq).inserted {
      out.append(seq)
    }
  }
  return out
}

/// Infers post semantic kind from an optional explicit kind or `[done]` / `[stall]` tags outside code.
public func inferSwarmPostKind(_ text: String, explicitKind: String? = nil) -> SwarmPostKind {
  let normalized = explicitKind?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
  switch normalized {
  case "brief": return .brief
  case "done": return .done
  case "stall": return .stall
  default: break
  }
  let cleaned = stripMarkdownCode(text)
  let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
  let doneMatch = SwarmRegex.doneTag.firstMatch(in: cleaned, range: range)
  let stallMatch = SwarmRegex.stallTag.firstMatch(in: cleaned, range: range)
  if let doneMatch, let stallMatch {
    return doneMatch.range.location <= stallMatch.range.location ? .done : .stall
  }
  if doneMatch != nil { return .done }
  if stallMatch != nil { return .stall }
  return .normal
}

// MARK: - Member Colors & Marks

/// Assigns each member a deterministic color key keyed by lowercased member name:
/// coordinator is fixed blue; other members cycle purple -> green -> cyan -> pink in join order.
public func assignSwarmMemberColors(_ members: [SwarmMember]) -> [String: SwarmMemberColorKey] {
  assignSwarmMemberColors(members.map { (name: $0.name, role: $0.role) })
}

/// Assigns deterministic color keys from `(name, role)` tuples.
public func assignSwarmMemberColors(
  _ members: [(name: String, role: SwarmMemberRole)]
) -> [String: SwarmMemberColorKey] {
  var colors: [String: SwarmMemberColorKey] = [:]
  var workerIndex = 0
  let cycle = SwarmMemberColorKey.workerCycle
  for member in members {
    let key = member.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !key.isEmpty, colors[key] == nil else { continue }
    if member.role == .coordinator {
      colors[key] = .blue
    } else {
      colors[key] = cycle[workerIndex % cycle.count]
      workerIndex += 1
    }
  }
  return colors
}

/// Looks up a member's color key from an assignment map, falling back to `.purple`.
public func swarmMemberColorOf(
  _ colors: [String: SwarmMemberColorKey],
  name: String
) -> SwarmMemberColorKey {
  colors[name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] ?? .purple
}

/// First letter or digit of a member name (ignoring leading `@`), uppercased.
public func swarmMemberInitial(_ name: String) -> String {
  var cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
  while cleaned.hasPrefix("@") { cleaned.removeFirst() }
  let alnum = cleaned.first { ch in
    ch.unicodeScalars.contains { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }
  }
  let chosen = alnum ?? cleaned.first
  return chosen.map { String($0).uppercased() } ?? "?"
}

// MARK: - Timestamps & Title Cleaning

/// Parses a Swarm timestamp (ISO-8601, `YYYY-MM-DD HH:MM:SS`, or local `HH:MM[:SS]`) into epoch ms.
public func parseSwarmTimestamp(
  _ raw: String?,
  referenceMs: Double,
  calendar: Calendar = .current
) -> Double? {
  guard let raw else { return nil }
  let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !trimmed.isEmpty else { return nil }

  let full = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
  if let match = SwarmRegex.shortTime.firstMatch(in: trimmed, range: full),
    let hRange = Range(match.range(at: 1), in: trimmed),
    let mRange = Range(match.range(at: 2), in: trimmed),
    let hh = Int(trimmed[hRange]),
    let mm = Int(trimmed[mRange])
  {
    let ss: Int
    if match.range(at: 3).location != NSNotFound, let sRange = Range(match.range(at: 3), in: trimmed) {
      ss = Int(trimmed[sRange]) ?? 0
    } else {
      ss = 0
    }
    guard hh <= 23, mm <= 59, ss <= 59 else { return nil }
    let refDate = Date(timeIntervalSince1970: referenceMs / 1000)
    var comps = calendar.dateComponents([.year, .month, .day], from: refDate)
    comps.hour = hh
    comps.minute = mm
    comps.second = ss
    guard let candidateDate = calendar.date(from: comps) else { return nil }
    let candidate = candidateDate.timeIntervalSince1970 * 1000
    let halfDay = 12 * 60 * SwarmTimeline.minuteMs
    let fullDay = 24 * 60 * SwarmTimeline.minuteMs
    return (candidate - referenceMs) > halfDay ? candidate - fullDay : candidate
  }

  // ISO-8601 with timezone (`Z` or `±HH:MM`)
  let isoFrac = ISO8601DateFormatter()
  isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  if let date = isoFrac.date(from: trimmed) {
    return date.timeIntervalSince1970 * 1000
  }
  let isoPlain = ISO8601DateFormatter()
  isoPlain.formatOptions = [.withInternetDateTime]
  if let date = isoPlain.date(from: trimmed) {
    return date.timeIntervalSince1970 * 1000
  }

  // Local datetime without timezone (`YYYY-MM-DD HH:MM:SS` or `YYYY-MM-DDTHH:MM:SS`)
  if let match = SwarmRegex.localDateTime.firstMatch(in: trimmed, range: full),
    let yRange = Range(match.range(at: 1), in: trimmed),
    let moRange = Range(match.range(at: 2), in: trimmed),
    let dRange = Range(match.range(at: 3), in: trimmed),
    let hRange = Range(match.range(at: 4), in: trimmed),
    let miRange = Range(match.range(at: 5), in: trimmed),
    let year = Int(trimmed[yRange]),
    let month = Int(trimmed[moRange]),
    let day = Int(trimmed[dRange]),
    let hour = Int(trimmed[hRange]),
    let minute = Int(trimmed[miRange])
  {
    var second = 0
    if match.range(at: 6).location != NSNotFound, let sRange = Range(match.range(at: 6), in: trimmed) {
      second = Int(trimmed[sRange]) ?? 0
    }
    var msFrac: Double = 0
    if match.range(at: 7).location != NSNotFound, let fRange = Range(match.range(at: 7), in: trimmed) {
      let digits = String(trimmed[fRange].prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
      msFrac = Double(digits) ?? 0
    }
    var comps = DateComponents()
    comps.calendar = calendar
    comps.timeZone = calendar.timeZone
    comps.year = year
    comps.month = month
    comps.day = day
    comps.hour = hour
    comps.minute = minute
    comps.second = second
    if let date = calendar.date(from: comps) {
      return date.timeIntervalSince1970 * 1000 + msFrac
    }
  }

  return nil
}

/// Cleans inline Markdown formatting and `[done]`/`[stall]` tags from a single line of text
/// in strictly O(N) linear time without backtracking regexes.
private func cleanMarkdownLine(_ rawLine: String) -> String {
  var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !line.isEmpty else { return "" }
  if SwarmRegex.matches(SwarmRegex.fenceDelimiter, in: line) { return "" }
  line = SwarmRegex.replace(SwarmRegex.blockquote, in: line, with: "")
  line = SwarmRegex.replace(SwarmRegex.heading, in: line, with: "")
  line = SwarmRegex.replace(SwarmRegex.listMarker, in: line, with: "")
  line = SwarmRegex.replace(SwarmRegex.doneOrStallTag, in: line, with: " ")
  line = stripMarkdownLinksAndImagesLinear(line)
  line = stripInlineCodeLinear(line)
  line = stripStrongOrStrikeLinear(line)
  line = stripEmphasisLinear(line)
  line = SwarmRegex.replace(SwarmRegex.whitespaceRun, in: line, with: " ")
    .trimmingCharacters(in: .whitespacesAndNewlines)
  line = SwarmRegex.replace(SwarmRegex.leadingPunct, in: line, with: "")
    .trimmingCharacters(in: .whitespacesAndNewlines)
  return line
}

/// Linear O(N) replacement for `!?\[([^\]]*)\]\([^)]*\)` -> `$1` (empty alt allowed only for images).
private func stripMarkdownLinksAndImagesLinear(_ text: String) -> String {
  guard text.contains("](") else { return text }
  let chars = Array(text)
  let count = chars.count
  var out = ""
  out.reserveCapacity(count)
  var i = 0
  var lastOpenBracket: Int? = nil
  var copiedUpTo = 0
  var noMoreCloseParen = false

  while i < count {
    let ch = chars[i]
    if ch == "[" {
      if lastOpenBracket == nil {
        lastOpenBracket = i
      }
      i += 1
      continue
    }
    if ch == "]" {
      let open = lastOpenBracket
      lastOpenBracket = nil
      if !noMoreCloseParen, let open, i + 1 < count, chars[i + 1] == "(" {
        let isImage = open > copiedUpTo && chars[open - 1] == "!"
        let labelStart = open + 1
        let labelEmpty = labelStart == i
        if isImage || !labelEmpty {
          var closeParen = i + 2
          while closeParen < count, chars[closeParen] != ")" {
            closeParen += 1
          }
          if closeParen < count {
            let matchStart = isImage ? open - 1 : open
            out.append(contentsOf: chars[copiedUpTo..<matchStart])
            out.append(contentsOf: chars[labelStart..<i])
            copiedUpTo = closeParen + 1
            i = closeParen + 1
            continue
          }
          noMoreCloseParen = true
        }
      }
    }
    i += 1
  }
  if copiedUpTo == 0 { return text }
  out.append(contentsOf: chars[copiedUpTo..<count])
  return out
}

/// Linear O(N) replacement for `` `+([^`]+)`+ `` -> `$1`.
private func stripInlineCodeLinear(_ text: String) -> String {
  guard text.contains("`") else { return text }
  let chars = Array(text)
  let count = chars.count
  var out = ""
  out.reserveCapacity(count)
  var i = 0
  while i < count {
    if chars[i] == "`" {
      let openStart = i
      while i < count, chars[i] == "`" { i += 1 }
      let contentStart = i
      while i < count, chars[i] != "`" { i += 1 }
      if i > contentStart, i < count {
        // Matched opening backticks + non-empty content + closing backticks.
        out.append(contentsOf: chars[contentStart..<i])
        while i < count, chars[i] == "`" { i += 1 }
      } else {
        out.append(contentsOf: chars[openStart..<i])
      }
    } else {
      out.append(chars[i])
      i += 1
    }
  }
  return out
}

/// Linear O(N) replacement for `(\*\*|__|~~)(.*?)\1` -> `$2` using failure watermarks.
private func stripStrongOrStrikeLinear(_ text: String) -> String {
  guard text.contains("**") || text.contains("__") || text.contains("~~") else { return text }
  let chars = Array(text)
  let count = chars.count
  var out = ""
  out.reserveCapacity(count)
  var noMoreStar = false
  var noMoreUnder = false
  var noMoreTilde = false
  var i = 0

  while i < count {
    if i + 1 < count, chars[i] == chars[i + 1],
      chars[i] == "*" || chars[i] == "_" || chars[i] == "~"
    {
      let mark = chars[i]
      let exhausted = (mark == "*" && noMoreStar) || (mark == "_" && noMoreUnder) || (mark == "~" && noMoreTilde)
      if !exhausted {
        var j = i + 2
        var found: Int? = nil
        while j + 1 < count {
          if chars[j] == mark && chars[j + 1] == mark {
            found = j
            break
          }
          j += 1
        }
        if let close = found {
          out.append(contentsOf: chars[(i + 2)..<close])
          i = close + 2
          continue
        }
        if mark == "*" { noMoreStar = true } else if mark == "_" { noMoreUnder = true } else { noMoreTilde = true }
      }
    }
    out.append(chars[i])
    i += 1
  }
  return out
}

/// Linear O(N) replacement for `(?<!\w)(\*|_)(?!\s)(.+?)(?<!\s)\1(?!\w)` -> `$2`.
private func stripEmphasisLinear(_ text: String) -> String {
  guard text.contains("*") || text.contains("_") else { return text }
  let chars = Array(text)
  let count = chars.count
  var out = ""
  out.reserveCapacity(count)
  var noMoreStar = false
  var noMoreUnder = false
  var i = 0

  func isWord(_ ch: Character) -> Bool {
    ch.isLetter || ch.isNumber || ch == "_"
  }

  while i < count {
    let ch = chars[i]
    if ch == "*" || ch == "_" {
      let exhausted = (ch == "*" && noMoreStar) || (ch == "_" && noMoreUnder)
      let prevIsWord = i > 0 && isWord(chars[i - 1])
      let nextExistsAndNonSpace = i + 1 < count && !chars[i + 1].isWhitespace
      if !exhausted && !prevIsWord && nextExistsAndNonSpace {
        var j = i + 2
        var found: Int? = nil
        while j < count {
          if chars[j] == ch, !chars[j - 1].isWhitespace, j + 1 == count || !isWord(chars[j + 1]) {
            found = j
            break
          }
          j += 1
        }
        if let close = found {
          out.append(contentsOf: chars[(i + 1)..<close])
          i = close + 1
          continue
        }
        if ch == "*" { noMoreStar = true } else { noMoreUnder = true }
      }
    }
    out.append(ch)
    i += 1
  }
  return out
}

/// Extracts a block's title from a post or summary: the first non-empty line stripped of Markdown
/// syntax and `[done]` / `[stall]` tags.
public func stripSwarmPostTitle(_ text: String) -> String {
  let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
  for raw in normalized.components(separatedBy: "\n") {
    let cleaned = cleanMarkdownLine(raw)
    if !cleaned.isEmpty { return cleaned }
  }
  return ""
}

/// Extracts up to three concise summary lines after the title line for a block's popover.
public func extractSwarmPostSummary(_ text: String) -> [String]? {
  let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
  var skippedTitle = false
  var out: [String] = []
  for raw in normalized.components(separatedBy: "\n") {
    let cleaned = cleanMarkdownLine(raw)
    guard !cleaned.isEmpty else { continue }
    if !skippedTitle {
      skippedTitle = true
      continue
    }
    out.append(cleaned)
    if out.count >= SwarmTimeline.maxTooltipSummaryLines { break }
  }
  return out.isEmpty ? nil : out
}

// MARK: - Activity Counts & Timeline Span

/// Counts active working members and pending approval ("needs you") members using the exact same
/// semantics for both the session header and the lanes header.
public func countSwarmActivity(
  snapshot: SwarmSnapshot?,
  pendingApprovals: [SwarmPendingApproval],
  badge: SwarmBadgeSummary? = nil
) -> SwarmActivityCounts {
  guard let snapshot else {
    let needsYouCount = max(pendingApprovals.count, badge?.waitingApprovalCount ?? 0)
    let rawActive = badge?.activeCount ?? 0
    return SwarmActivityCounts(
      workingCount: max(0, rawActive - needsYouCount),
      needsYouCount: needsYouCount)
  }

  var approvalMembers: Set<String> = []
  for approval in pendingApprovals {
    let key = approval.memberName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if !key.isEmpty { approvalMembers.insert(key) }
  }

  var workingCount = 0
  var matchedApprovals = 0
  for member in snapshot.members {
    let key = member.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if approvalMembers.contains(key) {
      matchedApprovals += 1
      continue
    }
    if member.state == .working {
      workingCount += 1
    }
  }
  let unmatchedApprovals = max(0, approvalMembers.count - matchedApprovals)
  return SwarmActivityCounts(
    workingCount: workingCount,
    needsYouCount: matchedApprovals + unmatchedApprovals)
}

/// Computes the lanes time window span:
/// - Compact / phone / narrow panel: fixed 12 minutes;
/// - Wide / maximized (>= 700 pt): covers the runtime from `startedAt` to `now`, clamped to 10 min .. 2 h.
public func computeSwarmTimelineSpan(startedAt: Double, now: Double, maximized: Bool) -> Double {
  guard maximized else { return SwarmTimeline.panelSpanMs }
  let runtime = max(0, now - startedAt)
  let rounded = ceil(runtime / SwarmTimeline.minuteMs) * SwarmTimeline.minuteMs
  return max(SwarmTimeline.maxMinSpanMs, min(SwarmTimeline.maxMaxSpanMs, rounded))
}

/// Convenience overload taking a derived `SwarmLanesResult`.
public func computeSwarmTimelineSpan(_ lanes: SwarmLanesResult, maximized: Bool) -> Double {
  computeSwarmTimelineSpan(startedAt: lanes.startedAt, now: lanes.now, maximized: maximized)
}

// MARK: - Lanes Derivation

private struct TimedSwarmPost {
  let post: SwarmPost
  let agentKey: String
  let ts: Double
}

private func postTargetsMember(
  _ post: SwarmPost,
  memberKey: String,
  postBySeq: [Int: SwarmPost]
) -> Bool {
  if post.agent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == memberKey {
    return false
  }
  for mention in post.mentions {
    let target = mention.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if target == memberKey || target == "all" { return true }
  }
  for seq in post.refs {
    if let refPost = postBySeq[seq],
      refPost.agent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == memberKey
    {
      return true
    }
  }
  return false
}

/// Derives the Swarm member lanes timeline (agents, work blocks, handoff curves, and counts)
/// purely from `SwarmSnapshot`, per-member pending approval requests, and `now` (epoch ms).
public func deriveSwarmLanes(
  snapshot: SwarmSnapshot,
  pendingApprovals: [SwarmPendingApproval],
  now: Double,
  memberTurnStartedAt: [String: Double] = [:],
  calendar: Calendar = .current
) -> SwarmLanesResult {
  let sortedPosts = snapshot.posts.sorted { $0.seq < $1.seq }
  var postBySeq: [Int: SwarmPost] = [:]
  postBySeq.reserveCapacity(sortedPosts.count)
  for post in sortedPosts { postBySeq[post.seq] = post }

  let createdAtMs = parseSwarmTimestamp(snapshot.createdAt, referenceMs: now, calendar: calendar)

  var timedPosts: [TimedSwarmPost] = []
  timedPosts.reserveCapacity(sortedPosts.count)
  var prevParsedTs = createdAtMs
  for post in sortedPosts {
    let parsed = parseSwarmTimestamp(post.time, referenceMs: now, calendar: calendar)
    let ts = parsed ?? prevParsedTs ?? (now - SwarmTimeline.unpromptedFallbackMs)
    prevParsedTs = ts
    timedPosts.append(
      TimedSwarmPost(
        post: post,
        agentKey: post.agent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
        ts: ts))
  }

  var approvalsByMember: [String: [SwarmPendingApproval]] = [:]
  var approvalKeyOrder: [String] = []
  for approval in pendingApprovals {
    let key = approval.memberName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !key.isEmpty else { continue }
    if approvalsByMember[key] == nil { approvalKeyOrder.append(key) }
    approvalsByMember[key, default: []].append(approval)
  }
  for key in approvalKeyOrder {
    approvalsByMember[key]?.sort { $0.requestedAt < $1.requestedAt }
  }

  let speakers = Set(timedPosts.map(\.agentKey))
  var visibleMembers: [SwarmMember] = []
  var seenKeys: Set<String> = []
  for member in snapshot.members {
    let key = member.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !key.isEmpty, !seenKeys.contains(key) else { continue }
    if member.state == .killed && !speakers.contains(key) && approvalsByMember[key] == nil {
      continue
    }
    seenKeys.insert(key)
    visibleMembers.append(member)
  }
  for key in approvalKeyOrder where !seenKeys.contains(key) {
    guard let first = approvalsByMember[key]?.first else { continue }
    seenKeys.insert(key)
    visibleMembers.append(
      SwarmMember(
        name: first.memberName,
        conversationId: "",
        sessionId: first.sessionId,
        role: inferSwarmMemberRole(first.memberName),
        state: .working,
        model: nil,
        workspaceMode: .inherit,
        channels: [defaultSwarmChannel],
        lastReadSeq: 0,
        lastPostSeq: 0))
  }

  let colorMap = assignSwarmMemberColors(visibleMembers)
  let agents: [SwarmLaneAgent] = visibleMembers.map { member in
    SwarmLaneAgent(
      id: member.name,
      name: member.name,
      role: member.role,
      model: member.model?.isEmpty == false ? member.model : nil,
      colorKey: swarmMemberColorOf(colorMap, name: member.name))
  }
  var canonicalNameByKey: [String: String] = [:]
  var canonicalKeysInOrder: [String] = []
  for agent in agents {
    let key = agent.id.lowercased()
    canonicalNameByKey[key] = agent.id
    canonicalKeysInOrder.append(key)
  }

  struct InternalTask {
    var task: SwarmLaneTask
    var agentKey: String
    var endPost: TimedSwarmPost?
  }

  var tasks: [InternalTask] = []
  var workingCount = 0
  var needsYouCount = 0

  for member in visibleMembers {
    let memberKey = member.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let ownPosts = timedPosts.filter { $0.agentKey == memberKey }
    let turnStartedAt = memberTurnStartedAt[memberKey]

    var prevOwnSeq = 0
    var prevOwnTs: Double? = nil
    var lastBlockEnd: Double? = nil
    var openStallIndex: Int? = nil
    var openStallPost: TimedSwarmPost? = nil

    func findTrigger(afterSeq: Int, beforeSeq: Int?) -> TimedSwarmPost? {
      for tp in timedPosts {
        if tp.post.seq <= afterSeq { continue }
        if let beforeSeq, tp.post.seq >= beforeSeq { break }
        if postTargetsMember(tp.post, memberKey: memberKey, postBySeq: postBySeq) {
          return tp
        }
      }
      return nil
    }

    for tp in ownPosts {
      let post = tp.post
      let ts = tp.ts

      if let stallIdx = openStallIndex, let stallTP = openStallPost {
        let interveningTrigger = findTrigger(afterSeq: stallTP.post.seq, beforeSeq: post.seq)
        if post.kind != .stall,
          let interveningTrigger,
          interveningTrigger.ts > stallTP.ts,
          interveningTrigger.ts < ts
        {
          // Unblocked by a message before posting again: close stall at the trigger, then draw done.
          tasks[stallIdx].task.end = interveningTrigger.ts
          lastBlockEnd = interveningTrigger.ts
          openStallIndex = nil
          openStallPost = nil
        } else {
          // Stalled until this member posts again.
          let stallEnd = max(tasks[stallIdx].task.start, ts)
          tasks[stallIdx].task.end = stallEnd
          lastBlockEnd = stallEnd
          if post.kind != .stall {
            tasks[stallIdx].endPost = tp
            openStallIndex = nil
            openStallPost = nil
            prevOwnSeq = post.seq
            prevOwnTs = ts
            continue
          }
          openStallIndex = nil
          openStallPost = nil
        }
      }

      if post.kind == .stall {
        let start = lastBlockEnd.map { max($0, ts) } ?? ts
        let title = stripSwarmPostTitle(post.text)
        let stallTask = InternalTask(
          task: SwarmLaneTask(
            id: "stall-\(post.seq)",
            agentId: member.name,
            title: title.isEmpty ? member.name : title,
            status: .failed,
            start: start,
            end: nil,
            summary: extractSwarmPostSummary(post.text),
            postSeq: post.seq),
          agentKey: memberKey,
          endPost: nil)
        openStallIndex = tasks.count
        openStallPost = tp
        tasks.append(stallTask)
        prevOwnSeq = post.seq
        prevOwnTs = ts
        continue
      }

      let trigger = findTrigger(afterSeq: prevOwnSeq, beforeSeq: post.seq)
      let rawStart: Double
      if let trigger {
        rawStart = trigger.ts
      } else if let prevOwnTs {
        rawStart = max(prevOwnTs, ts - SwarmTimeline.unpromptedFallbackMs)
      } else {
        rawStart = ts - SwarmTimeline.unpromptedFallbackMs
      }
      var start = lastBlockEnd.map { max($0, rawStart) } ?? rawStart
      if start > ts { start = ts }
      let end = max(start, ts)

      let title = stripSwarmPostTitle(post.text)
      tasks.append(
        InternalTask(
          task: SwarmLaneTask(
            id: "p-\(post.seq)",
            agentId: member.name,
            title: title.isEmpty ? member.name : title,
            status: .done,
            start: start,
            end: end,
            summary: extractSwarmPostSummary(post.text),
            postSeq: post.seq),
          agentKey: memberKey,
          endPost: tp))

      lastBlockEnd = end
      prevOwnSeq = post.seq
      prevOwnTs = ts
    }

    if let activeApproval = approvalsByMember[memberKey]?.first {
      let requestedAt =
        activeApproval.requestedAt.isFinite ? activeApproval.requestedAt : (now - SwarmTimeline.unpromptedFallbackMs)
      if let stallIdx = openStallIndex {
        let stallEnd = max(tasks[stallIdx].task.start, min(now, requestedAt))
        tasks[stallIdx].task.end = stallEnd
        lastBlockEnd = stallEnd
      }
      let rawStart = lastBlockEnd.map { max($0, requestedAt) } ?? requestedAt
      let start = min(now, rawStart)
      tasks.append(
        InternalTask(
          task: SwarmLaneTask(
            id: "ask-\(activeApproval.sessionId)-\(activeApproval.entryId)",
            agentId: member.name,
            title: activeApproval.title.isEmpty ? member.name : activeApproval.title,
            status: .waiting,
            start: start,
            end: nil,
            ask: activeApproval.ask,
            approval: activeApproval),
          agentKey: memberKey,
          endPost: nil))
      needsYouCount += 1
    } else if member.state == .working {
      let trigger = findTrigger(afterSeq: prevOwnSeq, beforeSeq: nil)
      if let stallIdx = openStallIndex {
        let stallStart = tasks[stallIdx].task.start
        let resumeAt: Double
        if let trigger {
          resumeAt = max(stallStart, trigger.ts)
        } else if let turnStartedAt, turnStartedAt > stallStart {
          resumeAt = min(now, turnStartedAt)
        } else {
          resumeAt = stallStart
        }
        tasks[stallIdx].task.end = resumeAt
        lastBlockEnd = resumeAt
      }
      let rawStart: Double
      if let trigger {
        rawStart = trigger.ts
      } else if let prevOwnTs {
        rawStart = (turnStartedAt != nil && turnStartedAt! > prevOwnTs) ? turnStartedAt! : prevOwnTs
      } else {
        rawStart = turnStartedAt ?? createdAtMs ?? (now - SwarmTimeline.unpromptedFallbackMs)
      }
      let start = min(now, lastBlockEnd.map { max($0, rawStart) } ?? rawStart)
      let cleanedSummary = member.summary.map(stripSwarmPostTitle) ?? ""
      tasks.append(
        InternalTask(
          task: SwarmLaneTask(
            id: "run-\(member.name)",
            agentId: member.name,
            title: cleanedSummary.isEmpty ? member.name : cleanedSummary,
            status: .running,
            start: start,
            end: nil),
          agentKey: memberKey,
          endPost: nil))
      workingCount += 1
    }
  }

  // Group task indices per agent sorted by start time for handoff curve resolution.
  var taskIndicesByAgent: [String: [Int]] = [:]
  for idx in tasks.indices {
    taskIndicesByAgent[tasks[idx].agentKey, default: []].append(idx)
  }
  for key in taskIndicesByAgent.keys {
    taskIndicesByAgent[key]?.sort { lhs, rhs in
      let a = tasks[lhs].task
      let b = tasks[rhs].task
      if a.start != b.start { return a.start < b.start }
      return (a.postSeq ?? Int.max) < (b.postSeq ?? Int.max)
    }
  }

  // Handoff curves: a completed block whose ending post @-mentions or #seq-references another
  // member connects to that member's next block.
  for idx in tasks.indices {
    guard tasks[idx].task.status == .done, let endPost = tasks[idx].endPost else { continue }
    let selfAgentKey = tasks[idx].agentKey
    var targetKeys: [String] = []
    var seenTargets: Set<String> = []

    func addTarget(_ rawKey: String) {
      let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard !key.isEmpty, key != selfAgentKey, !seenTargets.contains(key), canonicalNameByKey[key] != nil else {
        return
      }
      seenTargets.insert(key)
      targetKeys.append(key)
    }

    for mention in endPost.post.mentions {
      let normalized = mention.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if normalized == "all" {
        for key in canonicalKeysInOrder { addTarget(key) }
      } else if !normalized.hasPrefix("#") {
        addTarget(normalized)
      }
    }
    for refSeq in endPost.post.refs {
      if let refPost = postBySeq[refSeq] {
        addTarget(refPost.agent)
      }
    }

    var handoffIds: [String] = []
    for targetKey in targetKeys {
      guard let candidateIndices = taskIndicesByAgent[targetKey] else { continue }
      if let nextIdx = candidateIndices.first(where: { candIdx in
        let candidate = tasks[candIdx].task
        if let seq = candidate.postSeq, seq <= endPost.post.seq { return false }
        return candidate.start >= endPost.ts - SwarmTimeline.handoffClockSlackMs
      }) {
        let nextId = tasks[nextIdx].task.id
        if !handoffIds.contains(nextId) {
          handoffIds.append(nextId)
        }
      }
    }
    tasks[idx].task.handoffTo = handoffIds
  }

  var startedAt = createdAtMs ?? Double.infinity
  var latestActivityAt = createdAtMs ?? 0
  for tp in timedPosts {
    if tp.ts < startedAt { startedAt = tp.ts }
    if tp.ts > latestActivityAt { latestActivityAt = tp.ts }
  }
  for internalTask in tasks {
    if internalTask.task.start < startedAt { startedAt = internalTask.task.start }
    let endTs = internalTask.task.end ?? now
    if endTs > latestActivityAt { latestActivityAt = endTs }
  }
  if !startedAt.isFinite {
    startedAt = now - SwarmTimeline.panelSpanMs
  }
  if latestActivityAt <= 0 {
    latestActivityAt = now
  }

  return SwarmLanesResult(
    agents: agents,
    tasks: tasks.map(\.task),
    workingCount: workingCount,
    needsYouCount: needsYouCount,
    startedAt: startedAt,
    latestActivityAt: latestActivityAt,
    now: now)
}

// MARK: - Board Messages Derivation

private func formatBoardClock(_ raw: String, calendar: Calendar = .current) -> String? {
  let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !trimmed.isEmpty else { return nil }
  let full = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
  if let match = SwarmRegex.shortTime.firstMatch(in: trimmed, range: full),
    let hRange = Range(match.range(at: 1), in: trimmed),
    let mRange = Range(match.range(at: 2), in: trimmed)
  {
    return "\(trimmed[hRange]):\(trimmed[mRange])"
  }
  guard
    let parsed = parseSwarmTimestamp(trimmed, referenceMs: Date.now.timeIntervalSince1970 * 1000, calendar: calendar)
  else {
    return trimmed
  }
  let comps = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: parsed / 1000))
  let h = comps.hour ?? 0
  let m = comps.minute ?? 0
  return String(format: "%02d:%02d", h, m)
}

/// Derives shared message board entries from `SwarmSnapshot.posts`.
/// A question addressed to `you` carries `.question` ("Needs you") ONLY while the sender has an
/// unanswered pending approval request; once settled, it becomes a regular `.ask` message.
public func deriveSwarmBoardMessages(
  snapshot: SwarmSnapshot,
  pendingApprovals: [SwarmPendingApproval],
  calendar: Calendar = .current
) -> [SwarmBoardMessage] {
  let sortedPosts = snapshot.posts.sorted { $0.seq < $1.seq }
  var postBySeq: [Int: SwarmPost] = [:]
  for post in sortedPosts { postBySeq[post.seq] = post }

  var canonicalByKey: [String: String] = [:]
  for member in snapshot.members {
    canonicalByKey[member.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = member.name
  }
  let coordinatorName = snapshot.members.first { $0.role == .coordinator }?.name
  let pendingMembers = Set(
    pendingApprovals
      .map { $0.memberName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .filter { !$0.isEmpty }
  )

  func resolveName(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let key = trimmed.lowercased()
    if key == "you" || key == "user" { return "you" }
    if key == "all" { return "all" }
    return canonicalByKey[key] ?? trimmed
  }

  return sortedPosts.map { post in
    let from = resolveName(post.agent)
    let fromKey = from.lowercased()

    var recipients: [String] = []
    var broadcast = false
    for mention in post.mentions {
      let mKey = mention.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if mKey.isEmpty || mKey.hasPrefix("#") { continue }
      if mKey == "all" {
        broadcast = true
        break
      }
      let resolved = resolveName(mention)
      if resolved.lowercased() == fromKey { continue }
      if !recipients.contains(resolved) { recipients.append(resolved) }
    }

    let firstValidRef = post.refs.first { postBySeq[$0] != nil }
    let refAuthor = firstValidRef.flatMap { postBySeq[$0] }.map { resolveName($0.agent) }

    let to: [String]
    if broadcast {
      to = ["all"]
    } else if !recipients.isEmpty {
      to = recipients
    } else if let refAuthor, refAuthor.lowercased() != fromKey {
      to = [refAuthor]
    } else if let coordinatorName, fromKey != coordinatorName.lowercased(), fromKey != "you" {
      to = [coordinatorName]
    } else {
      to = ["all"]
    }

    let addressedToYou = to.contains("you")
    let kind: SwarmBoardMessageKind
    if addressedToYou {
      kind = pendingMembers.contains(fromKey) ? .question : .ask
    } else if post.kind == .brief {
      kind = .handoff
    } else if post.kind == .done {
      kind = .share
    } else if post.kind == .stall {
      kind = .ask
    } else if firstValidRef != nil {
      kind = .reply
    } else if post.text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") {
      kind = .ask
    } else {
      kind = .reply
    }

    return SwarmBoardMessage(
      id: String(post.seq),
      seq: post.seq,
      channel: post.channel,
      from: from,
      to: to,
      kind: kind,
      text: post.text,
      at: formatBoardClock(post.time, calendar: calendar),
      replyTo: firstValidRef.map(String.init))
  }
}

// MARK: - Session List / Sidebar Members Derivation

private func normalizeSwarmMemberTitle(_ raw: String?) -> String {
  guard let raw else { return "" }
  var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
  while trimmed.hasPrefix("@") { trimmed.removeFirst() }
  return trimmed.lowercased()
}

private func cleanSwarmMemberDisplayName(_ raw: String?, fallback: String) -> String {
  guard let raw else { return fallback }
  var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
  while trimmed.hasPrefix("@") { trimmed.removeFirst() }
  return trimmed.isEmpty ? fallback : trimmed
}

/// Derives the ordered Swarm member rows for a Coordinator session row in the session list,
/// using the live `SwarmSnapshot` when loaded and falling back to its sub-agent summaries before
/// the thread is opened. Colors match the lanes and message board exactly.
public func deriveSwarmSidebarMembers(
  hasSwarm: Bool,
  snapshot: SwarmSnapshot?,
  subagents: [SessionSummary]
) -> [SwarmSidebarMember] {
  guard hasSwarm else { return [] }

  var bySessionId: [String: SessionSummary] = [:]
  var byConversationId: [String: SessionSummary] = [:]
  var byNormalizedName: [String: SessionSummary] = [:]
  for sub in subagents {
    bySessionId[sub.id] = sub
    if let acp = sub.acpSessionId, !acp.isEmpty { byConversationId[acp] = sub }
    let norm = normalizeSwarmMemberTitle(sub.title)
    if !norm.isEmpty && byNormalizedName[norm] == nil {
      byNormalizedName[norm] = sub
    }
  }

  if let snapshot {
    let liveMembers = snapshot.members.filter { $0.state != .killed }
    let colors = assignSwarmMemberColors(liveMembers)
    var out: [SwarmSidebarMember] = []
    for member in liveMembers where member.role != .coordinator {
      let matched =
        member.sessionId.flatMap { bySessionId[$0] }
        ?? (!member.conversationId.isEmpty ? byConversationId[member.conversationId] : nil)
        ?? byNormalizedName[normalizeSwarmMemberTitle(member.name)]
      let needsYou = (matched?.permissionCount ?? 0) > 0 || matched?.attention == .permission
      let subRunning = matched.map { $0.status.isRunning || $0.status == .starting } ?? false
      let working = !needsYou && (member.state == .working || subRunning)
      out.append(
        SwarmSidebarMember(
          name: member.name,
          colorKey: swarmMemberColorOf(colors, name: member.name),
          sessionId: matched?.id ?? member.sessionId,
          summary: matched,
          working: working,
          needsYou: needsYou))
    }
    return out
  }

  // Snapshot not loaded yet: fall back to Swarm subagents (createdAt ascending = join order).
  let orderedSubs = subagents.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
  let prefixed = orderedSubs.filter {
    $0.title?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("@") == true
  }
  let candidates = prefixed.isEmpty ? orderedSubs : prefixed
  guard !candidates.isEmpty else { return [] }

  let names = candidates.map { cleanSwarmMemberDisplayName($0.title, fallback: $0.id) }
  var colorInputs: [(name: String, role: SwarmMemberRole)] = [(name: "coordinator", role: .coordinator)]
  colorInputs.append(contentsOf: names.map { (name: $0, role: .worker) })
  let colors = assignSwarmMemberColors(colorInputs)

  return zip(candidates, names).map { sub, name in
    let needsYou = sub.permissionCount > 0 || sub.attention == .permission
    let working = !needsYou && (sub.status.isRunning || sub.status == .starting)
    return SwarmSidebarMember(
      name: name,
      colorKey: swarmMemberColorOf(colors, name: name),
      sessionId: sub.id,
      summary: sub,
      working: working,
      needsYou: needsYou)
  }
}
