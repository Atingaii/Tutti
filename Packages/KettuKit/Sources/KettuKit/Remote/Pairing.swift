import CryptoKit
import Foundation

/// A host's pairing code, as its QR code and its link carry it: the host's key, the secret the
/// IKpsk1 handshake proves, where the device may connect directly, from version 2 the host's id on
/// the relay and its relays, from version 3 the pin of a relay its owner runs at an address, from
/// version 4 both official relays and an owner-hosted relay endpoint with optional pin, and from
/// version 5 multi-relay combinations (multiple self-hosted relays, explicit cloud relay groups,
/// and priority routing policy). A code is valid for five minutes and one device; the host decides
/// that, not the device.
public struct PairingCode: Sendable, Hashable {
  /// The page a code's link opens; the code is all in its fragment.
  public static let page = "https://kettu.sh/pair"
  /// The version of a code without the relay.
  public static let directVersion = 1
  /// The version that adds the relay; the hosts write it only while they use a relay.
  public static let relayVersion = 2
  /// The version that adds the pin of the first relay's certificate; the hosts write it only for a
  /// relay their owner runs at an address.
  public static let pinnedVersion = 3
  /// Carries both official relay origins and one owner-hosted relay endpoint with an optional pin.
  public static let dualRelayVersion = 4
  /// The newest version this side reads, carrying a multi-relay combination (multiple self-hosted
  /// relays, explicit cloud relay groups, and host routing policy).
  public static let multiRelayVersion = 5
  /// Domain separation prefix for deriving the 6-digit link/QR pairing verification code.
  public static let verificationCodeContext = Data("kettu-link-pair-code/1".utf8)
  static let maxAddresses = 16
  static let maxRelays = 4
  static let maxOwnRelays = 4
  static let maxOrderSlots = 8

  private static let v5FlagPriority: UInt8 = 0x01
  private static let v5FlagOfficial: UInt8 = 0x02
  private static let v5FlagCommunity: UInt8 = 0x04
  private static let v5KnownFlagsMask: UInt8 = v5FlagPriority | v5FlagOfficial | v5FlagCommunity
  private static let v5SlotOfficial: UInt8 = 0x00
  private static let v5SlotCommunity: UInt8 = 0x01
  private static let v5SlotOwnBase: UInt8 = 0x10

  private static let keyBytes = 32
  private static let secretBytes = 32
  private static let headerBytes = 1 + keyBytes + secretBytes
  private static let relayIdBytes = 16
  private static let pinBytes = 32

  public let version: Int
  /// The host's X25519 public key, which the handshake is encrypted to.
  public let hostKey: Data
  /// The 32 bytes the handshake mixes in as its pre-shared key.
  public let secret: Data
  public let addresses: [DirectAddress]
  /// From version 2: the host's id on the relay and the relays it is signed in to, in order.
  public let relay: HostRelay?

  private static func pairingOwns(of relay: HostRelay) -> [OwnRelayEndpoint] {
    var out: [OwnRelayEndpoint] = []
    func add(_ entry: OwnRelayEndpoint?) {
      guard let entry, out.count < maxOwnRelays, !out.contains(where: { $0.url == entry.url }) else { return }
      out.append(entry)
    }
    if let owns = relay.owns {
      for entry in owns { add(entry) }
    }
    add(relay.own)
    return out
  }

  private static func needsMultiRelayVersion(_ relay: HostRelay) -> Bool {
    if pairingOwns(of: relay).count >= 2 { return true }
    if relay.policy != nil { return true }
    if relay.groups != nil { return true }
    return false
  }

  private static func isDualRelay(_ relay: HostRelay) -> Bool {
    guard let own = relay.own ?? relay.owns?.first else { return false }
    let urls = Array(relay.urls.prefix(maxRelays))
    return urls.isEmpty || urls.count > 1 || urls.first != own.url
  }

  public init(hostKey: Data, secret: Data, addresses: [DirectAddress], relay: HostRelay? = nil) {
    if let relay {
      if Self.needsMultiRelayVersion(relay) {
        version = Self.multiRelayVersion
      } else if Self.isDualRelay(relay) {
        version = Self.dualRelayVersion
      } else if (relay.pin ?? relay.own?.pin ?? relay.owns?.first?.pin) != nil {
        version = Self.pinnedVersion
      } else {
        version = Self.relayVersion
      }
    } else {
      version = Self.directVersion
    }
    self.hostKey = hostKey
    self.secret = secret
    self.addresses = addresses
    self.relay = relay
  }

