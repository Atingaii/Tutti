import Foundation

/// Normalized display fields for rendering a `BotNoticeEntry` card cleanly inside narrow thread widths.
public struct BotNoticeDisplay: Equatable, Hashable, Sendable {
  /// Default upper bound (in weighted visual units: CJK/fullwidth/emoji = 2, Latin/ASCII = 1)
  /// for preserving a routine's name directly inside the compact source badge.
  public static let maxRoutineBadgeDisplayUnits = 28

  /// Concise label shown inside `BotSourceBadge`, or `nil` to use the badge's default label for `sourceKind`.
  public var badgeLabel: String?
  /// Optional secondary sender text shown next to the badge, omitted when empty or redundant.
  public var senderLabel: String?
  /// Optional prompt body shown below the header, omitted when empty or already shown verbatim in both badge and job row.
  public var asked: String?
  /// Single-line title shown in the tappable job row.
  public var jobTitle: String

  public init(badgeLabel: String?, senderLabel: String?, asked: String?, jobTitle: String) {
    self.badgeLabel = badgeLabel
    self.senderLabel = senderLabel
    self.asked = asked
    self.jobTitle = jobTitle
  }

  /// Resolves concise, deduplicated display fields for a `BotNoticeEntry`.
  ///
  /// For routine-triggered notices where the host falls back to a long or multi-line prompt as the
  /// routine name, `badgeLabel` falls back to `routineFallbackLabel` (e.g. localized `"Routine"`)
  /// while preserving legitimate short routine names verbatim.
  public static func resolve(
    entry: BotNoticeEntry,
    routineFallbackLabel: String? = nil,
    maxRoutineBadgeUnits: Int = maxRoutineBadgeDisplayUnits
  ) -> BotNoticeDisplay {
    let jobTitle = collapsedText(entry.job.title) ?? collapsedText(entry.job.projectName) ?? ""
    let sourceLines = nonEmptyLines(of: entry.sourceLabel)
    let rawSourceSingleLine = singleLineText(entry.sourceLabel)
    let rawSourceCollapsed = collapsedText(entry.sourceLabel)

    let badgeLabel: String?
    if entry.sourceKind == .routine {
      let limit = max(1, maxRoutineBadgeUnits)
      if sourceLines.count == 1,
        let candidate = rawSourceSingleLine,
        displayUnits(of: candidate) <= limit
      {
        badgeLabel = candidate
      } else {
        badgeLabel = singleLineText(routineFallbackLabel)
      }
    } else {
      badgeLabel = rawSourceSingleLine
    }

    let trimmedAsked = entry.asked.trimmingCharacters(in: .whitespacesAndNewlines)
    let collapsedAsked = collapsedText(trimmedAsked)

    let resolvedSender: String?
    if let candidate = singleLineText(entry.senderLabel) {
      let duplicatesSource =
        matches(candidate, badgeLabel)
        || matches(candidate, rawSourceSingleLine)
        || matches(candidate, rawSourceCollapsed)
      let duplicatesRoutineContent =
        entry.sourceKind == .routine
        && (matches(candidate, collapsedAsked) || matches(candidate, jobTitle))
      resolvedSender = (duplicatesSource || duplicatesRoutineContent) ? nil : candidate
    } else {
      resolvedSender = nil
    }

    let resolvedAsked: String?
    if trimmedAsked.isEmpty {
      resolvedAsked = nil
    } else if let collapsedAsked,
      matches(collapsedAsked, badgeLabel),
      matches(collapsedAsked, jobTitle)
    {
      resolvedAsked = nil
    } else {
      resolvedAsked = trimmedAsked
    }

    return BotNoticeDisplay(
      badgeLabel: badgeLabel,
      senderLabel: resolvedSender,
      asked: resolvedAsked,
      jobTitle: jobTitle
    )
  }

  /// Returns the first non-empty line with internal whitespace collapsed to single spaces, or `nil` when empty.
  public static func singleLineText(_ raw: String?) -> String? {
    guard let firstLine = nonEmptyLines(of: raw).first else { return nil }
    return collapseHorizontalWhitespace(firstLine)
  }

  /// Collapses all whitespace and newlines across `raw` into single spaces, or returns `nil` when empty.
  public static func collapsedText(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let parts = raw.split(whereSeparator: \.isWhitespace)
    guard !parts.isEmpty else { return nil }
    return parts.joined(separator: " ")
  }

  /// Estimates single-line visual width in weighted character units (wide CJK/fullwidth/emoji = 2, others = 1).
  public static func displayUnits(of text: String) -> Int {
    var total = 0
    for character in text {
      total += isWideCharacter(character) ? 2 : 1
    }
    return total
  }

  private static func nonEmptyLines(of raw: String?) -> [String] {
    guard let raw else { return [] }
    return
      raw
      .split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  private static func collapseHorizontalWhitespace(_ line: String) -> String? {
    let parts = line.split(whereSeparator: \.isWhitespace)
    guard !parts.isEmpty else { return nil }
    return parts.joined(separator: " ")
  }

  private static func matches(_ lhs: String?, _ rhs: String?) -> Bool {
    guard let lhs, let rhs, !lhs.isEmpty, !rhs.isEmpty else { return false }
    return lhs.caseInsensitiveCompare(rhs) == .orderedSame
  }

  private static func isWideCharacter(_ character: Character) -> Bool {
    for scalar in character.unicodeScalars {
      if scalar.properties.isEmojiPresentation {
        return true
      }
      let value = scalar.value
      switch value {
      case 0x1100...0x115F,
        0x2329...0x232A,
        0x2E80...0x303E,
        0x3040...0xA4CF,
        0xA960...0xA97C,
        0xAC00...0xD7A3,
        0xF900...0xFAFF,
        0xFE10...0xFE19,
        0xFE30...0xFE6F,
        0xFF01...0xFF60,
        0xFFE0...0xFFE6,
        0x1F300...0x1FAFF,
        0x20000...0x3FFFD:
        return true
      default:
        continue
      }
    }
    return false
  }
}
