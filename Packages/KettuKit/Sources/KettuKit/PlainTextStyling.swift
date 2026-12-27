import Foundation

/// Base visual styling parameters of a `PlainTextEditor` that apply across the whole document.
public struct PlainTextBaseStyle: Equatable, Sendable {
  public var enabled: Bool
  public var dark: Bool
  public var fontPointSize: Double
  public var hasChipLineSpacing: Bool

  public init(enabled: Bool, dark: Bool, fontPointSize: Double, hasChipLineSpacing: Bool) {
    self.enabled = enabled
    self.dark = dark
    self.fontPointSize = fontPointSize
    self.hasChipLineSpacing = hasChipLineSpacing
  }
}

/// A single chip token span in UTF-16 coordinates along with its rendered text identity.
public struct PlainTextChipSpan: Equatable, Hashable, Sendable {
  public var range: NSRange
  public var token: String
  public var title: String?

  public init(range: NSRange, token: String, title: String? = nil) {
    self.range = range
    self.token = token
    self.title = title
  }
}

/// Normalized inline highlight spans (references, live tinted ranges, and chips) in a document.
public struct PlainTextStyledSpans: Equatable, Sendable {
  public var references: [NSRange]
  public var tinted: [NSRange]
  public var chips: [PlainTextChipSpan]

  public static let empty = PlainTextStyledSpans()

  public init(references: [NSRange] = [], tinted: [NSRange] = [], chips: [PlainTextChipSpan] = []) {
    self.references = Self.normalizeRanges(references)
    self.tinted = Self.normalizeRanges(tinted)
    self.chips = Self.normalizeChips(chips)
  }

  public var isEmpty: Bool {
    references.isEmpty && tinted.isEmpty && chips.isEmpty
  }

  public var hasChips: Bool {
    !chips.isEmpty
  }

  private static func normalizeRanges(_ ranges: [NSRange]) -> [NSRange] {
    let valid = ranges.filter { $0.location >= 0 && $0.length > 0 }
    guard valid.count > 1 else { return valid }
    let sorted = valid.sorted { lhs, rhs in
      lhs.location != rhs.location ? lhs.location < rhs.location : lhs.length < rhs.length
    }
    var unique: [NSRange] = []
    unique.reserveCapacity(sorted.count)
    for range in sorted where unique.last != range {
      unique.append(range)
    }
    return unique
  }

  private static func normalizeChips(_ chips: [PlainTextChipSpan]) -> [PlainTextChipSpan] {
    let valid = chips.filter { $0.range.location >= 0 && $0.range.length > 0 }
    guard valid.count > 1 else { return valid }
    let sorted = valid.sorted { lhs, rhs in
      if lhs.range.location != rhs.range.location { return lhs.range.location < rhs.range.location }
      if lhs.range.length != rhs.range.length { return lhs.range.length < rhs.range.length }
      return lhs.token < rhs.token
    }
    var unique: [PlainTextChipSpan] = []
    unique.reserveCapacity(sorted.count)
    for chip in sorted where unique.last != chip {
      unique.append(chip)
    }
    return unique
  }
}

/// Minimal `NSTextStorage` edit operation required to reconcile applied and desired inline styles.
public enum PlainTextStyleUpdate: Equatable, Sendable {
  /// No storage edit is needed; typing attributes already cover newly typed plain text.
  case none
  /// Rewrite base attributes across the whole document and apply all desired styled spans.
  case fullRewrite(PlainTextStyledSpans)
  /// Reset only `resetRanges` back to base attributes and apply only `apply` spans.
  case incremental(resetRanges: [NSRange], apply: PlainTextStyledSpans)
}

/// Pure planner that computes whole-word token ranges and minimal text storage style updates.
///
/// Avoiding whole-document `NSTextStorage` rewrites on every keystroke prevents TextKit 2 from
/// invalidating all layout fragments and resetting `contentOffset` upward during long-text or
/// IME typing.
public enum PlainTextStylePlanner {
  /// Opening brackets allowed immediately before a whole-word token or URL without becoming part
  /// of the token itself.
  public static let leadingBoundaryPunctuation = "([（《【"
  /// Sentence-ending punctuation allowed immediately after a whole-word token or URL without
  /// becoming part of the token itself.
  public static let trailingSentencePunctuation = ".,;:!?)，。；：！？）》】"

