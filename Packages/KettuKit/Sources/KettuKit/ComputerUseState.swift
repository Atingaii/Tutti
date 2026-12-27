import Foundation

/// A system permission computer use needs on macOS, as `computer.status` reports it.
public enum ComputerPermission: Hashable, Sendable {
  case granted
  case denied
  case notDetermined
  case unknown

  public init(rawValue: String) {
    switch rawValue {
    case "granted": self = .granted
    case "denied": self = .denied
    case "not-determined": self = .notDetermined
    default: self = .unknown
    }
  }

  public var rawValue: String {
    switch self {
    case .granted: "granted"
    case .denied: "denied"
    case .notDetermined: "not-determined"
    case .unknown: "unknown"
    }
  }
}

extension ComputerPermission: Codable {
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let raw = try container.decode(String.self)
    self.init(rawValue: raw)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// A Linux host's graphical desktop session type, as `computer.status` reports it.
public enum ComputerSessionType: Hashable, Sendable {
  case x11
  case wayland
  case other(String)

  public init(rawValue: String) {
    switch rawValue {
    case "x11": self = .x11
    case "wayland": self = .wayland
    default: self = .other(rawValue)
    }
  }

  public var rawValue: String {
    switch self {
    case .x11: "x11"
    case .wayland: "wayland"
    case .other(let value): value
    }
  }
}

extension ComputerSessionType: Codable {
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let raw = try container.decode(String.self)
    self.init(rawValue: raw)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// Read-only computer use runtime status of a host, returned by `computer.status`.
public struct ComputerUseStatus: Hashable, Sendable {
  /// Whether the host build carries the Cua Driver.
  public var driver: Bool
  /// macOS Accessibility permission state; nil on non-macOS hosts.
  public var accessibility: ComputerPermission?
  /// macOS Screen Recording permission state; nil on non-macOS hosts.
  public var screenRecording: ComputerPermission?
  /// Linux graphical session type (`x11` or `wayland`); nil on non-Linux or headless hosts.
  public var sessionType: ComputerSessionType?
  /// Linux desktop environment name; nil when none was detected.
  public var desktop: String?
  /// Whether macOS lets Kettu read the whole disk; nil when the host cannot tell or is no Mac.
  public var fullDiskAccess: Bool?

  public init(
    driver: Bool,
    accessibility: ComputerPermission? = nil,
    screenRecording: ComputerPermission? = nil,
    sessionType: ComputerSessionType? = nil,
    desktop: String? = nil,
    fullDiskAccess: Bool? = nil
  ) {
    self.driver = driver
    self.accessibility = accessibility
    self.screenRecording = screenRecording
    self.sessionType = sessionType
    self.desktop = desktop
    self.fullDiskAccess = fullDiskAccess
  }
}

extension ComputerUseStatus: Codable {
  private enum Keys: String, CodingKey {
    case driver, accessibility, screenRecording, sessionType, desktop, fullDiskAccess
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: Keys.self)
    driver = try container.decode(Bool.self, forKey: .driver)
    accessibility = try container.decodeIfPresent(ComputerPermission.self, forKey: .accessibility)
    screenRecording = try container.decodeIfPresent(ComputerPermission.self, forKey: .screenRecording)
    sessionType = try container.decodeIfPresent(ComputerSessionType.self, forKey: .sessionType)
    desktop = try container.decodeIfPresent(String.self, forKey: .desktop)
    // `granted`, `denied` or `unknown`.
    switch try? container.decodeIfPresent(String.self, forKey: .fullDiskAccess) {
    case "granted": fullDiskAccess = true
    case "denied": fullDiskAccess = false
    default: fullDiskAccess = nil
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: Keys.self)
    try container.encode(driver, forKey: .driver)
    try container.encodeIfPresent(accessibility, forKey: .accessibility)
    try container.encodeIfPresent(screenRecording, forKey: .screenRecording)
    try container.encodeIfPresent(sessionType, forKey: .sessionType)
    try container.encodeIfPresent(desktop, forKey: .desktop)
    try container.encodeIfPresent(fullDiskAccess.map { $0 ? "granted" : "denied" }, forKey: .fullDiskAccess)
  }
}

/// Whether a host can report its computer use state to paired devices.
public enum ComputerUseSupport: Hashable, Sendable {
  /// `host.info` has not arrived yet.
  case loading
  /// Host declared `host.info.computerUse == true` (desktop app).
  case supported
  /// Host declared `host.info.computerUse == false` (headless host such as the daemon).
  case unsupported
  /// Host omitted `host.info.computerUse` (older Kettu version before remote computer use state).
  case older

