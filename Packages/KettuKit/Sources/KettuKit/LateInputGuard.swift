import Foundation

/// Tells a keyboard's late copy of a message from typing, right after the message was taken out of
/// its box.
///
/// Emptying a text view ends its marked text, not the keyboard's own work: one that still settles
/// what was dictated writes its result, tidied up or cut short, with an ordinary insertion a moment
/// later, or as it goes away with the app. That copy is known by what it says, by coming soon, and
/// by coming faster than anyone types. Anything else is the user's, and ends the watch.
public struct LateInputGuard: Equatable, Sendable {
  /// How long after the box was emptied, or the keyboard came or went, a copy may still come.
  static let window: TimeInterval = 3
  /// How soon after a copy the rest of it follows, which is dropped however short it is.
  static let tail: TimeInterval = 0.5
  /// The fewest letters that are told by likeness; a shorter message has to come back whole.
  static let fewest = 8
  /// Letters per edit nobody reaches by typing.
  static let pace = 3
  /// What is compared at most, so a long message costs no frame.
  private static let longestTaken = 4000
  private static let longestCopy = 400

  private struct Watch: Equatable, Sendable {
    let taken: [Unicode.Scalar]
    var until: TimeInterval
    var edits = 0
    var droppedAt: TimeInterval?
  }

  private var watch: Watch?

  public init() {}

  /// The box was emptied from outside, as Send does, while it held `text`.
  public mutating func emptied(of text: String, at now: TimeInterval) {
    let taken = Self.letters(text)
    watch = taken.isEmpty ? nil : Watch(taken: Array(taken.prefix(Self.longestTaken)), until: now + Self.window)
  }

  /// The box is filled from outside or pasted into, so what comes next is no late copy.
  public mutating func stop() { watch = nil }

  /// The app leaves the front, where a keyboard hands over what it has whenever it gets to it.
  public mutating func hold() { watch?.until = .infinity }

  /// The keyboard goes, or the app is back in front, with the box as it was left.
  public mutating func renew(at now: TimeInterval) { watch?.until = now + Self.window }

  /// Whether an edit that left the box with `text` was the keyboard's late copy, to empty again.
  public mutating func drops(_ text: String, at now: TimeInterval) -> Bool {
    guard var watch, !text.isEmpty else { return false }
    guard now <= watch.until else {
      self.watch = nil
      return false
    }
    let copy = Self.letters(text)
    let follows = watch.droppedAt.map { now - $0 <= Self.tail } ?? false
    guard copy.isEmpty ? follows : Self.repeats(copy, watch.taken) else {
      self.watch = nil
      return false
    }
    watch.edits += 1
    let whole = watch.edits == 1 && copy.count > 1 && copy == watch.taken
    let fast = copy.count >= Self.fewest && copy.count >= Self.pace * watch.edits
    let drops = follows || whole || fast
    if drops {
      watch.edits = 0
      watch.droppedAt = now
      watch.until = max(watch.until, now + Self.window)
    }
    self.watch = watch
    return drops
  }

  /// The letters and digits, without case, spaces and punctuation, which a keyboard changes freely.
  private static func letters(_ text: String) -> [Unicode.Scalar] {
    text.lowercased().unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil }
  }

  /// Whether `copy` is a stretch of `taken` with at most a quarter of it changed. One with more in
  /// it than was taken holds something new, which is never a copy.
  private static func repeats(_ copy: [Unicode.Scalar], _ taken: [Unicode.Scalar]) -> Bool {
    guard copy.count <= taken.count + max(1, taken.count / 10) else { return false }
    let copy = copy.prefix(longestCopy)
    let allowed = copy.count / 4
    // The fewest changes that turn the copy so far into a stretch of `taken` ending at each place.
    var row = [Int](repeating: 0, count: taken.count + 1)
    for (index, letter) in copy.enumerated() {
      var diagonal = row[0]
      row[0] = index + 1
      var best = row[0]
      for place in 1..<row.count {
        let above = row[place]
        row[place] = min(diagonal + (letter == taken[place - 1] ? 0 : 1), above + 1, row[place - 1] + 1)
        diagonal = above
        best = min(best, row[place])
      }
      if best > allowed { return false }
    }
    return true
  }
}
