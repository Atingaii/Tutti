import Foundation

/// Parsed UTF-16 structure of an inline composer chip token (mention, GitHub reference, or web link).
public struct ComposerChipSpec: Equatable, Hashable, Sendable {
  public enum MentionKind: Equatable, Hashable, Sendable {
    case file
    case folder
    case terminal
    case device
    case page
  }

  public enum Kind: Equatable, Hashable, Sendable {
    case mention(MentionKind)
    case githubPull
    case githubIssue
    case webLink
  }

  public var kind: Kind
  /// Prefix marker drawn immediately after the icon (such as "#" before a PR or issue number).
  public var mark: String?
  /// Number of leading UTF-16 code units collapsed in favor of the icon and optional `mark`.
  public var hiddenLead: Int
  /// UTF-16 range inside the token collapsed into an ellipsis ("…") for long web paths.
  public var middle: NSRange?
  /// UTF-16 offset where secondary text begins (URL path or GitHub anchor/subpath suffix).
  public var dimmedFrom: Int?

  public init(kind: Kind, mark: String?, hiddenLead: Int, middle: NSRange? = nil, dimmedFrom: Int? = nil) {
    self.kind = kind
    self.mark = mark
    self.hiddenLead = hiddenLead
    self.middle = middle
    self.dimmedFrom = dimmedFrom
  }

  /// Parses `token` into UTF-16 chip offsets, or returns `nil` when `token` should stay plain text.
  public static func parse(_ token: String) -> ComposerChipSpec? {
    let nsToken = token as NSString
    let totalLength = nsToken.length
    guard totalLength > 1 else { return nil }

    if token.hasPrefix("@") {
      let mentionKind: MentionKind =
        token.hasPrefix("@terminal:")
        ? .terminal
        : token.hasPrefix("@device:")
          ? .device
          : token.hasPrefix("@page:")
            ? .page
            : token.hasSuffix("/") ? .folder : .file
      return ComposerChipSpec(kind: .mention(mentionKind), mark: nil, hiddenLead: 1)
    }

    let schemeRange = nsToken.range(of: "://")
    guard schemeRange.location != NSNotFound else { return nil }

    if let github = parseGitHubPullOrIssue(token, totalLength: totalLength) {
      return github
    }

    var lead = NSMaxRange(schemeRange)
    if totalLength >= lead + 4,
      nsToken.substring(with: NSRange(location: lead, length: 4)).lowercased() == "www."
    {
      lead += 4
    }
    guard lead > 0, lead < totalLength else { return nil }

    let hostEnd = nsToken.range(of: "/", range: NSRange(location: lead, length: totalLength - lead)).location
    guard hostEnd != NSNotFound else {
      return ComposerChipSpec(kind: .webLink, mark: nil, hiddenLead: lead)
    }

    let lastSlash = nsToken.range(
      of: "/",
      options: .backwards,
      range: NSRange(location: hostEnd, length: totalLength - hostEnd)
    ).location
    let middle: NSRange? =
      lastSlash > hostEnd + 1 && lastSlash < totalLength
      ? NSRange(location: hostEnd + 1, length: lastSlash - hostEnd - 1)
      : nil
    return ComposerChipSpec(kind: .webLink, mark: nil, hiddenLead: lead, middle: middle, dimmedFrom: hostEnd)
  }

  /// Returns the visible body string rendered for `token` (excluding hidden prefix and replacing
  /// any collapsed middle path with an ellipsis), used to measure body width accurately.
  public func visibleBodyText(in token: String) -> String {
    let nsToken = token as NSString
    let totalLength = nsToken.length
    guard hiddenLead >= 0, hiddenLead < totalLength else { return "" }

    if let middle, middle.location > hiddenLead, NSMaxRange(middle) <= totalLength {
      let before = nsToken.substring(with: NSRange(location: hiddenLead, length: middle.location - hiddenLead))
      let after = nsToken.substring(
        with: NSRange(location: NSMaxRange(middle), length: totalLength - NSMaxRange(middle)))
      return before + ComposerChipLayoutMath.ellipsis + after
    }
    return nsToken.substring(with: NSRange(location: hiddenLead, length: totalLength - hiddenLead))
  }

