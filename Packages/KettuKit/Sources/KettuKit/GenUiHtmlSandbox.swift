import Foundation

/// Policy, document assembly, and native bridge gating for HTML GenUI cards.
public enum GenUiHtmlSandbox {
  public static let scheme = "kettu-genui"

  public static let strictCSP =
    "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
    + "img-src data: blob:; font-src data:; connect-src 'none'; form-action 'none'; base-uri 'none'"

  public static let responseHeaders: [String: String] = [
    "Content-Security-Policy": strictCSP,
    "Referrer-Policy": "no-referrer",
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
    "Cross-Origin-Resource-Policy": "same-origin",
  ]

  public enum BridgeAction: String, Hashable, Sendable {
    case resize
    case setState
    case submit
    case dismiss
  }

  /// Encodes a `WKContentRuleList` blocking all requests except the card's own scheme and inline
  /// local URLs (`data:`, `blob:`, `about:`).
  public static func contentRuleListJSON() -> String {
    let allowed = ["^\(scheme):", "^data:", "^blob:", "^about:"]
    let rules: [[String: Any]] =
      [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]]
      + allowed.map { ["trigger": ["url-filter": $0], "action": ["type": "ignore-previous-rules"]] }
    guard let data = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys]),
      let json = String(data: data, encoding: .utf8)
    else { return "[]" }
    return json
  }

  /// Assembles an HTML card document so `headMarkup` always precedes document content:
  /// full documents insert right after any leading doctype via `Artifacts.withLeadingHeadStart`,
  /// while fragments wrap in a minimal document with `headMarkup` first in `<head>`.
  public static func assembleDocument(html: String, headMarkup: String, isDark: Bool) -> String {
    if html.range(of: "<html", options: .caseInsensitive) != nil {
      return Artifacts.withLeadingHeadStart(html, headMarkup)
    }
    return """
      <!doctype html>
      <html data-theme="\(isDark ? "dark" : "light")">
      <head>\(headMarkup)</head>
      <body>\(html)</body>
      </html>
      """
  }

  /// Whether a native bridge message should be handled for the card's current state.
  /// Only main-frame messages are accepted; `resize` remains allowed while read-only or settled,
  /// whereas `setState`, `submit`, and `dismiss` require an active writable card.
  public static func allowsBridgeMessage(
    type: String, readOnly: Bool, isSettled: Bool, isMainFrame: Bool
  ) -> Bool {
    guard isMainFrame, let action = BridgeAction(rawValue: type) else { return false }
    switch action {
    case .resize:
      return true
    case .setState, .submit, .dismiss:
      return !readOnly && !isSettled
    }
  }
}