  /// Whether the code reaches its host only through a relay.
  public var needsRelay: Bool { addresses.isEmpty && relay != nil }

  /// Whether the code reaches its host only through the Kettu relay under `main`, which needs a
  /// Kettu sign-in; a relay the host's owner runs (alone or alongside official relays) needs none.
  public func needsAccount(main: String, officialOrigins: Set<String> = []) -> Bool {
    guard needsRelay, let relay else { return false }
    return relay.ownEndpoints(main: main, officialOrigins: officialOrigins).isEmpty
      && !relay.isOwn(main: main, officialOrigins: officialOrigins)
  }

  /// Encodes this pairing code as its unpadded base64url fragment, matching the hosts' binary
  /// format for versions 1 through 5; nil when any field violates format constraints.
  public func encode() -> String? {
    guard (Self.directVersion...Self.multiRelayVersion).contains(version),
      hostKey.count == Self.keyBytes,
      secret.count == Self.secretBytes,
      addresses.count <= Self.maxAddresses
    else { return nil }

    var bytes: [UInt8] = [UInt8(version)]
    bytes.append(contentsOf: hostKey)
    bytes.append(contentsOf: secret)

    if version == Self.multiRelayVersion {
      guard let relay, let idBytes = Relay.idBytes(relay.id) else { return nil }
      let urls = Array(relay.urls.prefix(Self.maxRelays))
      let owns = Self.pairingOwns(of: relay)
      let groups = relay.groups ?? (urls.isEmpty ? [] : [.community])
      var flags: UInt8 = 0
      if (relay.policy?.mode ?? .priority) == .priority { flags |= Self.v5FlagPriority }
      if groups.contains(.official) { flags |= Self.v5FlagOfficial }
      if groups.contains(.community) { flags |= Self.v5FlagCommunity }

      var orderTokens: [UInt8] = []
      for slot in relay.policy?.order ?? [] {
        if orderTokens.count >= Self.maxOrderSlots { break }
        let token: UInt8?
        if slot == "official" {
          token = Self.v5SlotOfficial
        } else if slot == "community" {
          token = Self.v5SlotCommunity
        } else if slot.hasPrefix("own:") {
          let origin = String(slot.dropFirst(4))
          token = owns.firstIndex(where: { $0.url == origin }).map { Self.v5SlotOwnBase + UInt8($0) }
        } else {
          token = nil
        }
        if let token, !orderTokens.contains(token) { orderTokens.append(token) }
      }

      bytes.append(contentsOf: idBytes)
      bytes.append(flags)
      bytes.append(UInt8(urls.count))
      for url in urls {
        guard Relay.origin(of: url) == url, let urlBytes = url.data(using: .ascii),
          (1...255).contains(urlBytes.count)
        else { return nil }
        bytes.append(UInt8(urlBytes.count))
        bytes.append(contentsOf: urlBytes)
      }
      bytes.append(UInt8(owns.count))
      for entry in owns {
        guard Relay.origin(of: entry.url) == entry.url, let ownUrlBytes = entry.url.data(using: .ascii),
          (1...255).contains(ownUrlBytes.count)
        else { return nil }
        bytes.append(UInt8(ownUrlBytes.count))
        bytes.append(contentsOf: ownUrlBytes)
        if let ownPin = entry.pin {
          guard entry.url.hasPrefix("https:"), let pinBytes = Data(base64URL: ownPin),
            pinBytes.count == Self.pinBytes
          else { return nil }
          bytes.append(1)
          bytes.append(contentsOf: pinBytes)
        } else {
          bytes.append(0)
        }
      }
      bytes.append(UInt8(orderTokens.count))
      bytes.append(contentsOf: orderTokens)
    } else if version != Self.directVersion {
      guard let relay, let idBytes = Relay.idBytes(relay.id), relay.urls.count <= Self.maxRelays else {
        return nil
      }
      bytes.append(contentsOf: idBytes)
      bytes.append(UInt8(relay.urls.count))
      for url in relay.urls {
        guard Relay.origin(of: url) == url, let urlBytes = url.data(using: .ascii),
          (1...255).contains(urlBytes.count)
        else { return nil }
        bytes.append(UInt8(urlBytes.count))
        bytes.append(contentsOf: urlBytes)
      }
      if version == Self.pinnedVersion {
        let effectivePin = relay.pin ?? relay.own?.pin ?? relay.owns?.first?.pin
        guard let pin = effectivePin, let pinBytes = Data(base64URL: pin), pinBytes.count == Self.pinBytes,
          relay.urls.first?.hasPrefix("https:") == true
        else { return nil }
        bytes.append(contentsOf: pinBytes)
      } else if version == Self.dualRelayVersion {
        guard let own = relay.own ?? relay.owns?.first, Relay.origin(of: own.url) == own.url,
          let ownUrlBytes = own.url.data(using: .ascii), (1...255).contains(ownUrlBytes.count)
        else { return nil }
        bytes.append(UInt8(ownUrlBytes.count))
        bytes.append(contentsOf: ownUrlBytes)
        if let ownPin = own.pin {
          guard own.url.hasPrefix("https:"), let pinBytes = Data(base64URL: ownPin),
            pinBytes.count == Self.pinBytes
          else { return nil }
          bytes.append(1)
          bytes.append(contentsOf: pinBytes)
        } else {
          bytes.append(0)
        }
      }
    }

    for address in addresses {
      let hostBytes = Array(address.host.utf8)
      guard (1...255).contains(hostBytes.count), hostBytes.allSatisfy(Self.isHostByte),
        (1...65535).contains(address.port)
      else { return nil }
      bytes.append(UInt8(hostBytes.count))
      bytes.append(contentsOf: hostBytes)
      bytes.append(UInt8((address.port >> 8) & 0xff))
      bytes.append(UInt8(address.port & 0xff))
    }

    return Data(bytes).base64URL
  }