  /// Maximum number of inline link chips extracted from a single composer draft so pasting a large
  /// log with hundreds of URLs never stalls TextKit 2 styling.
  public static let maxLinkChips = 64
  /// Maximum UTF-16 length of a single link chip token; longer unbroken blobs remain plain text.
  public static let maxLinkChipLength = 2048

  /// Extracts web addresses from `text`, stripping surrounding brackets and unbalanced trailing
  /// sentence punctuation so punctuation adjacent to a pasted link stays plain text outside the chip.
  public static func links(in text: String) -> [String] {
    linkSpans(in: text, maxLinks: maxLinkChips, maxTokenLength: maxLinkChipLength).map(\.token)
  }

  /// Extracts web addresses along with their exact UTF-16 ranges in a single O(N) scan so callers
  /// do not need to rescan the full document for each extracted link.
  public static func linkSpans(
    in text: String,
    maxLinks: Int = maxLinkChips,
    maxTokenLength: Int = maxLinkChipLength
  ) -> [(range: NSRange, token: String)] {
    guard text.contains("://"), maxLinks > 0 else { return [] }
    let utf16 = text.utf16
    var results: [(range: NSRange, token: String)] = []
    var cursor = text.startIndex
    var utf16Offset = 0
    let end = text.endIndex

    while cursor < end {
      while cursor < end, isLinkBoundary(text[cursor]) {
        utf16Offset += text[cursor].utf16.count
        cursor = text.index(after: cursor)
      }
      guard cursor < end else { break }

      let rawStart = cursor
      let rawStartUTF16 = utf16Offset
      while cursor < end, !isLinkBoundary(text[cursor]) {
        utf16Offset += text[cursor].utf16.count
        cursor = text.index(after: cursor)
      }
      let rawEnd = cursor

      // Trim leading opening brackets in O(K) while tracking exact UTF-16 start offset.
      var lead = rawStart
      var leadUTF16 = rawStartUTF16
      while lead < rawEnd, leadingBoundaryPunctuation.contains(text[lead]) {
        leadUTF16 += text[lead].utf16.count
        lead = text.index(after: lead)
      }
      guard lead < rawEnd else { continue }

      let slice = text[lead..<rawEnd]
      guard slice.hasPrefix("https://") || slice.hasPrefix("http://") else { continue }

      let trimmedEnd = trimmedTrailingEnd(in: text, range: lead..<rawEnd)
      let candidate = text[lead..<trimmedEnd]
      guard candidate.count > 10 else { continue }

      let tokenUTF16Len = utf16.distance(from: lead, to: trimmedEnd)
      guard tokenUTF16Len > 0, tokenUTF16Len <= maxTokenLength else { continue }

      results.append((NSRange(location: leadUTF16, length: tokenUTF16Len), String(candidate)))
      if results.count >= maxLinks { break }
    }
    return results
  }

  private static func isLinkBoundary(_ ch: Character) -> Bool {
    if ch.isWhitespace || ch.isNewline { return true }
    switch ch {
    case "，", "。", "；", "：", "！", "？", "（", "）", "《", "》", "【", "】": return true
    default: return false
    }
  }

