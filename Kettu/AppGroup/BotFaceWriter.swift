import KettuKit
import SwiftUI
import UIKit
import os

/// Draws each Bot's faces into the App Group's container, where the widgets, the Live Activities
/// and the notifications find them: up to five moods in color, and the same shapes in one color
/// for a tinted Home Screen and the Lock Screen.
@MainActor
enum BotFaceWriter {
  struct Subject {
    var key: String
    var name: String
    var avatar: BotAvatar
    /// The Bot's own change date, which moves when the picture behind the same file name does.
    var updatedAt: Double
    /// The account whose service's mark is its picture.
    var external: ExternalBotAccount?
    var sessions: [String]
    var mainSessionId: String?
    /// Reads one of the avatar's files from its computer; nil while it cannot be reached.
    var load: (String) async -> UIImage?
  }

  /// Raised when the drawings themselves change, so every face is drawn again.
  private static let version = 2

  /// The index for `subjects`, drawing only the avatars that changed since `previous`.
  static func refresh(
    _ subjects: [Subject], projects: [String: String], previous: BotFaces?, in container: URL
  ) async -> BotFaces {
    var faces = BotFaces(projects: projects.isEmpty ? nil : projects)
    for subject in subjects.prefix(BotFaces.most) {
      let stamp = stamp(subject)
      if var kept = previous?.faces[subject.key], kept.stamp == stamp {
        kept.name = subject.name
        kept.sessions = subject.sessions
        kept.mainSessionId = subject.mainSessionId
        faces.faces[subject.key] = kept
        continue
      }
      if var drawn = await draw(subject, stamp: stamp, in: container) {
        drawn.sessions = subject.sessions
        drawn.mainSessionId = subject.mainSessionId
        faces.faces[subject.key] = drawn
      } else if var kept = previous?.faces[subject.key] {
        // The computer is away: the old face stays until the new one can be read.
        kept.sessions = subject.sessions
        kept.mainSessionId = subject.mainSessionId
        faces.faces[subject.key] = kept
      } else if var letters = await draw(lettersInstead(of: subject), stamp: "", in: container) {
        letters.sessions = subject.sessions
        letters.mainSessionId = subject.mainSessionId
        faces.faces[subject.key] = letters
      }
    }
    return faces
  }

  private static func stamp(_ subject: Subject) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let avatar = (try? encoder.encode(subject.avatar)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    switch subject.avatar {
    case .preset, .monogram:
      let service = subject.external.map { "|\($0.provider.rawValue)|\($0.color?.rawValue ?? "")" } ?? ""
      return "\(version)|\(avatar)\(service)"
    case .image, .pack:
      let stampMs = GeometrySafety.finiteInt(subject.updatedAt).map(String.init) ?? "invalid"
      return "\(version)|\(stampMs)|\(avatar)"
    }
  }

  private static func lettersInstead(of subject: Subject) -> Subject {
    var other = subject
    let palette: BotAvatarPalette = if case .pack(let pack) = subject.avatar { pack.tilePalette } else { .slate }
    other.avatar = .monogram(text: String(subject.name.prefix(1)), palette: palette)
    return other
  }

