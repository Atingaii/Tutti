import ImageIO
import KettuKit
import SwiftUI

/// A picture or video the viewer shows, and where its bytes come from.
struct MediaItem: Identifiable, Hashable {
  enum Source: Hashable {
    /// A file as `media.read` names it: one the session's thread names, or without a session one
    /// of the project's files.
    case file(projectPath: String, path: String, sessionId: String?)
    /// A sent picture, whose bytes the thread keeps.
    case blob(sessionId: String, hash: String)
    /// A picture or a clip the thread carries as base64, kept in `CarriedBytes` under this key.
    case carried(key: String)
  }

  let source: Source
  let kind: MediaKind
  /// The path as the conversation or the file list writes it, or the attachment's name.
  let label: String

  var id: Source { source }

  /// 用于跨路径写法（绝对路径、`file:` URI、相对路径）识别同一文件的规范化键。
  enum CanonicalKey: Hashable {
    case file(projectPath: String, normalizedPath: String, sessionId: String?)
    case blob(sessionId: String, hash: String)
    case carried(key: String)
  }

  var canonicalKey: CanonicalKey {
    switch source {
    case .file(let projectPath, let path, let sessionId):
      .file(
        projectPath: projectPath,
        normalizedPath: MediaReferences.sameFile(path, in: projectPath),
        sessionId: sessionId)
    case .blob(let sessionId, let hash):
      .blob(sessionId: sessionId, hash: hash)
    case .carried(let key):
      .carried(key: key)
    }
  }

  var name: String {
    MediaReferences.displayName(for: label)
  }

  /// The project's file the Files screen can show, when it is one.
  var projectFile: String? {
    if case .file(_, let path, nil) = source { path } else { nil }
  }

  /// A file a conversation or the file list names, when it is a picture or a video.
  init?(path: String, projectPath: String, sessionId: String?) {
    guard let kind = FilePath.mediaKind(path), kind == .image || kind == .video else { return nil }
    source = .file(projectPath: projectPath, path: path, sessionId: sessionId)
    self.kind = kind
    label = path
  }

  /// A picture the user sent, when the thread keeps its bytes.
  init?(attachment: Attachment, sessionId: String) {
    guard attachment.type == "image", let hash = attachment.blob else { return nil }
    source = .blob(sessionId: sessionId, hash: hash)
    kind = .image
    label = attachment.name
  }
}

/// The viewer's items and the one it opens at.
struct MediaTarget: Identifiable {
  let id = UUID()
  var items: [MediaItem]
  var index: Int
}

extension EnvironmentValues {
  /// Where a thread's pictures grow from into the viewer and shrink back to.
  @Entry var mediaZoom: Namespace.ID?
}

extension View {
  /// Marks a picture's thumbnail as where the viewer zooms from.
  @ViewBuilder func mediaZoomSource(_ item: MediaItem) -> some View {
    modifier(MediaZoomSource(item: item))
  }

  /// The viewer grows from the thumbnail it opened at, and a swipe down shrinks it back.
  func mediaZoomTransition(_ target: MediaTarget, in namespace: Namespace.ID) -> some View {
    navigationTransition(.zoom(sourceID: target.items[target.index].source, in: namespace))
  }
}

private struct MediaZoomSource: ViewModifier {
  let item: MediaItem
  @Environment(\.mediaZoom) private var namespace

  func body(content: Content) -> some View {
    if let namespace {
      content.matchedTransitionSource(id: item.source, in: namespace)
    } else {
      content
    }
  }
}

/// Why a picture or video is not shown, said where it would be.
nonisolated enum MediaFailure: LocalizedError, Equatable, Sendable {
  case notFound
  case forbidden
  case notMedia(MediaKind)
  case tooLarge
  case unreadable
  case unsupported

  var errorDescription: String? {
    switch self {
    case .notFound: String(localized: "This file isn't there anymore.")
    case .forbidden: String(localized: "The computer doesn't let this device read this file.")
    case .notMedia(.video): String(localized: "This file isn't a video.")
    case .notMedia(.audio): String(localized: "This file isn't a sound.")
    case .notMedia: String(localized: "This file isn't a picture.")
    case .tooLarge: String(localized: "This picture is too large to show here.")
    case .unreadable: String(localized: "This picture can't be shown here.")
    case .unsupported: String(localized: "This computer can't send pictures to this app yet.")
    }
  }

  /// Whether trying again can help.
  var retries: Bool { self == .notFound }

  init?(_ read: MediaRead, kind: MediaKind) {
    switch read {
    case .granted: return nil
    case .notFound: self = .notFound
    case .forbidden: self = .forbidden
    case .notMedia: self = .notMedia(kind)
    case .unsupported: self = .unsupported
    }
  }
}