  /// The full pairing link (`https://kettu.sh/pair#<fragment>`), or nil if encoding fails.
  public var link: String? {
    encode().map { "\(Self.page)#\($0)" }
  }

  /// Derives the deterministic 6-digit out-of-band verification code from a completed
  /// Noise IKpsk1 32-byte handshake hash. Returns nil when the hash length is not 32 bytes.
  public static func verificationCode(handshakeHash: Data) -> String? {
    guard handshakeHash.count == 32 else { return nil }
    let digest = Array(SHA256.hash(data: verificationCodeContext + handshakeHash))
    let number =
      UInt32(digest[0]) << 24 | UInt32(digest[1]) << 16 | UInt32(digest[2]) << 8 | UInt32(digest[3])
    let digits = String(number % 1_000_000)
    return String(repeating: "0", count: 6 - digits.count) + digits
  }

  /// The code in a pairing link, or in the link's fragment alone, as a scan or a paste gives it;
  /// nil when the text is neither. Space around it and line wraps inside a copied link are ignored.
  public init?(link: String) {
    let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let hash = text.firstIndex(of: "#") else {
      let unwrapped =
        text
        .components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .joined()
      self.init(fragment: unwrapped)
      return
    }
    let prefix = String(text[..<hash])
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .joined()
    guard prefix == Self.page else { return nil }
    let fragment = String(
      String.UnicodeScalarView(
        text[text.index(after: hash)...].unicodeScalars.filter {
          !CharacterSet.whitespacesAndNewlines.contains($0)
        }))
    self.init(fragment: fragment)
  }