  public init(details: HostDetails?) {
    guard let details else {
      self = .loading
      return
    }
    switch details.computerUse {
    case true?: self = .supported
    case false?: self = .unsupported
    case nil: self = .older
    }
  }
}

/// Validation and platform formatting for the global stop-computer-use shortcut accelerator,
/// matching the desktop host's `src/shared/computer-use.ts`.
public enum ComputerUseShortcut {
  private static let modifiers: Set<String> = ["Control", "Alt", "Shift", "Command", "Super"]
  private static let namedKeys: Set<String> = [
    "Space", "Tab", "Up", "Down", "Left", "Right",
    "Home", "End", "PageUp", "PageDown", "Insert", "Delete",
  ]
  private static let punctuationKeys: Set<Character> = Set(".,;'/\\[]`=-")
  private static let macKeyLabels: [String: String] = [
    "Control": "⌃",
    "Alt": "⌥",
    "Shift": "⇧",
    "Command": "⌘",
  ]
  private static let otherKeyLabels: [String: String] = [
    "Control": "Ctrl",
    "Command": "Super",
  ]

  /// Default stop shortcut for the given host OS: `Control+Alt+Command+.` on macOS and
  /// `Control+Alt+Shift+.` elsewhere.
  public static func defaultAccelerator(for os: DevicePlatform.HostOS?) -> String {
    os == .macOS ? "Control+Alt+Command+." : "Control+Alt+Shift+."
  }

  /// Whether `value` is a valid global stop shortcut accepted by the host; empty means the
  /// platform default.
  public static func isValid(_ value: String) -> Bool {
    if value.isEmpty { return true }
    guard value.count <= 64 else { return false }
    var parts = value.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
    guard let key = parts.popLast(), parts.count >= 2 else { return false }
    let uniqueModifiers = Set(parts)
    guard uniqueModifiers.count == parts.count else { return false }
    guard uniqueModifiers.allSatisfy({ modifiers.contains($0) }) else { return false }
    return isValidKey(key)
  }

  /// Individual keycap labels for `shortcut` on the target host OS (falling back to the platform
  /// default when empty or invalid).
  public static func keys(for shortcut: String, os: DevicePlatform.HostOS?) -> [String] {
    let effective = (!shortcut.isEmpty && isValid(shortcut)) ? shortcut : defaultAccelerator(for: os)
    let labels = os == .macOS ? macKeyLabels : otherKeyLabels
    return effective.split(separator: "+").map { part in
      let token = String(part)
      return labels[token] ?? token
    }
  }

  /// Single-string shortcut display text (`⌃⌥⌘.` on macOS, `Ctrl+Alt+Shift+.` elsewhere).
  public static func displayText(for shortcut: String, os: DevicePlatform.HostOS?) -> String {
    keys(for: shortcut, os: os).joined(separator: os == .macOS ? "" : "+")
  }

  private static func isValidKey(_ key: String) -> Bool {
    if namedKeys.contains(key) { return true }
    if key.count == 1, let ch = key.first, ch.isASCII {
      if (ch >= "A" && ch <= "Z") || (ch >= "0" && ch <= "9") || punctuationKeys.contains(ch) {
        return true
      }
    }
    if key.hasPrefix("F"), let num = Int(key.dropFirst()), (1...24).contains(num), key == "F\(num)" {
      return true
    }
    return false
  }
}

/// Platform-specific permission or desktop capability details to show for a supported host.
public enum ComputerUsePlatformDisplay: Hashable, Sendable {
  public enum LinuxDesktop: Hashable, Sendable {
    case x11(desktop: String?)
    case waylandGNOME(desktop: String?)
    case waylandKDE(desktop: String?)
    case waylandOther(desktop: String?)
    case none
  }

  case macOSPermissions(accessibility: ComputerPermission, screenRecording: ComputerPermission)
  case windows
  case linux(LinuxDesktop)
  case none

  /// Resolves which platform permission section to display from the host's known OS and
  /// `computer.status` snapshot.
  public static func resolve(hostOS: DevicePlatform.HostOS?, status: ComputerUseStatus?) -> Self {
    if let status, let accessibility = status.accessibility, let screenRecording = status.screenRecording {
      return .macOSPermissions(accessibility: accessibility, screenRecording: screenRecording)
    }
    if hostOS == .windows {
      return .windows
    }
    if let status, hostOS == .linux || status.sessionType != nil || status.desktop != nil {
      let desktop = status.desktop.flatMap { $0.isEmpty ? nil : $0 }
      switch status.sessionType {
      case .x11?:
        return .linux(.x11(desktop: desktop))
      case .wayland?:
        let lower = (desktop ?? "").lowercased()
        if lower.contains("kde") {
          return .linux(.waylandKDE(desktop: desktop))
        }
        if lower.contains("gnome") {
          return .linux(.waylandGNOME(desktop: desktop))
        }
        return .linux(.waylandOther(desktop: desktop))
      case .other?, nil:
        return .linux(.none)
      }
    }
    return .none
  }
}