  /// Strips unbalanced trailing sentence punctuation in strictly O(N) time by pre-counting bracket
  /// pairs once per candidate token instead of recounting on every removed character.
  private static func trimmedTrailingEnd(in text: String, range: Range<String.Index>) -> String.Index {
    var end = range.upperBound
    guard end > range.lowerBound else { return end }
    // Fast check: if the last character is not trailing sentence punctuation, skip bracket counts.
    let lastIdx = text.index(before: end)
    guard trailingSentencePunctuation.contains(text[lastIdx]) else { return end }

    var parenOpen = 0
    var parenClose = 0
    var fullParenOpen = 0
    var fullParenClose = 0
    var guillemetOpen = 0
    var guillemetClose = 0
    var lenticularOpen = 0
    var lenticularClose = 0
    for ch in text[range] {
      switch ch {
      case "(": parenOpen += 1
      case ")": parenClose += 1
      case "（": fullParenOpen += 1
      case "）": fullParenClose += 1
      case "《": guillemetOpen += 1
      case "》": guillemetClose += 1
      case "【": lenticularOpen += 1
      case "】": lenticularClose += 1
      default: break
      }
    }

    while end > range.lowerBound {
      let prev = text.index(before: end)
      let ch = text[prev]
      guard trailingSentencePunctuation.contains(ch) else { break }
      switch ch {
      case ")":
        if parenClose <= parenOpen { return end }
        parenClose -= 1
      case "）":
        if fullParenClose <= fullParenOpen { return end }
        fullParenClose -= 1
      case "》":
        if guillemetClose <= guillemetOpen { return end }
        guillemetClose -= 1
      case "】":
        if lenticularClose <= lenticularOpen { return end }
        lenticularClose -= 1
      default:
        break
      }
      end = prev
    }
    return end
  }

  /// Finds each word where it stands as a whole word in `text`: after the start, whitespace, or
  /// opening bracket, and before the end, whitespace, or trailing sentence punctuation.
  public static func wholeWordRanges(of words: [String], in text: String) -> [NSRange] {
    let string = text as NSString
    guard string.length > 0 else { return [] }
    var found: [NSRange] = []
    for word in Set(words) where !word.isEmpty {
      var from = 0
      while from < string.length {
        let range = string.range(of: word, range: NSRange(location: from, length: string.length - from))
        guard range.location != NSNotFound else { break }
        from = range.location + range.length
        let before =
          range.location == 0 ? " " : string.substring(with: NSRange(location: range.location - 1, length: 1))
        let after = from >= string.length ? " " : string.substring(with: NSRange(location: from, length: 1))
        if (before.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
          || leadingBoundaryPunctuation.contains(before))
          && (after.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
            || trailingSentencePunctuation.contains(after))
        {
          found.append(range)
        }
      }
    }
    found.sort { lhs, rhs in
      lhs.location != rhs.location ? lhs.location < rhs.location : lhs.length < rhs.length
    }
    return found
  }

  /// Computes the desired styled spans for `text` using single-pass link span extraction so large
  /// pastes containing many URLs stay strictly O(N) instead of O(K * N).
  public static func desiredSpans(
    in text: String,
    references: [String],
    chips: [String],
    includeLinks: Bool,
    chipTitles: [String: String],
    tinted: NSRange?
  ) -> PlainTextStyledSpans {
    let nsText = text as NSString
    let length = nsText.length
    guard length > 0 else { return .empty }

    let refRanges = references.isEmpty ? [] : wholeWordRanges(of: references, in: text)

    let tintedRanges: [NSRange]
    if let tinted, tinted.location >= 0, tinted.length > 0, NSMaxRange(tinted) <= length {
      tintedRanges = [tinted]
    } else {
      tintedRanges = []
    }

    var chipSpans: [PlainTextChipSpan] = []
    if !chips.isEmpty {
      for range in wholeWordRanges(of: chips, in: text) {
        let token = nsText.substring(with: range)
        chipSpans.append(PlainTextChipSpan(range: range, token: token, title: chipTitles[token]))
      }
    }
    if includeLinks && text.contains("://") {
      for span in linkSpans(in: text) {
        chipSpans.append(PlainTextChipSpan(range: span.range, token: span.token, title: chipTitles[span.token]))
      }
    }

    return PlainTextStyledSpans(references: refRanges, tinted: tintedRanges, chips: chipSpans)
  }