  /// The code from its base64url text, refused where the hosts' own reading refuses it: another
  /// version, a header cut short, a relay part cut short, with more than 4 relays or one that is
  /// not an origin, a pin cut short or on a relay that is not https, an address cut short or of no length, a host that is not ASCII letters, digits
  /// and `.:_-`, port 0, or more than 16 addresses.
  public init?(fragment: String) {
    guard let bytes = Self.fromBase64URL(fragment), bytes.count >= Self.headerBytes else { return nil }
    let version = Int(bytes[0])
    guard (Self.directVersion...Self.multiRelayVersion).contains(version) else { return nil }
    var offset = Self.headerBytes
    var relay: HostRelay?
    if version == Self.multiRelayVersion {
      guard offset + Self.relayIdBytes + 2 <= bytes.count else { return nil }
      let id = Relay.base32(Data(bytes[offset..<offset + Self.relayIdBytes]))
      offset += Self.relayIdBytes
      let flags = bytes[offset]
      offset += 1
      guard (flags & ~Self.v5KnownFlagsMask) == 0 else { return nil }
      let officialCount = Int(bytes[offset])
      offset += 1
      guard officialCount <= Self.maxRelays else { return nil }
      var urls: [String] = []
      for _ in 0..<officialCount {
        guard offset < bytes.count else { return nil }
        let length = Int(bytes[offset])
        guard length > 0, offset + 1 + length <= bytes.count else { return nil }
        let urlBytes = bytes[offset + 1..<offset + 1 + length]
        guard urlBytes.allSatisfy({ $0 < 0x80 }) else { return nil }
        let url = String(decoding: urlBytes, as: UTF8.self)
        offset += 1 + length
        guard Relay.origin(of: url) == url else { return nil }
        urls.append(url)
      }
      guard offset < bytes.count else { return nil }
      let ownCount = Int(bytes[offset])
      offset += 1
      guard ownCount <= Self.maxOwnRelays else { return nil }
      var owns: [OwnRelayEndpoint] = []
      for _ in 0..<ownCount {
        guard offset < bytes.count else { return nil }
        let ownLength = Int(bytes[offset])
        guard ownLength > 0, offset + 1 + ownLength + 1 <= bytes.count else { return nil }
        let ownUrlBytes = bytes[offset + 1..<offset + 1 + ownLength]
        guard ownUrlBytes.allSatisfy({ $0 < 0x80 }) else { return nil }
        let ownUrl = String(decoding: ownUrlBytes, as: UTF8.self)
        offset += 1 + ownLength
        guard Relay.origin(of: ownUrl) == ownUrl else { return nil }
        let hasPin = bytes[offset]
        offset += 1
        guard hasPin == 0 || hasPin == 1 else { return nil }
        var ownPin: String?
        if hasPin == 1 {
          guard offset + Self.pinBytes <= bytes.count, ownUrl.hasPrefix("https:") else { return nil }
          ownPin = Data(bytes[offset..<offset + Self.pinBytes]).base64URL
          offset += Self.pinBytes
        }
        owns.append(OwnRelayEndpoint(url: ownUrl, pin: ownPin))
      }
      guard offset < bytes.count else { return nil }
      let orderCount = Int(bytes[offset])
      offset += 1
      guard orderCount <= Self.maxOrderSlots, offset + orderCount <= bytes.count else { return nil }
      var order: [String] = []
      for _ in 0..<orderCount {
        let token = bytes[offset]
        offset += 1
        let slot: String?
        if token == Self.v5SlotOfficial {
          slot = "official"
        } else if token == Self.v5SlotCommunity {
          slot = "community"
        } else if token >= Self.v5SlotOwnBase, Int(token - Self.v5SlotOwnBase) < ownCount {
          slot = "own:\(owns[Int(token - Self.v5SlotOwnBase)].url)"
        } else {
          slot = nil
        }
        guard let slot, !order.contains(slot) else { return nil }
        order.append(slot)
      }
      var groups: [RelayGroup] = []
      if (flags & Self.v5FlagOfficial) != 0 { groups.append(.official) }
      if (flags & Self.v5FlagCommunity) != 0 { groups.append(.community) }
      let policy = RelayPolicy(
        mode: (flags & Self.v5FlagPriority) != 0 ? .priority : .auto,
        order: order)
      relay = HostRelay(
        id: id,
        urls: urls,
        pin: nil,
        own: owns.first,
        owns: owns.isEmpty ? nil : owns,
        groups: groups,
        policy: policy)
    } else if version != Self.directVersion {
      guard offset + Self.relayIdBytes + 1 <= bytes.count else { return nil }
      let id = Relay.base32(Data(bytes[offset..<offset + Self.relayIdBytes]))
      offset += Self.relayIdBytes
      let count = Int(bytes[offset])
      offset += 1
      guard count <= Self.maxRelays else { return nil }
      var urls: [String] = []
      for _ in 0..<count {
        let length = Int(bytes[offset...].first ?? 0)
        guard length > 0, offset + 1 + length <= bytes.count else { return nil }
        // Each byte a character, as the hosts read it.
        let url = String(String.UnicodeScalarView(bytes[offset + 1..<offset + 1 + length].map(Unicode.Scalar.init)))
        offset += 1 + length
        guard Relay.origin(of: url) == url else { return nil }
        urls.append(url)
      }
      relay = HostRelay(id: id, urls: urls)
      if version == Self.pinnedVersion {
        guard offset + Self.pinBytes <= bytes.count, urls.first?.hasPrefix("https:") == true else { return nil }
        relay?.pin = Data(bytes[offset..<offset + Self.pinBytes]).base64URL
        offset += Self.pinBytes
      } else if version == Self.dualRelayVersion {
        guard offset < bytes.count else { return nil }
        let ownUrlLen = Int(bytes[offset])
        guard ownUrlLen > 0, offset + 1 + ownUrlLen <= bytes.count else { return nil }
        let ownUrlBytes = bytes[offset + 1..<offset + 1 + ownUrlLen]
        guard ownUrlBytes.allSatisfy({ $0 < 0x80 }) else { return nil }
        let ownUrl = String(decoding: ownUrlBytes, as: UTF8.self)
        guard Relay.origin(of: ownUrl) == ownUrl else { return nil }
        offset += 1 + ownUrlLen

        guard offset < bytes.count else { return nil }
        let hasOwnPin = bytes[offset]
        guard hasOwnPin == 0 || hasOwnPin == 1 else { return nil }
        offset += 1

        var ownPin: String?
        if hasOwnPin == 1 {
          guard offset + Self.pinBytes <= bytes.count, ownUrl.hasPrefix("https:") else { return nil }
          ownPin = Data(bytes[offset..<offset + Self.pinBytes]).base64URL
          offset += Self.pinBytes
        }
        relay?.own = OwnRelayEndpoint(url: ownUrl, pin: ownPin)
      }
    }
    var addresses: [DirectAddress] = []
    while offset < bytes.count {
      let length = Int(bytes[offset])
      guard length > 0, offset + 1 + length + 2 <= bytes.count else { return nil }
      let host = bytes[offset + 1..<offset + 1 + length]
      offset += 1 + length
      let port = Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
      offset += 2
      guard host.allSatisfy(Self.isHostByte), port >= 1, addresses.count < Self.maxAddresses else { return nil }
      addresses.append(DirectAddress(host: String(decoding: host, as: UTF8.self), port: port))
    }
    self.version = version
    hostKey = Data(bytes[1..<1 + Self.keyBytes])
    secret = Data(bytes[1 + Self.keyBytes..<Self.headerBytes])
    self.addresses = addresses
    self.relay = relay
  }

