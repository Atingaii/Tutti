import Foundation

/// A stop on an effort selector: either the agent's Default or a concrete level.
public struct EffortStop: Hashable, Sendable, Identifiable {
  public var value: String
  public var name: String
  public var isDefault: Bool

  public var id: String { value }

  public init(value: String, name: String, isDefault: Bool = false) {
    self.value = value
    self.name = name
    self.isDefault = isDefault
  }
}

/// The resolved effort stops and the stop value currently highlighted.
public struct EffortDial: Hashable, Sendable {
  public var stops: [EffortStop]
  public var shown: String?

  public init(stops: [EffortStop], shown: String?) {
    self.stops = stops
    self.shown = shown
  }
}

extension ConfigOption {
  /// Whether a choice stands for the agent's Default rather than a specific level.
  public static func isDefaultChoice(_ choice: Choice) -> Bool {
    choice.value.caseInsensitiveCompare("default") == .orderedSame
      || choice.name.range(of: #"\Adefault\b"#, options: [.regularExpression, .caseInsensitive]) != nil
  }

  /// Drops the option's heading when every level repeats it, as Pi's "Thinking: low" does.
  public static func withoutHeading(_ heading: String, levels: [Choice]) -> [Choice] {
    guard !heading.isEmpty, !levels.isEmpty else { return levels }
    let pattern = "\\A" + NSRegularExpression.escapedPattern(for: heading) + #"\s*:\s*"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
      return levels
    }

    var stripped: [Choice] = []
    stripped.reserveCapacity(levels.count)
    for level in levels {
      let range = NSRange(level.name.startIndex..., in: level.name)
      guard let match = regex.firstMatch(in: level.name, range: range),
        let matchRange = Range(match.range, in: level.name)
      else {
        return levels
      }
      let remainder = String(level.name[matchRange.upperBound...])
      guard !remainder.isEmpty else { return levels }
      var copy = level
      copy.name = remainder
      stripped.append(copy)
    }
    return stripped
  }

  /// The effort stops and the value shown as chosen for `selected`: the agent's Default first
  /// (with parenthetical qualifiers stripped), followed by the levels with any uniform heading
  /// prefix removed.
  public func effortDial(selected value: String?) -> EffortDial {
    let allChoices = choices ?? []
    let levels = Self.withoutHeading(name, levels: allChoices.filter { !Self.isDefaultChoice($0) })
      .map { EffortStop(value: $0.value, name: $0.name, isDefault: false) }
    let fallback = allChoices.first(where: Self.isDefaultChoice)

    let stops: [EffortStop]
    if let fallback {
      // Parenthetical qualifiers like "Default (High)" name the level the agent picks, which the stop does not claim.
      let simplified = fallback.name.replacingOccurrences(
        of: "\\s*[(\u{FF08}].*$",
        with: "",
        options: .regularExpression
      )
      let defaultStop = EffortStop(
        value: fallback.value,
        name: simplified.isEmpty ? fallback.name : simplified,
        isDefault: true
      )
      stops = [defaultStop] + levels
    } else {
      stops = levels
    }

    let shown: String?
    if let value, stops.contains(where: { $0.value == value }) {
      shown = value
    } else if let fallback {
      shown = fallback.value
    } else if !levels.isEmpty {
      shown = levels[(levels.count - 1) / 2].value
    } else {
      shown = nil
    }

    return EffortDial(stops: stops, shown: shown)
  }

  /// The effort stops and active stop value for this option's current value.
  public var effortDial: EffortDial {
    effortDial(selected: stringValue)
  }

  /// The ordered effort stops for this option, with Default first and redundant headings stripped.
  public var effortStops: [EffortStop] {
    effortDial.stops
  }

  /// The level label shown on compact chips and summaries for `value`: stripped of redundant
  /// heading prefixes, and nil when `value` resolves to the agent's Default.
  public func shownEffortName(for value: String?) -> String? {
    let dial = effortDial(selected: value)
    guard let shown = dial.shown,
      let stop = dial.stops.first(where: { $0.value == shown }),
      !stop.isDefault
    else { return nil }
    return stop.name
  }

  /// The level label shown on compact chips and summaries for this option's current value:
  /// stripped of redundant heading prefixes, and nil on the agent's Default.
  public var shownEffortName: String? {
    shownEffortName(for: stringValue)
  }

  /// Resolves the cleaned display label for an arbitrary `value` on this option, falling back to
  /// `value` itself when no choice matches. Returns `"Default"` when a Default stop is requested.
  public func effortDisplayName(for value: String) -> String {
    effortStops.first(where: { $0.value == value })?.name ?? value
  }
}