  /// Computes the desired styled spans for `text` given reference words, chip words/links,
  /// optional resolved chip titles, and an optional live tinted range.
  public static func desiredSpans(
    in text: String,
    references: [String],
    chips: [String],
    links: [String],
    chipTitles: [String: String],
    tinted: NSRange?
  ) -> PlainTextStyledSpans {
    let nsText = text as NSString
    let length = nsText.length
    guard length > 0 else { return .empty }

    let refRanges = references.isEmpty ? [] : wholeWordRanges(of: references, in: text)

    let tintedRanges: [NSRange]
    if let tinted, tinted.location >= 0, tinted.length > 0, NSMaxRange(tinted) <= length {
      tintedRanges = [tinted]
    } else {
      tintedRanges = []
    }

    let chipSpans: [PlainTextChipSpan]
    if chips.isEmpty && links.isEmpty {
      chipSpans = []
    } else {
      let chipRanges = wholeWordRanges(of: chips + links, in: text)
      chipSpans = chipRanges.map { range in
        let token = nsText.substring(with: range)
        return PlainTextChipSpan(range: range, token: token, title: chipTitles[token])
      }
    }

    return PlainTextStyledSpans(references: refRanges, tinted: tintedRanges, chips: chipSpans)
  }

  /// Plans the smallest storage mutation needed to move from `actualSpans` to `desiredSpans`.
  public static func planUpdate(
    previousBase: PlainTextBaseStyle?,
    nextBase: PlainTextBaseStyle,
    actualSpans: PlainTextStyledSpans,
    desiredSpans: PlainTextStyledSpans,
    textLength: Int,
    forceFullRewrite: Bool
  ) -> PlainTextStyleUpdate {
    guard textLength > 0 else { return .none }

    if forceFullRewrite || previousBase == nil || previousBase != nextBase {
      return .fullRewrite(desiredSpans)
    }

    if actualSpans == desiredSpans {
      return .none
    }

    let documentRange = NSRange(location: 0, length: textLength)
    let actualRefs = Set(actualSpans.references.compactMap { clamped($0, to: documentRange) })
    let desiredRefs = Set(desiredSpans.references.compactMap { clamped($0, to: documentRange) })

    let actualTinted = Set(actualSpans.tinted.compactMap { clamped($0, to: documentRange) })
    let desiredTinted = Set(desiredSpans.tinted.compactMap { clamped($0, to: documentRange) })

    let actualChips = Set(actualSpans.chips.compactMap { clampedChip($0, to: documentRange) })
    let desiredChips = Set(desiredSpans.chips.compactMap { clampedChip($0, to: documentRange) })

    var dirtyRanges: [NSRange] = []
    for range in actualRefs.symmetricDifference(desiredRefs) {
      dirtyRanges.append(range)
    }
    for range in actualTinted.symmetricDifference(desiredTinted) {
      dirtyRanges.append(range)
    }
    for chip in actualChips.symmetricDifference(desiredChips) {
      dirtyRanges.append(chip.range)
    }

    let resetRanges = mergeRanges(dirtyRanges)
    guard !resetRanges.isEmpty else { return .none }

    // Re-apply every desired span that overlaps any reset range so overlapping layers keep
    // their precedence (references -> tinted -> chips) without touching unrelated text.
    let refsToApply = filterIntersecting(desiredSpans.references, withSortedDisjoint: resetRanges) { $0 }
    let tintedToApply = filterIntersecting(desiredSpans.tinted, withSortedDisjoint: resetRanges) { $0 }
    let chipsToApply = filterIntersecting(desiredSpans.chips, withSortedDisjoint: resetRanges) { $0.range }

    return .incremental(
      resetRanges: resetRanges,
      apply: PlainTextStyledSpans(references: refsToApply, tinted: tintedToApply, chips: chipsToApply)
    )
  }

