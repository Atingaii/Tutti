import Foundation

/// Canonical formatting and parsing for device and host `platform` values, matching desktop's
/// `src/shared/platform.ts` (`"<OS> <version>"` when a version is known, else `"<OS>"`).
public enum DevicePlatform {
  /// Maximum UTF-16 length allowed by the remote protocol for `Hello.client.platform` and
  /// `PairedDevice.platform` (`MAX_DEVICE_FIELD` on the host).
  public static let maxLength = 64

  /// System logo family derived from a host or device platform string.
  public enum Family: String, Hashable, Sendable, CaseIterable {
    case apple
    case windows
    case linux
    case android
  }

  /// Desktop host OS category for host icon and platform-specific UI decisions.
  public enum HostOS: String, Hashable, Sendable, CaseIterable {
    case macOS
    case linux
    case windows

    /// Canonical display name of the host OS family.
    public var displayName: String {
      switch self {
      case .macOS: "macOS"
      case .linux: "Linux"
      case .windows: "Windows"
      }
    }
  }

  private static let osNames: [String: String] = [
    "ios": "iOS",
    "ipados": "iPadOS",
    "android": "Android",
    "harmonyos": "HarmonyOS",
    "darwin": "macOS",
    "macos": "macOS",
    "win32": "Windows",
    "windows": "Windows",
    "linux": "Linux",
    "chromeos": "ChromeOS",
    "cros": "ChromeOS",
    "web": "Web",
  ]

  // Earlier web clients sent hardware labels ("Mac", "iPhone", "iPad") instead of OS names.
  // Only normalize them when standalone so values like "Mac OS X" or "iPhone 17" stay intact.
  private static let legacyExactNames: [String: String] = [
    "iphone": "iOS",
    "ipad": "iPadOS",
    "mac": "macOS",
  ]

  private static let linuxDistros: Set<String> = [
    "alpine",
    "almalinux",
    "arch",
    "bazzite",
    "cachyos",
    "centos",
    "debian",
    "deepin",
    "elementary",
    "endeavouros",
    "fedora",
    "garuda",
    "gentoo",
    "kali",
    "kubuntu",
    "lubuntu",
    "mageia",
    "manjaro",
    "mint",
    "nixos",
    "nobara",
    "opensuse",
    "pop!_os",
    "raspbian",
    "rhel",
    "rocky",
    "slackware",
    "solus",
    "steamos",
    "suse",
    "ubuntu",
    "void",
    "xubuntu",
    "zorin",
  ]

  /// Formats the canonical platform value for an Apple mobile client from `UIDevice` values, such
  /// as `"iOS 27.3"` or `"iPadOS 27.3"`.
  ///
  /// Normalizes `"iPhone OS"` (case-insensitive) to `"iOS"`, falls back to `"iPadOS"` / `"iOS"`
  /// when `systemName` is empty, omits the trailing space when `systemVersion` is empty, and caps
  /// the output to `maxLength` UTF-16 code units.
  public static func appleClient(systemName: String, systemVersion: String, isPad: Bool = false) -> String {
    let cleanName = stripControls(systemName)
    let normalizedOS = name(cleanName)
    let fallbackOS = isPad ? "iPadOS" : "iOS"
    let os = normalizedOS.isEmpty ? fallbackOS : normalizedOS

    let cleanVersion = stripControls(systemVersion)
    let combined = cleanVersion.isEmpty ? os : "\(os) \(cleanVersion)"
    let capped = truncateUTF16(combined, limit: maxLength)
    return capped.isEmpty ? fallbackOS : capped
  }

  /// Human-readable OS name for a host or device platform value, keeping any OS version.
  /// Handles canonical values ("macOS 27.0.1", "iOS 26.1", "iPadOS 26.1", "Android 15", "Web")
  /// as well as raw `process.platform` and legacy client values ("ios", "iPhone OS", "android 15",
  /// "darwin", "win32", "Mac").
  public static func name(_ platform: String) -> String {
    let trimmed = platform.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }

    let (head, rest) = splitFirstWord(trimmed)
    let lowerHead = head.lowercased()

    if lowerHead == "iphone", !rest.isEmpty {
      let (second, tail) = splitFirstWord(rest)
      if second.lowercased() == "os" {
        return tail.isEmpty ? "iOS" : "iOS \(tail)"
      }
    }

    if let named = osNames[lowerHead] {
      return rest.isEmpty ? named : "\(named) \(rest)"
    }
    if rest.isEmpty, let legacy = legacyExactNames[lowerHead] {
      return legacy
    }
    return trimmed
  }

  /// The logo family a host or device platform names, or nil when none applies.
  public static func family(_ platform: String) -> Family? {
    let canonical = name(platform)
    guard !canonical.isEmpty else { return nil }

    let lower = canonical.lowercased()
    let head = splitFirstWord(lower).head
    if head == "ios" || head == "ipados" || head == "macos" || lower.hasPrefix("mac os") {
      return .apple
    }
    if head == "windows" { return .windows }
    if head == "android" { return .android }
    if head == "linux"
      || containsASCIIWord("linux", in: lower)
      || lower.hasPrefix("red hat")
      || linuxDistros.contains(head)
    {
      return .linux
    }
    return nil
  }

  /// Desktop host OS category for a platform string, excluding mobile operating systems
  /// (`iOS`, `iPadOS`, `Android`).
  public static func hostOS(_ platform: String) -> HostOS? {
    guard let matched = family(platform) else { return nil }
    switch matched {
    case .apple:
      let head = splitFirstWord(name(platform).lowercased()).head
      guard head != "ios", head != "ipados" else { return nil }
      return .macOS
    case .linux:
      return .linux
    case .windows:
      return .windows
    case .android:
      return nil
    }
  }

  private static func splitFirstWord(_ text: String) -> (head: String, rest: String) {
    guard let splitIndex = text.firstIndex(where: { $0.isWhitespace }) else {
      return (text, "")
    }
    let head = String(text[..<splitIndex])
    let rest = text[splitIndex...].trimmingCharacters(in: .whitespacesAndNewlines)
    return (head, rest)
  }

  private static func stripControls(_ text: String) -> String {
    var scalars = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      if scalar.value >= 0x20, !(0x7f...0x9f).contains(scalar.value) {
        scalars.append(scalar)
      }
    }
    return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func truncateUTF16(_ text: String, limit: Int) -> String {
    guard text.utf16.count > limit else { return text }
    var scalars = String.UnicodeScalarView()
    var count = 0
    for scalar in text.unicodeScalars {
      let scalarLength = scalar.utf16.count
      if count + scalarLength > limit { break }
      scalars.append(scalar)
      count += scalarLength
    }
    return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func containsASCIIWord(_ word: String, in text: String) -> Bool {
    func isWordByte(_ byte: UInt8) -> Bool {
      (byte >= 0x30 && byte <= 0x39)
        || (byte >= 0x41 && byte <= 0x5a)
        || (byte >= 0x61 && byte <= 0x7a)
        || byte == 0x5f
    }
    let haystack = Array(text.utf8)
    let needle = Array(word.utf8)
    guard !needle.isEmpty, haystack.count >= needle.count else { return false }
    for start in 0...(haystack.count - needle.count)
    where haystack[start..<(start + needle.count)].elementsEqual(needle) {
      let beforeOK = start == 0 || !isWordByte(haystack[start - 1])
      let afterIndex = start + needle.count
      let afterOK = afterIndex == haystack.count || !isWordByte(haystack[afterIndex])
      if beforeOK && afterOK { return true }
    }
    return false
  }
}
