import Foundation

/// A relay a host's owner runs on a server of their own, in place of the Kettu relay, as the
/// hosts' `own-relay.ts` reads it. The host signs in to it with the relay's access key; devices
/// connect with no token. A device only passes the key on to the host, over the channel.
public enum OwnRelay {
  /// What the link a relay prints holds, `https://<relay>#key=<key>`, with `&pin=<pin>` when the
  /// relay is at an address.
  public struct Link: Hashable, Sendable {
    public var url: String
    /// Nil for an address given without the link's key.
    public var key: String?
    public var pin: String?

    public init(url: String, key: String? = nil, pin: String? = nil) {
      self.url = url
      self.key = key
      self.pin = pin
    }
  }

  /// Why an address cannot be the owner's relay.
  public enum AddressProblem: String, Hashable, Sendable {
    /// Not an http or https origin.
    case address
    /// Under Kettu's own domains: that is the Kettu relay, the other choice.
    case kettu
    /// Plain http to a relay not on the host itself, which would send the key in the clear.
    case http
  }

  /// Why a self-hosted relay link could not be parsed.
  public enum ParseError: Error, Hashable, Sendable {
    /// Not an http or https origin, or contains userinfo, query, or a non-root path.
    case invalidAddress
    /// The `#key=...` fragment value is malformed or fails access-key validation.
    case invalidKey
    /// The `#pin=...` fragment value is malformed or not a 32-byte base64url SPKI pin.
    case invalidPin
  }

  /// Kettu's own domains, which only the Kettu relay is under.
  static let kettuDomains = ["kettu.sh", "kettu.page"]

  /// Removes leading, trailing, and embedded whitespace and newlines (such as terminal line wraps)
  /// from a pasted access key without altering printable key characters.
  public static func sanitizeAccessKey(_ value: String) -> String {
    removingWhitespacesAndNewlines(value)
  }

  /// Whether `value` is an access key as the hosts take one: printable ASCII without spaces.
  public static func isAccessKey(_ value: String) -> Bool {
    (16...512).contains(value.utf8.count) && value.utf8.allSatisfy { (0x21...0x7e).contains($0) }
  }

  /// The relay's origin, key and pin from the link it printed or from an address alone; nil when
  /// the text is neither, as the hosts' `parseRelayLink` reads it.
  public static func parse(_ text: String) -> Link? {
    try? parseLink(text).get()
  }

  /// Parses a self-hosted relay link or bare origin, stripping terminal line wraps and embedded
  /// whitespace in the fragment while never throwing Objective-C URLComponents exceptions on
  /// malformed input.
  public static func parseLink(_ text: String) -> Result<Link, ParseError> {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return .failure(.invalidAddress) }
    let hash = trimmed.firstIndex(of: "#")
    let rawAddress = hash.map { String(trimmed[..<$0]) } ?? trimmed
    let address = stripLineWraps(rawAddress)
    guard let parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(),
      scheme == "https" || scheme == "http", parts.user == nil, parts.password == nil, parts.query == nil,
      parts.path.isEmpty || parts.path == "/", let url = Relay.origin(of: address)
    else { return .failure(.invalidAddress) }
    guard let hash else { return .success(Link(url: url)) }

    let fragment = removingWhitespacesAndNewlines(String(trimmed[trimmed.index(after: hash)...]))
    guard !fragment.isEmpty else { return .success(Link(url: url)) }

    var key: String?
    var hasKey = false
    var pin: String?
    var hasPin = false
    // Parse query-style fragment parameters in pure Swift instead of `URLComponents.percentEncodedQuery`,
    // which throws an uncatchable Objective-C `NSInvalidArgumentException` on invalid characters.
    for pair in fragment.split(separator: "&", omittingEmptySubsequences: true) {
      let rawName: Substring
      let rawValue: Substring?
      if let eq = pair.firstIndex(of: "=") {
        rawName = pair[..<eq]
        rawValue = pair[pair.index(after: eq)...]
      } else {
        rawName = pair
        rawValue = nil
      }
      guard let name = String(rawName).removingPercentEncoding else { return .failure(.invalidAddress) }
      let decodedValue: String?
      if let rawValue {
        guard let decoded = String(rawValue).removingPercentEncoding else {
          switch name {
          case "key": return .failure(.invalidKey)
          case "pin": return .failure(.invalidPin)
          default: return .failure(.invalidAddress)
          }
        }
        decodedValue = decoded
      } else {
        decodedValue = nil
      }
      if name == "key", !hasKey {
        hasKey = true
        key = decodedValue
      } else if name == "pin", !hasPin {
        hasPin = true
        pin = decodedValue
      }
    }
    if let key, !isAccessKey(key) { return .failure(.invalidKey) }
    if let pin, !HostRelay.isPin(pin) { return .failure(.invalidPin) }
    return .success(Link(url: url, key: key, pin: pin))
  }

  /// Joins lines split by terminal wrapping while preserving intra-line spaces so accidental
  /// trailing prose after an address is still rejected.
  private static func stripLineWraps(_ value: String) -> String {
    value
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .joined()
  }

  private static func removingWhitespacesAndNewlines(_ value: String) -> String {
    String(
      String.UnicodeScalarView(
        value.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }))
  }

  /// Why `url` cannot be the owner's relay, or nil when it can; the host checks it again.
  public static func problem(_ url: String) -> AddressProblem? {
    guard let origin = Relay.origin(of: url), origin == url,
      let host = URLComponents(string: origin)?.host?.lowercased()
    else { return .address }
    let name = host.hasSuffix(".") ? String(host.dropLast()) : host
    if kettuDomains.contains(where: { name == $0 || name.hasSuffix("." + $0) }) { return .kettu }
    if origin.hasPrefix("http:") && !isLoopback(host) { return .http }
    return nil
  }

  /// Whether a host name is this computer itself, where plain http may be used.
  static func isLoopback(_ host: String) -> Bool {
    let name = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    if name == "localhost" || name.hasSuffix(".localhost") || name == "::1" { return true }
    let parts = name.split(separator: ".", omittingEmptySubsequences: false)
    return parts.count == 4 && parts.first == "127" && parts.allSatisfy { UInt8($0) != nil }
  }

  /// The name an owner's relay goes by on screen: the host of its origin, with its port.
  public static func name(_ origin: String) -> String {
    guard let parts = URLComponents(string: origin), let host = parts.host else { return origin }
    return parts.port.map { "\(host):\($0)" } ?? host
  }
}