  /// Linear O(N) parser equivalent to
  /// `/^https:\/\/(?:www\.)?github\.com\/[^\/?#]+\/[^\/?#]+\/(pull|issues)\/(\d+)(?=$|[\/?#])/`,
  /// avoiding Swift `Regex` on the main-thread composer update path.
  private static func parseGitHubPullOrIssue(_ token: String, totalLength: Int) -> ComposerChipSpec? {
    let prefixLength: Int
    if token.hasPrefix("https://github.com/") {
      prefixLength = 19
    } else if token.hasPrefix("https://www.github.com/") {
      prefixLength = 23
    } else {
      return nil
    }
    guard token.count > prefixLength else { return nil }
    let end = token.endIndex
    var cursor = token.index(token.startIndex, offsetBy: prefixLength)

    func readPathSegment() -> Substring? {
      let start = cursor
      while cursor < end {
        let ch = token[cursor]
        if ch == "/" || ch == "?" || ch == "#" { break }
        cursor = token.index(after: cursor)
      }
      return cursor > start ? token[start..<cursor] : nil
    }

    // owner / repo / (pull|issues) / digits
    guard readPathSegment() != nil, cursor < end, token[cursor] == "/" else { return nil }
    cursor = token.index(after: cursor)
    guard readPathSegment() != nil, cursor < end, token[cursor] == "/" else { return nil }
    cursor = token.index(after: cursor)
    guard let kindSegment = readPathSegment(), kindSegment == "pull" || kindSegment == "issues",
      cursor < end, token[cursor] == "/"
    else { return nil }
    cursor = token.index(after: cursor)

    let digitsStart = cursor
    while cursor < end, token[cursor].isASCII, token[cursor].isNumber {
      cursor = token.index(after: cursor)
    }
    let digits = token[digitsStart..<cursor]
    guard !digits.isEmpty, digits.count <= 15 else { return nil }
    if cursor < end {
      let boundary = token[cursor]
      guard boundary == "/" || boundary == "?" || boundary == "#" else { return nil }
    }
    guard let number = Int(digits), number > 0 else { return nil }
    let numberStart = token.utf16.distance(from: token.startIndex, to: digitsStart)
    let numberEnd = token.utf16.distance(from: token.startIndex, to: cursor)
    guard numberStart > 0, numberStart < totalLength else { return nil }
    let kind: Kind = kindSegment == "pull" ? .githubPull : .githubIssue
    let dimmedFrom = numberEnd < totalLength ? numberEnd : nil
    return ComposerChipSpec(kind: kind, mark: "#", hiddenLead: numberStart, dimmedFrom: dimmedFrom)
  }
}

/// Geometry of a single line segment of a composer chip inside an `NSTextLineFragment`.
public struct ComposerChipSegmentGeometry: Equatable, Sendable {
  public var startsToken: Bool
  public var endsToken: Bool
  public var boxMinX: Double
  public var boxMaxX: Double
  public var drawsIcon: Bool
  public var iconMinX: Double
  public var drawsMark: Bool
  public var markMinX: Double
  public var drawsTrail: Bool
  public var trailMinX: Double
  public var trailMaxWidth: Double

  public init(
    startsToken: Bool,
    endsToken: Bool,
    boxMinX: Double,
    boxMaxX: Double,
    drawsIcon: Bool,
    iconMinX: Double,
    drawsMark: Bool,
    markMinX: Double,
    drawsTrail: Bool,
    trailMinX: Double,
    trailMaxWidth: Double
  ) {
    self.startsToken = startsToken
    self.endsToken = endsToken
    self.boxMinX = boxMinX
    self.boxMaxX = boxMaxX
    self.drawsIcon = drawsIcon
    self.iconMinX = iconMinX
    self.drawsMark = drawsMark
    self.markMinX = markMinX
    self.drawsTrail = drawsTrail
    self.trailMinX = trailMinX
    self.trailMaxWidth = trailMaxWidth
  }
}

/// Pure layout, title truncation, and line-segment geometry math for inline composer chips.
public enum ComposerChipLayoutMath {
  public static let ellipsis = "\u{2026}"
  public static let padding: Double = 8
  public static let iconSide: Double = 14
  public static let gap: Double = 5
  public static let outset: Double = 4
  public static let radius: Double = 9
  public static let continuationEndInset: Double = 3
  public static let edgeSafetyInset: Double = 2
  public static let defaultFallbackMaxWidth: Double = 260
  public static let minTrailWidth: Double = 36

  /// Horizontal space reserved before the first visible character of a chip.
  public static func leadWidth(mark: String?, measure: (String) -> Double) -> Double {
    var lead = padding + iconSide + gap
    if let mark, !mark.isEmpty {
      lead += measure(mark)
    }
    return lead
  }

  /// Finds up to 4 immediately-following sentence punctuation characters after `tokenRange` so
  /// title truncation can leave room for closing punctuation to stay on the same line (UAX #14).
  public static func trailingPunctuationRange(after tokenRange: NSRange, in text: NSString) -> NSRange? {
    let start = NSMaxRange(tokenRange)
    guard start >= 0, start < text.length else { return nil }
    var cursor = start
    var count = 0
    while cursor < text.length && count < 4 {
      let seq = text.rangeOfComposedCharacterSequence(at: cursor)
      let ch = text.substring(with: seq)
      guard PlainTextStylePlanner.trailingSentencePunctuation.contains(ch) else { break }
      cursor = NSMaxRange(seq)
      count += 1
    }
    return cursor > start ? NSRange(location: start, length: cursor - start) : nil
  }