  private static func isHostByte(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
      UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: ":"), UInt8(ascii: "_"),
      UInt8(ascii: "-"):
      true
    default: false
    }
  }

  /// Base64url without padding, read as the hosts' `atob` reads it: any length but one more than
  /// a multiple of four, and the bits left over at the end ignored.
  private static func fromBase64URL(_ text: String) -> [UInt8]? {
    let chars = Array(text.utf8)
    guard chars.count % 4 != 1 else { return nil }
    var bytes: [UInt8] = []
    bytes.reserveCapacity(chars.count * 3 / 4)
    var buffer: UInt32 = 0
    var bits = 0
    for char in chars {
      let value: UInt32
      switch char {
      case UInt8(ascii: "A")...UInt8(ascii: "Z"): value = UInt32(char - UInt8(ascii: "A"))
      case UInt8(ascii: "a")...UInt8(ascii: "z"): value = UInt32(char - UInt8(ascii: "a")) + 26
      case UInt8(ascii: "0")...UInt8(ascii: "9"): value = UInt32(char - UInt8(ascii: "0")) + 52
      case UInt8(ascii: "-"): value = 62
      case UInt8(ascii: "_"): value = 63
      default: return nil
      }
      buffer = buffer << 6 | value
      bits += 6
      if bits >= 8 {
        bits -= 8
        bytes.append(UInt8(truncatingIfNeeded: buffer >> UInt32(bits)))
        buffer &= (1 << UInt32(bits)) - 1
      }
    }
    return bytes
  }
}

/// Why pairing ended without the host adding the device.
public enum PairingError: Error, Hashable, Sendable {
  /// No address finished a handshake in time: the device is not on the host's network or VPN,
  /// remote access is off on the host, or the device may not use the local network.
  case unreachable
  /// The host dropped the handshake: the code expired, was used, or a newer one replaced it.
  case codeNotValid
  /// The host ended the connection before its welcome; `rejected` when its owner did not add the
  /// device.
  case closing(ClosingReason)
  /// The connection ended while the host was asking its owner.
  case dropped
  /// The code reaches its host only through the relay, which needs this device signed in to the
  /// host owner's Kettu account.
  case signedOut
  /// The relay joins only devices signed in to the host's account, which this device is not.
  case wrongAccount
  /// 新加未登录 daemon 时账号设备数已达套餐上限，无法继续绑定。
  case deviceLimit(devices: Int?, maxDevices: Int?)
}