  private static func draw(_ subject: Subject, stamp: String, in container: URL) async -> BotFace? {
    var images: [BotMood: UIImage] = [:]
    var shape = BotFace.Shape.figure
    var color: CardColor?
    switch subject.avatar {
    case .preset(let preset, let palette):
      color = palette.cardColor
      for mood in BotMood.allCases {
        images[mood] = render(
          BotOrigamiFigureView(
            preset: preset, palette: palette, size: side, status: mood.status, unread: mood == .done, quiet: true,
            glows: false))
      }
    case .monogram where subject.external != nil:
      guard let account = subject.external else { return nil }
      shape = .tile
      color = account.color.map { CardColor(hex: $0.hex) }
      images[.idle] = render(
        ExternalFace(provider: account.provider, color: account.color, size: side)
          .clipShape(RoundedRectangle(cornerRadius: side * 0.265, style: .continuous)))
    case .monogram(let text, let palette):
      shape = .tile
      color = palette.cardColor
      images[.idle] = render(LettersTile(text: text, name: subject.name, color: palette.swatchColor, side: side))
    case .image(let file, let crop):
      guard let picture = await subject.load(file) else { return nil }
      shape = .tile
      images[.idle] = render(PictureTile(image: picture, crop: crop, side: side))
    case .pack(let pack):
      guard let idle = await subject.load(pack.assetFile(for: .idle)) else { return nil }
      images[.idle] = fit(idle)
      for mood in BotMood.allCases where mood != .idle {
        let file = pack.assetFile(for: mood.expression)
        // The host answers a state the pack lacks with the idle picture.
        guard file != pack.assetFile(for: .idle), let picture = await subject.load(file) else { continue }
        images[mood] = fit(picture)
      }
      if pack.mode == .tinted { color = pack.tilePalette.cardColor }
      shape = .picture
    }
    let sources = images.compactMapValues(\.cgImage)
    guard !sources.isEmpty else { return nil }
    let folder = BotFaces.folder(in: container).appending(path: BotFaces.folderName(subject.key))
    let input = FaceInput(
      name: subject.name, stamp: stamp, shape: shape, color: color, images: sources, folder: folder,
      place: BotFaces.folderName(subject.key), isPack: shape == .picture)
    return await Task.detached(priority: .utility) { input.write() }.value
  }

  private static let side: CGFloat = 128

  private static func render(_ view: some View) -> UIImage? {
    let renderer = ImageRenderer(
      content: view.frame(width: side, height: side).environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large))
    renderer.scale = CGFloat(BotFaces.pixels) / side
    renderer.isOpaque = false
    return renderer.uiImage
  }

  private static func fit(_ image: UIImage) -> UIImage? {
    render(
      Image(uiImage: image).resizable().interpolation(.high).scaledToFill().frame(width: side, height: side).clipped())
  }
}

extension BotMood {
  fileprivate var status: BotStatus {
    switch self {
    case .idle, .done: .idle
    case .working: .running
    case .needs: .needsYou
    case .paused: .paused
    }
  }

  fileprivate var expression: BotAvatarExpressionState {
    BotAvatarExpressionState(rawValue: rawValue) ?? .idle
  }
}

extension BotAvatarPalette {
  fileprivate var cardColor: CardColor {
    switch self {
    case .fox: CardColor(hex: 0xFA5615)
    case .slate: CardColor(hex: 0x5D6E84)
    case .sage: CardColor(hex: 0x2E9E64)
    case .indigo: CardColor(hex: 0x4F5BE6)
    case .amber: CardColor(hex: 0xF2A516)
    case .rose: CardColor(hex: 0xE8457A)
    case .cyan: CardColor(hex: 0x169CB8)
    case .plum: CardColor(hex: 0x9455D0)
    }
  }
}

private struct LettersTile: View {
  let text: String
  let name: String
  let color: Color
  let side: CGFloat

  var body: some View {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let letters = String((trimmed.isEmpty ? String(name.prefix(1)) : trimmed).prefix(2)).uppercased()
    Text(verbatim: letters)
      .font(.system(size: side * (letters.count > 1 ? 0.4 : 0.48), weight: .bold, design: .rounded))
      .foregroundStyle(.white)
      .minimumScaleFactor(0.6)
      .lineLimit(1)
      .frame(width: side, height: side)
      .background(color)
      .clipShape(RoundedRectangle(cornerRadius: side * 0.265, style: .continuous))
  }
}

private struct PictureTile: View {
  let image: UIImage
  let crop: BotAvatar.Crop?
  let side: CGFloat

  var body: some View {
    Image(uiImage: image)
      .resizable()
      .interpolation(.high)
      .scaledToFill()
      .frame(width: side, height: side)
      .scaleEffect(max(1, min(4, crop?.scale ?? 1)))
      .offset(x: (crop?.x ?? 0) * side, y: (crop?.y ?? 0) * side)
      .frame(width: side, height: side)
      .clipShape(RoundedRectangle(cornerRadius: side * 0.265, style: .continuous))
  }
}