  /// Truncates a PR/issue title to fit inside `maxChipWidth` alongside the chip's icon, number,
  /// padding, and any immediately trailing punctuation, or returns `nil` when too little width
  /// remains to display a readable title without overflowing or forcing an internal line wrap.
  public static func fittedTrail(
    _ rawTitle: String?,
    leadWidth: Double,
    bodyWidth: Double,
    maxChipWidth: Double,
    trailingReserve: Double = 0,
    measure: (String) -> Double
  ) -> String? {
    guard let rawTitle else { return nil }
    let cleaned =
      rawTitle
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
    guard !cleaned.isEmpty else { return nil }

    let availableBudget =
      floor(maxChipWidth - edgeSafetyInset - max(0, trailingReserve))
      - leadWidth - bodyWidth - padding - gap
    guard availableBudget > 0 else { return nil }

    if measure(cleaned) <= availableBudget {
      return cleaned
    }
    guard availableBudget >= minTrailWidth else { return nil }

    let ellipsisWidth = measure(ellipsis)
    guard ellipsisWidth <= availableBudget else { return nil }

    let chars = Array(cleaned)
    var low = 1
    var high = chars.count
    var best: String?

    while low <= high {
      let mid = (low + high) / 2
      let prefix = String(chars[0..<mid]).trimmingCharacters(in: .whitespaces)
      if prefix.isEmpty {
        low = mid + 1
        continue
      }
      let candidate = prefix + ellipsis
      if measure(candidate) <= availableBudget {
        best = candidate
        low = mid + 1
      } else {
        high = mid - 1
      }
    }
    return best
  }

  /// Computes drawing bounds and element visibility for a single line segment of a chip token.
  ///
  /// Continuation lines (`!startsToken`) never draw the leading icon or mark, preventing overlap
  /// when an over-wide chip must wrap across lines. On the starting line, icon and mark drawing
  /// are additionally guarded against `visibleStartX` so they can never collide with visible glyphs.
  public static func segmentGeometry(
    tokenRange: NSRange,
    segmentRange: NSRange,
    hiddenLead: Int,
    leadWidth: Double,
    hasMark: Bool,
    hasTrail: Bool,
    lineOriginX: Double,
    segmentStartX: Double,
    textEndX: Double,
    visibleStartX: Double?,
    trailingKern: Double
  ) -> ComposerChipSegmentGeometry {
    let startsToken = segmentRange.location == tokenRange.location
    let endsToken = NSMaxRange(segmentRange) == NSMaxRange(tokenRange)
    let visibleStartIndex = tokenRange.location + hiddenLead
    let hiddenOnlySegment = startsToken && NSMaxRange(segmentRange) <= visibleStartIndex

    let boxMinX = lineOriginX + segmentStartX
    let contentEndX: Double
    if hiddenOnlySegment {
      contentEndX = max(textEndX, segmentStartX + leadWidth)
    } else if endsToken {
      contentEndX = textEndX + max(0, trailingKern)
    } else {
      contentEndX = textEndX + continuationEndInset
    }
    let boxMaxX = max(boxMinX, lineOriginX + contentEndX)

    let availableLead: Double
    if !startsToken {
      availableLead = 0
    } else if let visibleStartX {
      availableLead = max(0, visibleStartX - segmentStartX)
    } else {
      availableLead = max(0, boxMaxX - boxMinX)
    }

    let drawsIcon = startsToken && availableLead >= padding + iconSide + 1
    let iconMinX = boxMinX + padding
    let drawsMark = drawsIcon && hasMark && availableLead >= leadWidth - 1
    let markMinX = iconMinX + iconSide + gap

    let trailMinX = lineOriginX + textEndX + gap
    let trailMaxWidth = max(0, boxMaxX - padding - trailMinX)
    let drawsTrail = endsToken && hasTrail && trailMaxWidth >= 4

    return ComposerChipSegmentGeometry(
      startsToken: startsToken,
      endsToken: endsToken,
      boxMinX: boxMinX,
      boxMaxX: boxMaxX,
      drawsIcon: drawsIcon,
      iconMinX: iconMinX,
      drawsMark: drawsMark,
      markMinX: markMinX,
      drawsTrail: drawsTrail,
      trailMinX: trailMinX,
      trailMaxWidth: trailMaxWidth
    )
  }
}