/// A picture's bytes, read once and kept a while, so the conversation and the viewer share them.
struct LoadedPicture {
  let data: Data
  let image: UIImage
  /// From the host's answer; a sent picture has none.
  let media: MediaFile?
}

/// A picture decoded no larger than it is drawn. Its image measures what the whole picture does,
/// so it lays out as the whole one would; `pixels` is the whole picture's size, turned upright.
struct FittedPicture {
  let image: UIImage
  let pixels: CGSize
  /// From the host's answer; a sent picture has none.
  let media: MediaFile?
}

enum MediaLoading {
  /// The largest picture read whole; a larger one is not shown.
  static let pictureLimit = 32 * 1024 * 1024

  private final class Kept {
    let data: Data
    let media: MediaFile?

    init(data: Data, media: MediaFile?) {
      self.data = data
      self.media = media
    }
  }

  private static let cache: NSCache<NSString, Kept> = {
    let cache = NSCache<NSString, Kept>()
    cache.totalCostLimit = 96 * 1024 * 1024
    return cache
  }()

  /// Thumbnails decoded at the size they are drawn, by host, item and size, up to 16 MB of them.
  private static let thumbnails: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.totalCostLimit = 16 * 1024 * 1024
    return cache
  }()

  /// A picture in one read: the whole file, or a sent picture's bytes.
  static func picture(_ item: MediaItem, host: HostModel) async throws -> LoadedPicture {
    let (data, media) = try await bytes(item, host: host)
    if let svg = svgSource(data, media: media, label: item.label) {
      guard let rendered = await BlockRenderer.shared.renderSvg(svg) else { throw MediaFailure.unreadable }
      return LoadedPicture(data: data, image: rendered.image, media: media)
    }
    // Decoded off the main thread and ready to draw, so a large picture does not hold up the screen.
    let image = await Task.detached(priority: .userInitiated) {
      UIImage(data: data)?.preparingForDisplay()
    }.value
    guard let image else { throw MediaFailure.unreadable }
    return LoadedPicture(data: data, image: image, media: media)
  }

  /// A thumbnail that fills `size` points, decoded from the picture's bytes at that size rather
  /// than whole; the viewer still decodes the picture itself.
  static func thumbnail(_ item: MediaItem, host: HostModel, filling size: CGSize, scale: CGFloat) async throws
    -> UIImage
  {
    let key = thumbnailKey(item, host: host, size: size, scale: scale)
    if let kept = thumbnails.object(forKey: key) { return kept }
    let (data, media) = try await bytes(item, host: host)
    if let svg = svgSource(data, media: media, label: item.label) {
      guard let rendered = await BlockRenderer.shared.renderSvg(svg) else { throw MediaFailure.unreadable }
      if let picture = rendered.image.cgImage {
        thumbnails.setObject(rendered.image, forKey: key, cost: picture.bytesPerRow * picture.height)
      }
      return rendered.image
    }
    let pixels = CGSize(width: size.width * scale, height: size.height * scale)
    let image = await Task.detached(priority: .userInitiated) {
      downsampled(data, filling: pixels, scale: scale)
    }.value
    guard let image, let picture = image.cgImage else { throw MediaFailure.unreadable }
    thumbnails.setObject(image, forKey: key, cost: picture.bytesPerRow * picture.height)
    return image
  }

  /// A picture decoded to fit within `size` points rather than whole, for a conversation that draws
  /// it no larger; the viewer still decodes the picture itself.
  static func picture(_ item: MediaItem, host: HostModel, fitting size: CGSize, scale: CGFloat) async throws
    -> FittedPicture
  {
    let (data, media) = try await bytes(item, host: host)
    if let svg = svgSource(data, media: media, label: item.label) {
      guard let rendered = await BlockRenderer.shared.renderSvg(svg) else { throw MediaFailure.unreadable }
      return FittedPicture(image: rendered.image, pixels: rendered.size, media: media)
    }
    let pixels = CGSize(width: size.width * scale, height: size.height * scale)
    let fitted = await Task.detached(priority: .userInitiated) {
      downsampled(data, fitting: pixels)
    }.value
    guard let fitted else { throw MediaFailure.unreadable }
    return FittedPicture(image: fitted.image, pixels: fitted.pixels, media: media)
  }

  /// The thumbnail already decoded, so a row drawn again shows it at once.
  static func keptThumbnail(_ item: MediaItem, host: HostModel, filling size: CGSize, scale: CGFloat) -> UIImage? {
    thumbnails.object(forKey: thumbnailKey(item, host: host, size: size, scale: scale))
  }

  /// 近期媒体可用性探测缓存（带短 TTL），使聊天静默探测的结果可直接复用于全屏查看器。
  private struct ProbeEntry {
    let availability: MediaAvailability
    let recordedAt: ContinuousClock.Instant
  }

  private struct ProbeKey: Hashable {
    let hostId: String
    let key: MediaItem.CanonicalKey
  }

  private static let probeTTL: Duration = .seconds(60)
  private static var availabilityCache: [ProbeKey: ProbeEntry] = [:]

  static func recordAvailability(_ availability: MediaAvailability, for item: MediaItem, host: HostModel) {
    guard availability != .unknown else { return }
    let key = ProbeKey(hostId: host.id, key: item.canonicalKey)
    availabilityCache[key] = ProbeEntry(availability: availability, recordedAt: .now)
  }

  static func cachedAvailability(for item: MediaItem, host: HostModel) -> MediaAvailability? {
    let key = ProbeKey(hostId: host.id, key: item.canonicalKey)
    guard let entry = availabilityCache[key] else { return nil }
    if entry.recordedAt.duration(to: .now) > probeTTL {
      availabilityCache.removeValue(forKey: key)
      return nil
    }
    return entry.availability
  }

  static func invalidateAvailability(for item: MediaItem, host: HostModel) {
    availabilityCache.removeValue(forKey: ProbeKey(hostId: host.id, key: item.canonicalKey))
  }

  static func knownGoneKeys(in items: [MediaItem], host: HostModel) -> Set<MediaItem.CanonicalKey> {
    var gone = Set<MediaItem.CanonicalKey>()
    for item in items where cachedAvailability(for: item, host: host) == .gone {
      gone.insert(item.canonicalKey)
    }
    return gone
  }

  /// Lets go of the pictures' bytes and thumbnails, as under memory pressure.
  static func trimMemory() {
    cache.removeAllObjects()
    thumbnails.removeAllObjects()
    availabilityCache.removeAll()
  }

  private static func thumbnailKey(_ item: MediaItem, host: HostModel, size: CGSize, scale: CGFloat) -> NSString {
    "\(host.id)\n\(item.id)\n\(size.width)x\(size.height)@\(scale)" as NSString
  }

  /// The picture's bytes in one read, kept a while so the thumbnails and the viewer share them.
  private static func bytes(_ item: MediaItem, host: HostModel) async throws -> (data: Data, media: MediaFile?) {
    let key = "\(host.id)\n\(item.id)" as NSString
    if let kept = cache.object(forKey: key) { return (kept.data, kept.media) }
    let data: Data
    let media: MediaFile?
    switch item.source {
    case .file(let projectPath, let path, let sessionId):
      let read = try await host.client.readMediaWithFallback(
        projectPath: projectPath, path: path, sessionId: sessionId, length: pictureLimit)
      recordAvailability(MediaAvailability(read), for: item, host: host)
      guard case .granted(let file, _, _, let bytes) = read else {
        throw MediaFailure(read, kind: .image) ?? .unreadable
      }
      guard file.size <= bytes.count else { throw MediaFailure.tooLarge }
      data = bytes
      media = file
    case .blob(let sessionId, let hash):
      data = try await host.client.blob(sessionId, hash: hash).bytes
      media = nil
    case .carried(let key):
      guard let bytes = await CarriedBytes.dataAsync(key) else { throw MediaFailure.unreadable }
      data = bytes
      media = nil
    }
    cache.setObject(Kept(data: data, media: media), forKey: key, cost: data.count)
    return (data, media)
  }

  /// Returns the SVG markup string when the payload is an SVG image that ImageIO cannot decode.
  private nonisolated static func svgSource(_ data: Data, media: MediaFile?, label: String) -> String? {
    let isSvgMime = media?.mimeType.lowercased() == "image/svg+xml"
    let isSvgName = label.lowercased().hasSuffix(".svg")
    guard isSvgMime || isSvgName, let text = String(data: data, encoding: .utf8),
      text.range(of: "<svg", options: .caseInsensitive) != nil
    else { return nil }
    return text
  }

  /// The picture scaled down to cover `pixels`, turned upright, without decoding it whole; nil for
  /// bytes that are no picture.
  private nonisolated static func downsampled(_ data: Data, filling pixels: CGSize, scale: CGFloat) -> UIImage? {
    let picture = decoded(data) { size in min(1, max(pixels.width / size.width, pixels.height / size.height)) }
    return picture.map { UIImage(cgImage: $0.image, scale: scale, orientation: .up) }
  }

  /// The picture scaled down to fit within `pixels`, turned upright, without decoding it whole, with
  /// the whole picture's size; nil for bytes that are no picture.
  private nonisolated static func downsampled(_ data: Data, fitting pixels: CGSize) -> (
    image: UIImage, pixels: CGSize
  )? {
    let fit = { (size: CGSize) in min(1, pixels.width / size.width, pixels.height / size.height) }
    guard let picture = decoded(data, scaling: fit) else { return nil }
    let size = picture.size
    // A scale below 1 gives it the whole picture's size in points, as a picture decoded whole has.
    let scale = CGFloat(max(picture.image.width, picture.image.height)) / max(size.width, size.height)
    return (UIImage(cgImage: picture.image, scale: scale, orientation: .up), size)
  }

  /// The picture decoded at the share of its size `scaling` gives for its upright size, turned
  /// upright, with that size in pixels; nil for bytes that are no picture.
  private nonisolated static func decoded(_ data: Data, scaling: (CGSize) -> CGFloat) -> (
    image: CGImage, size: CGSize
  )? {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, options),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
      let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
      width > 0, height > 0
    else { return nil }
    // Orientations 5 to 8 turn the picture a quarter, which swaps its sides on screen.
    let turned = ((properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) >= 5
    let size = turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    let maxPixelSize = max(1, Int((max(width, height) * scaling(size)).rounded(.up)))
    let thumbnail =
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
      ] as CFDictionary
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail) else { return nil }
    return (image, size)
  }

  /// A file named as the picture's own name, to share it as the file itself.
  nonisolated static func shareable(_ data: Data, name: String) throws -> URL {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: name.isEmpty ? "picture" : name)
    try data.write(to: file)
    return file
  }

  /// 后台写入用于分享的临时图片文件，避免主线程同步写最大 32MB 大文件。
  static func shareableAsync(_ picture: LoadedPicture, name: String) async throws -> URL {
    let data = picture.data
    return try await Task.detached(priority: .utility) {
      try shareable(data, name: name)
    }.value
  }
}