  /// Two-pointer O(N + M) filter keeping elements from sorted `items` whose range overlaps any
  /// range in sorted, disjoint `targets`.
  private static func filterIntersecting<T>(
    _ items: [T], withSortedDisjoint targets: [NSRange], rangeOf: (T) -> NSRange
  ) -> [T] {
    guard !items.isEmpty, !targets.isEmpty else { return [] }
    var out: [T] = []
    var j = 0
    for item in items {
      let range = rangeOf(item)
      let end = NSMaxRange(range)
      while j < targets.count, NSMaxRange(targets[j]) <= range.location {
        j += 1
      }
      if j < targets.count, targets[j].location < end {
        out.append(item)
      }
    }
    return out
  }

  /// Merges overlapping or adjacent UTF-16 ranges into sorted disjoint ranges.
  public static func mergeRanges(_ ranges: [NSRange]) -> [NSRange] {
    let valid = ranges.filter { $0.location >= 0 && $0.length > 0 }
    guard !valid.isEmpty else { return [] }
    let sorted = valid.sorted { lhs, rhs in
      lhs.location != rhs.location ? lhs.location < rhs.location : lhs.length < rhs.length
    }
    var merged: [NSRange] = [sorted[0]]
    for range in sorted.dropFirst() {
      let last = merged[merged.count - 1]
      if range.location <= NSMaxRange(last) {
        let newEnd = max(NSMaxRange(last), NSMaxRange(range))
        merged[merged.count - 1] = NSRange(location: last.location, length: newEnd - last.location)
      } else {
        merged.append(range)
      }
    }
    return merged
  }

  private static func clamped(_ range: NSRange, to bounds: NSRange) -> NSRange? {
    let clipped = NSIntersectionRange(range, bounds)
    return clipped.length > 0 ? clipped : nil
  }

  private static func clampedChip(_ chip: PlainTextChipSpan, to bounds: NSRange) -> PlainTextChipSpan? {
    guard let clipped = clamped(chip.range, to: bounds) else { return nil }
    return PlainTextChipSpan(range: clipped, token: chip.token, title: chip.title)
  }
}

/// Result of computing whether a scrollable text view should adjust `contentOffset.y` to keep
/// the caret or active IME composition visible.
public struct PlainTextCaretScrollResult: Equatable, Sendable {
  /// New `contentOffset.y` to apply, or `nil` when the caret is already visible.
  public var targetOffsetY: Double?
  /// True when the caret extends past `contentSize.height` (e.g. a newly inserted trailing
  /// newline whose TextKit 2 layout height has not propagated into `contentSize` yet).
  public var needsDeferredPass: Bool

  public init(targetOffsetY: Double?, needsDeferredPass: Bool) {
    self.targetOffsetY = targetOffsetY
    self.needsDeferredPass = needsDeferredPass
  }
}

/// Pure scroll and sizing helpers for `PlainTextEditor`.
public enum PlainTextScrollMath {
  /// Computes the target `contentOffset.y` needed to keep the caret rectangle inside the visible
  /// viewport without disturbing `contentOffset` when the caret is already comfortably visible.
  public static func caretScroll(
    caretMinY: Double,
    caretMaxY: Double,
    currentOffsetY: Double,
    viewportHeight: Double,
    contentHeight: Double,
    topInset: Double,
    textTopInset: Double,
    textBottomInset: Double,
    margin: Double = 2
  ) -> PlainTextCaretScrollResult {
    guard viewportHeight > 0 else {
      return PlainTextCaretScrollResult(targetOffsetY: nil, needsDeferredPass: false)
    }

    let minOffsetY = -topInset
    let caretBottom = caretMaxY + textBottomInset
    let effectiveContentHeight = max(contentHeight, caretBottom)
    let needsDeferredPass = caretBottom > contentHeight + 0.5

    // When all content fits inside the viewport, reset any stale non-zero scroll offset left over
    // from deleting text back below the maximum line count.
    if effectiveContentHeight <= viewportHeight + 0.5 {
      let reset = abs(currentOffsetY - minOffsetY) > 0.5 ? minOffsetY : nil
      return PlainTextCaretScrollResult(targetOffsetY: reset, needsDeferredPass: false)
    }

    let maxOffsetY = max(minOffsetY, contentHeight - viewportHeight - topInset)
    let visibleMinY = currentOffsetY + topInset
    let visibleMaxY = visibleMinY + viewportHeight

    let desiredY: Double?
    if caretBottom > visibleMaxY - margin {
      desiredY = caretBottom + margin - viewportHeight - topInset
    } else if caretMinY - textTopInset < visibleMinY + margin {
      desiredY = caretMinY - textTopInset - margin - topInset
    } else {
      desiredY = nil
    }

    guard let desiredY else {
      return PlainTextCaretScrollResult(targetOffsetY: nil, needsDeferredPass: needsDeferredPass)
    }

    let clampedY = min(max(desiredY, minOffsetY), maxOffsetY)
    let targetOffsetY = abs(clampedY - currentOffsetY) > 0.5 ? clampedY : nil
    return PlainTextCaretScrollResult(targetOffsetY: targetOffsetY, needsDeferredPass: needsDeferredPass)
  }

