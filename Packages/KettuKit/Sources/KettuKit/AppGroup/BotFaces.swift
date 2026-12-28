import Foundation

/// The five faces a Bot wears outside the app.
public enum BotMood: String, Codable, CaseIterable, Hashable, Sendable {
  case idle, working, needs, paused, done
}

/// A color as three sRGB parts from 0 to 1.
public struct CardColor: Codable, Hashable, Sendable {
  public var red: Double
  public var green: Double
  public var blue: Double

  public init(red: Double, green: Double, blue: Double) {
    self.red = red
    self.green = green
    self.blue = blue
  }

  public init(hex: UInt32) {
    self.init(
      red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
  }

  /// Lightness, chroma and hue in OKLCH.
  var oklch: (l: Double, c: Double, h: Double) {
    func linear(_ v: Double) -> Double { v > 0.04045 ? pow((v + 0.055) / 1.055, 2.4) : v / 12.92 }
    let (r, g, b) = (linear(red), linear(green), linear(blue))
    let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    let x = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
    let y = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, hypot(x, y), atan2(y, x))
  }

  init(l: Double, c: Double, h: Double) {
    let (x, y) = (c * cos(h), c * sin(h))
    let p = pow(l + 0.3963377774 * x + 0.2158037573 * y, 3)
    let q = pow(l - 0.1055613458 * x - 0.0638541728 * y, 3)
    let r = pow(l - 0.0894841775 * x - 1.2914855480 * y, 3)
    func gamma(_ v: Double) -> Double {
      let v = min(1, max(0, v))
      return v > 0.0031308 ? 1.055 * pow(v, 1 / 2.4) - 0.055 : 12.92 * v
    }
    self.init(
      red: gamma(4.0767416621 * p - 3.3077115913 * q + 0.2309699292 * r),
      green: gamma(-1.2684380046 * p + 2.6097574011 * q - 0.3413193965 * r),
      blue: gamma(-0.0041960863 * p - 0.7034186147 * q + 1.7076147010 * r))
  }

  /// Darker than any color made for a light page.
  public var isNight: Bool { oklch.l < 0.5 }

  /// This dark color as a ground of its own, a little lighter at its top.
  public var nightGround: [CardColor] {
    let (l, c, h) = oklch
    return [CardColor(l: l + 0.1, c: c, h: h), self]
  }

  /// The two ends of a card's ground made from this color: its hue stays, how light and how strong
  /// it is does not, so the cards of any two avatars sit well beside each other.
  public func ground(dark: Bool) -> [CardColor] {
    let (_, c, h) = oklch
    let k = min(1, c * 40)
    return dark
      ? [CardColor(l: 0.31, c: 0.065 * k, h: h), CardColor(l: 0.205, c: 0.045 * k, h: h)]
      : [CardColor(l: 0.977, c: 0.014 * k, h: h), CardColor(l: 0.89, c: 0.06 * k, h: h)]
  }
}

/// What the app drew of one Bot for its widgets, its Live Activities and its notifications.
public struct BotFace: Codable, Hashable, Sendable {
  /// How a face stands on a card.
  public enum Shape: String, Codable, Hashable, Sendable {
    /// A figure cut out of its ground, standing at the card's edge.
    case figure
    /// A picture that fills the card.
    case picture
    /// Two letters or a photo in a rounded square, with the state as a badge on its corner.
    case tile
  }

  public var name: String
  public var shape: Shape
  /// The color its cards are made of.
  public var color: CardColor
  /// The avatar was drawn for a dark ground, so its cards are dark in light mode too.
  public var isNight: Bool?
  /// The file each mood is drawn in; one the avatar has no face for is left out.
  public var files: [String: String]
  /// Its one-color shapes, for a tinted Home Screen and the Lock Screen.
  public var shapes: [String: String]
  /// The colors at a picture's top, which its card goes on in.
  public var tops: [String: CardColor]?
  /// What the drawings were made from, so an avatar that did not change is not drawn again.
  public var stamp: String
  /// The Bot's sessions, so a notification or a Live Activity about one finds the face.
  public var sessions: [String]
  /// The Bot's default main-chat session id, so notifications for it omit a redundant chat subtitle.
  public var mainSessionId: String?

  public init(
    name: String, shape: Shape, color: CardColor, files: [String: String], shapes: [String: String],
    tops: [String: CardColor]? = nil, stamp: String, sessions: [String] = [], mainSessionId: String? = nil
  ) {
    self.name = name
    self.shape = shape
    self.color = color
    self.files = files
    self.shapes = shapes
    self.tops = tops
    self.stamp = stamp
    self.sessions = sessions
    self.mainSessionId = mainSessionId
  }

  /// Whether the avatar has a face for `mood`; without one the idle face carries the state's mark.
  public func has(_ mood: BotMood) -> Bool { files[mood.rawValue] != nil }

  public func file(_ mood: BotMood, oneColor: Bool) -> String? {
    let set = oneColor ? shapes : files
    return set[mood.rawValue] ?? set[BotMood.idle.rawValue]
  }
}

/// The Bots' faces in the App Group's container: small pictures the widgets read, with an index
/// that is readable on a locked phone.
public struct BotFaces: Codable, Hashable, Sendable {
  /// By `BotCard.key`.
  public var faces: [String: BotFace]
  /// The folder of each session that runs or waits, so a notification can be stacked by project.
  public var projects: [String: String]?

  /// Enough for the widgets' lists; past it the Bots used longest ago get no face.
  public static let most = 24
  /// The side of a drawn face in pixels: sharp at the largest size a widget shows.
  public static let pixels = 384

  public init(faces: [String: BotFace] = [:], projects: [String: String]? = nil) {
    self.faces = faces
    self.projects = projects
  }

  public func face(forSession id: String) -> (key: String, face: BotFace)? {
    faces.first { $0.value.sessions.contains(id) }.map { (key: $0.key, face: $0.value) }
  }

  public static func folder(in container: URL) -> URL {
    container.appending(path: "faces", directoryHint: .isDirectory)
  }

  /// The folder one Bot's pictures are in.
  public static func folderName(_ key: String) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return String(hash, radix: 36)
  }

  /// Removes the folders of Bots that are gone.
  public func sweep(in container: URL) {
    let folder = Self.folder(in: container)
    let kept = Set(faces.keys.map(Self.folderName))
    let manager = FileManager.default
    for entry in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    where entry.hasDirectoryPath && !kept.contains(entry.lastPathComponent) {
      try? manager.removeItem(at: entry)
    }
  }
}

extension AppGroupFile {
  public static func faces(in folder: URL) -> Self where Value == BotFaces {
    Self(
      url: BotFaces.folder(in: folder).appending(path: "index.json"),
      protection: .completeFileProtectionUntilFirstUserAuthentication)
  }
}