extension SessionModel {
  /// The pictures and videos of the conversation in its order, folded ones too: what the user
  /// sent, what each reply names or carries and what each tool call carries or names.
  var conversationMedia: [MediaItem] {
    guard let thread, let projectPath = folder ?? projectPath ?? session?.projectPath else { return [] }
    var items: [MediaItem] = []
    for entry in thread.entries {
      switch entry {
      case .user(let user):
        items += user.content.attachments.compactMap { MediaItem(attachment: $0, sessionId: id) }
        for (index, content) in user.content.enumerated() {
          guard case .ref(let ref) = content,
            let item = MediaItem(ref: ref, sessionId: id, entryId: user.id, index: index)
          else { continue }
          items.append(item)
        }
      case .agent(let agent):
        items += MediaReferences.inMarkdown(agent.markdown).compactMap {
          MediaItem(path: $0, projectPath: projectPath, sessionId: id)
        }
        items += agent.attachments.enumerated().compactMap {
          MediaItem(ref: $0.element, sessionId: id, entryId: agent.id, index: $0.offset)
        }
      case .tool(let tool):
        items += tool.pictures(projectPath: projectPath, sessionId: id)
      default: break
      }
    }
    return MediaViewerOrder.deduplicate(items, key: \.canonicalKey)
  }

  /// Opens the viewer at an item, with the rest of the conversation's to swipe through.
  func view(_ item: MediaItem) {
    let media = conversationMedia
    let gone = MediaLoading.knownGoneKeys(in: media, host: host)
    let target = MediaViewerOrder.targetList(
      conversationItems: media, selected: item, key: \.canonicalKey, knownGoneKeys: gone)
    viewing = MediaTarget(items: target.items, index: target.index)
  }
}

extension [UserContent] {
  /// The attachments a message carries, in order.
  var attachments: [Attachment] {
    compactMap { if case .ref(.attachment(let attachment)) = $0 { attachment } else { nil } }
  }
}