  /// Returns `true` when a text view already clamped at its maximum height (`lines.upperBound`)
  /// can safely reuse that maximum height without invoking live `UITextView.sizeThatFits(_:)`.
  public static func canReuseMaxHeight(
    cachedWidth: Double,
    proposedWidth: Double,
    cachedLines: ClosedRange<Int>,
    lines: ClosedRange<Int>,
    cachedFontSize: Double,
    fontSize: Double,
    cachedHasChipLineSpacing: Bool,
    hasChipLineSpacing: Bool,
    cachedClampedAtMax: Bool,
    cachedTextLength: Int,
    currentTextLength: Int,
    cachedChipCount: Int,
    currentChipCount: Int,
    isComposing: Bool,
    hadDeletionSinceCache: Bool
  ) -> Bool {
    guard cachedClampedAtMax,
      cachedWidth == proposedWidth,
      cachedLines == lines,
      cachedFontSize == fontSize,
      cachedHasChipLineSpacing == hasChipLineSpacing
    else {
      return false
    }

    // Never trigger a live `sizeThatFits` re-measurement during active IME composition once the
    // field is already at its maximum height.
    if isComposing {
      return true
    }

    return !hadDeletionSinceCache && currentTextLength >= cachedTextLength && currentChipCount <= cachedChipCount
  }
}

/// Action required when synchronizing a `UITextView` with its SwiftUI text binding during an update.
public enum PlainTextSyncAction: Equatable, Sendable {
  /// Leave the text view untouched because it already matches or owns an active IME edit.
  case none
  /// Replace the text view content directly when no IME composition is active.
  case replace(String)
  /// End active IME composition (`unmarkText()`) and replace the text view content because the
  /// binding changed externally (for example, cleared on Send while marked text is unconfirmed).
  case unmarkAndReplace(String)
}

/// Tracks the last text synchronized between `UITextView` and its SwiftUI binding so external
/// clears or replacements can break out of an active IME `markedTextRange` without disturbing
/// normal in-progress Chinese/Japanese IME composition.
public struct PlainTextSyncState: Equatable, Sendable {
  public private(set) var lastSyncedText: String

  public init(initialText: String = "") {
    self.lastSyncedText = initialText
  }

  /// Records a text edit originating from `UITextView` (including IME composition updates).
  public mutating func noteViewTextChanged(_ text: String) {
    lastSyncedText = text
  }

  /// Reconciles `viewText` against `bindingText` during `updateUIView`.
  public mutating func reconcile(
    viewText: String,
    bindingText: String,
    isComposing: Bool
  ) -> PlainTextSyncAction {
    if viewText == bindingText {
      if isComposing && bindingText != lastSyncedText {
        lastSyncedText = bindingText
        return .unmarkAndReplace(bindingText)
      }
      lastSyncedText = bindingText
      return .none
    }

    if !isComposing {
      lastSyncedText = bindingText
      return .replace(bindingText)
    }

    if bindingText != lastSyncedText {
      lastSyncedText = bindingText
      return .unmarkAndReplace(bindingText)
    }

    return .none
  }
}
