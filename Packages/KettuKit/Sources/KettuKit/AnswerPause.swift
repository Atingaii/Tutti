import Foundation

/// Holds a request's answers back for a moment when they have only just come up: a tap or a key meant
/// for what stood there, or the second tap on what opened them, must not answer.
///
/// They work at once only from one request to the next, when the user turned to it or answered the
/// one before it here. Everything else waits: a page or a drawer that opens, a request that takes the
/// composer's place, and one shown because the one before it was handled elsewhere.
///
/// A page holds the answers while `holds` says so, waits `wait` and then calls `settle`. What was
/// tapped meanwhile is gone.
public struct AnswerPause: Equatable, Sendable {
  public static let length: Duration = .milliseconds(600)
  /// After a message was being written, counted from when the keyboard is away.
  public static let writingLength: Duration = .seconds(1)
  /// How long the answers, or the keyboard, take to slide to their place.
  public static let slide: Duration = .milliseconds(250)

  /// What the user last had time to look at.
  private enum Before: Equatable {
    /// The page has just opened, or shows no requests as a rule.
    case unknown
    /// The page stood without a request, with something else to tap or write in.
    case nothing
    case request(String)
  }

  private var before = Before.unknown
  /// Another one has come up since, whose answers waited: having answered the settled one here says
  /// nothing about what comes after that.
  private var passed = false

  public init() {}

  /// The request the user last had time to look at, or nil when none was shown.
  public var settled: String? {
    if case .request(let id) = before { id } else { nil }
  }

  /// Nothing was shown before on this page, so what comes up is what the user opened it for.
  public var isOpening: Bool { before == .unknown }

  /// Whether the answers of the request shown wait. `chosen` is the one the user last turned to, and
  /// `answeredHere` whether the settled one went because it was answered on this page.
  public func holds(_ shown: String?, chosen: String? = nil, answeredHere: (String) -> Bool = { _ in false }) -> Bool {
    guard let shown else { return false }
    guard case .request(let settled) = before else { return true }
    return shown != settled && shown != chosen && (passed || !answeredHere(settled))
  }

  /// Whether requests on cards under one another, from the top, still stand where the user looked at
  /// them: those that went were answered here, and what came is under the others.
  public static func stands(_ old: [String], _ now: [String], answeredHere: (String) -> Bool) -> Bool {
    let kept = old.filter(now.contains)
    return !kept.isEmpty && now.starts(with: kept) && old.allSatisfy { now.contains($0) || answeredHere($0) }
  }

  /// How long the answers wait, `writing` when a message was being written as the request came. The
  /// page first waits for the keyboard to start going away then.
  public func wait(writing: Bool) -> Duration {
    if case .request = before { return Self.length }
    return Self.slide + (writing ? Self.writingLength : Self.length)
  }

  /// The user has had time to see that this one is shown, or turned to it.
  public mutating func settle(_ shown: String?) { set(shown.map { .request($0) } ?? .unknown) }

  /// One came up whose answers wait.
  public mutating func pass() { passed = true }

  /// The page stands without a request, so the next one takes the place of something in use.
  public mutating func standEmpty() { set(.nothing) }

  /// The user left the page, or it is another one now.
  public mutating func leave() { set(.unknown) }

  private mutating func set(_ before: Before) {
    self.before = before
    passed = false
  }
}

/// The requests answered on this device a moment ago. One counts for a short time only, since an
/// answer can fail, and the request may then be handled elsewhere much later.
public struct OwnAnswers: Equatable, Sendable {
  static let window: TimeInterval = 5
  private var times: [String: TimeInterval] = [:]

  public init() {}

  public mutating func note(_ id: String, at now: TimeInterval) {
    times = times.filter { now - $0.value <= Self.window }
    times[id] = now
  }

  /// The answer did not go.
  public mutating func forget(_ id: String) { times[id] = nil }

  public func has(_ id: String, at now: TimeInterval) -> Bool {
    times[id].map { now >= $0 && now - $0 <= Self.window } ?? false
  }
}