/// The drawn faces on their way to files, off the main actor.
private nonisolated struct FaceInput: @unchecked Sendable {
  var name: String
  var stamp: String
  var shape: BotFace.Shape
  var color: CardColor?
  var images: [BotMood: CGImage]
  var folder: URL
  var place: String
  /// A pack's picture, which loses its ground when that is one plain color.
  var isPack: Bool

  func write() -> BotFace? {
    guard var idle = images[.idle].flatMap(FacePixels.init) else { return nil }
    var shape = shape
    var color = color
    var isNight = false
    if isPack {
      if idle.hasClearCorners {
        shape = .figure
      } else if let ground = idle.cutGround() {
        shape = .figure
        isNight = color == nil && ground.isNight
        color = color ?? ground
      }
    }
    var files: [String: String] = [:]
    var shapes: [String: String] = [:]
    var tops: [String: CardColor] = [:]
    let manager = FileManager.default
    try? manager.removeItem(at: folder)
    do {
      try manager.createDirectory(at: folder, withIntermediateDirectories: true)
      for (mood, image) in images {
        guard var pixels = mood == .idle ? idle : FacePixels(image) else { continue }
        if isPack, shape == .figure, mood != .idle, !pixels.hasClearCorners { _ = pixels.cutGround() }
        if shape == .picture { tops[mood.rawValue] = pixels.top }
        files[mood.rawValue] = try save(pixels, "\(mood.rawValue).png")
        shapes[mood.rawValue] = try save(pixels.oneColor(asPicture: shape == .picture), "\(mood.rawValue)-m.png")
      }
    } catch {
      Logger.appGroup.error("Could not write a Bot's face: \(error.localizedDescription)")
      return nil
    }
    var face = BotFace(
      name: name, shape: shape, color: color ?? idle.strongest, files: files, shapes: shapes,
      tops: tops.isEmpty ? nil : tops, stamp: stamp)
    face.isNight = isNight ? true : nil
    return face
  }

  private func save(_ pixels: FacePixels, _ file: String) throws -> String? {
    guard let image = pixels.image, let data = UIImage(cgImage: image).pngData() else { return nil }
    try data.write(
      to: folder.appending(path: file), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    return "\(place)/\(file)"
  }
}

/// A picture's pixels, premultiplied, for the few things a face needs done to it.
private nonisolated struct FacePixels {
  let width: Int
  let height: Int
  private var bytes: [UInt8]

  init?(_ image: CGImage) {
    width = image.width
    height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
      guard let context = Self.context(buffer.baseAddress, image.width, image.height) else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      return true
    }
    guard drawn, width > 8, height > 8 else { return nil }
    self.bytes = bytes
  }

  private static func context(_ data: UnsafeMutableRawPointer?, _ width: Int, _ height: Int) -> CGContext? {
    CGContext(
      data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  }

  var image: CGImage? {
    var copy = bytes
    return copy.withUnsafeMutableBytes { Self.context($0.baseAddress, width, height)?.makeImage() }
  }

  private func pixel(_ index: Int) -> SIMD4<Double> {
    let i = index * 4
    return SIMD4(Double(bytes[i]), Double(bytes[i + 1]), Double(bytes[i + 2]), Double(bytes[i + 3])) / 255
  }

  private func distance(_ a: SIMD4<Double>, _ b: SIMD4<Double>) -> Double {
    let d = a - b
    return max(abs(d.x), max(abs(d.y), abs(d.z)))
  }

  private func light(_ p: SIMD4<Double>) -> Double {
    p.w > 0.01 ? (0.2126 * p.x + 0.7152 * p.y + 0.0722 * p.z) / p.w : 0
  }

  var hasClearCorners: Bool {
    let inset = max(2, width / 40)
    let corners = [
      inset * width + inset, inset * width + width - 1 - inset, (height - 1 - inset) * width + inset,
      (height - 1 - inset) * width + width - 1 - inset,
    ]
    return corners.count { pixel($0).w < 0.1 } >= 3
  }

  /// The color along the top, which a picture's card goes on in.
  var top: CardColor {
    var sum = SIMD4<Double>(repeating: 0)
    for x in 0..<width { sum += pixel(2 * width + x) }
    let mean = sum / Double(width)
    return CardColor(red: mean.x, green: mean.y, blue: mean.z)
  }

  /// The mean of the colors that stand out most, which names the picture better than its average.
  var strongest: CardColor {
    var sum = SIMD4<Double>(repeating: 0)
    var weight = 0.0
    for index in stride(from: 0, to: width * height, by: 5) {
      let p = pixel(index)
      guard p.w > 0.6 else { continue }
      let spread = max(p.x, max(p.y, p.z)) - min(p.x, min(p.y, p.z))
      let w = spread * spread + 0.0004
      sum += p / p.w * w
      weight += w
    }
    guard weight > 0 else { return CardColor(hex: 0x5D6E84) }
    let mean = sum / weight
    return CardColor(red: mean.x, green: mean.y, blue: mean.z)
  }

  /// Takes away a ground of one color, or one that only changes from top to bottom, and returns
  /// its color; nil, changing nothing, for a picture that has no such ground.
  mutating func cutGround() -> CardColor? {
    // Each row's ground is what its two ends agree on.
    var rows: [SIMD4<Double>] = []
    rows.reserveCapacity(height)
    for y in 0..<height {
      let (left, right) = (pixel(y * width + 1), pixel(y * width + width - 2))
      let isLower = y > height * 2 / 3
      if distance(left, right) > 0.06 {
        // A figure often runs off the lower edge; above it the ends have to agree.
        guard isLower, let last = rows.last else { return nil }
        rows.append(last)
      } else {
        if let last = rows.last, distance(last, left) > 0.06 {
          guard isLower else { return nil }
          rows.append(last)
        } else {
          rows.append((left + right) / 2)
        }
      }
    }
    var seen = [Bool](repeating: false, count: width * height)
    var queue: [Int] = []
    for x in 0..<width { queue.append(x) }
    for y in 0..<height { queue += [y * width, y * width + width - 1] }
    for x in 0..<width { queue.append((height - 1) * width + x) }
    var ground = 0
    var next = 0
    var cleared = bytes
    while next < queue.count {
      let index = queue[next]
      next += 1
      guard !seen[index] else { continue }
      seen[index] = true
      let far = distance(pixel(index), rows[index / width])
      // A soft edge: a pixel half figure, half ground keeps half of itself.
      let keep = min(1, max(0, (far - 0.05) / 0.16))
      guard keep < 1 else { continue }
      for part in 0..<4 { cleared[index * 4 + part] = UInt8(Double(bytes[index * 4 + part]) * keep) }
      guard keep < 0.5 else { continue }
      ground += 1
      let (x, y) = (index % width, index / width)
      if x > 0 { queue.append(index - 1) }
      if x < width - 1 { queue.append(index + 1) }
      if y > 0 { queue.append(index - width) }
      if y < height - 1 { queue.append(index + width) }
    }
    let share = Double(ground) / Double(width * height)
    guard share > 0.15, share < 0.92 else { return nil }
    bytes = cleared
    let color = rows[height / 2]
    return CardColor(red: color.x, green: color.y, blue: color.z)
  }

  /// The same picture in white alone: a figure's body is solid with what stands out on it, such as
  /// the eyes, left open; a whole picture keeps its lights and shades as opacity.
  func oneColor(asPicture: Bool) -> FacePixels {
    var middle = 0.5
    if !asPicture {
      var lights: [Double] = []
      for index in stride(from: 0, to: width * height, by: 7) where pixel(index).w > 0.9 {
        lights.append(light(pixel(index)))
      }
      lights.sort()
      if !lights.isEmpty { middle = lights[lights.count / 2] }
    }
    var other = self
    for index in 0..<(width * height) {
      let p = pixel(index)
      var alpha = p.w
      if asPicture {
        alpha *= 0.12 + 0.88 * light(p)
      } else {
        let off = abs(light(p) - middle)
        let cut = min(1, max(0, (off - 0.26) / 0.14))
        alpha *= 1 - cut
      }
      let value = UInt8(min(255, max(0, alpha * 255)))
      for part in 0..<4 { other.bytes[index * 4 + part] = value }
    }
    return other
  }
}
