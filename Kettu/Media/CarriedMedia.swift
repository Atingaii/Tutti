import KettuKit
import SwiftUI
import UniformTypeIdentifiers

/// The pictures and clips a thread carries as base64, by a key of their session, entry and place,
/// so a view and the viewer name them without hashing their bytes. Decoded once, when first shown.
enum CarriedBytes {
  private struct Kept {
    let base64: String
    let mimeType: String
    /// The base64's length in bytes.
    let size: Int
  }

  /// The most base64 kept, in bytes, the oldest let go first, though the one kept last always stays.
  /// A string here shares its storage with the thread it came from while that thread stays, so this
  /// bounds what the threads already let go leave behind.
  private static let keptLimit = 32 * 1024 * 1024
  @MainActor private static var kept: [String: Kept] = [:]
  @MainActor private static var keptOrder: [String] = []
  @MainActor private static var keptSize = 0
  @MainActor private static var files: [String: URL] = [:]
  private static let decoded: NSCache<NSString, NSData> = {
    let cache = NSCache<NSString, NSData>()
    cache.totalCostLimit = 64 * 1024 * 1024
    return cache
  }()

  static func key(sessionId: String, entryId: String, index: Int) -> String { "\(sessionId)/\(entryId)#\(index)" }

  @MainActor static func keep(_ key: String, base64: String, mimeType: String) {
    // The UTF-8 length, which a native string knows without walking it, unlike its count.
    let size = base64.utf8.count
    guard kept[key]?.size != size else { return }
    if let old = kept.updateValue(Kept(base64: base64, mimeType: mimeType, size: size), forKey: key) {
      keptSize -= old.size
      keptOrder.removeAll { $0 == key }
    }
    keptSize += size
    keptOrder.append(key)
    while keptSize > keptLimit, keptOrder.count > 1 {
      let evicted = keptOrder.removeFirst()
      keptSize -= kept.removeValue(forKey: evicted)?.size ?? 0
      decoded.removeObject(forKey: evicted as NSString)
      if let file = files.removeValue(forKey: evicted) {
        let folder = file.deletingLastPathComponent()
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: folder) }
      }
    }
  }

  @MainActor static func data(_ key: String) -> Data? {
    if let data = decoded.object(forKey: key as NSString) { return data as Data }
    guard let kept = kept[key], let data = Data(base64Encoded: kept.base64, options: .ignoreUnknownCharacters) else {
      return nil
    }
    decoded.setObject(data as NSData, forKey: key as NSString, cost: data.count)
    return data
  }

  /// 在后台线程执行 Base64 解码，避免大图/视频在主线程解码引起掉帧。
  @MainActor static func dataAsync(_ key: String) async -> Data? {
    if let data = decoded.object(forKey: key as NSString) { return data as Data }
    guard let base64 = kept[key]?.base64 else { return nil }
    let data = await Task.detached(priority: .userInitiated) {
      Data(base64Encoded: base64, options: .ignoreUnknownCharacters)
    }.value
    guard let data else { return nil }
    decoded.setObject(data as NSData, forKey: key as NSString, cost: data.count)
    return data
  }

  /// The bytes as a file named `name`, for a player or a share that takes a file.
  @MainActor static func file(_ key: String, name: String) -> URL? {
    if let url = files[key], FileManager.default.fileExists(atPath: url.path) { return url }
    guard let data = data(key), let url = try? TemporaryFiles.write(data, name: name) else { return nil }
    files[key] = url
    return url
  }

  /// The file extension a MIME type takes, such as `png` or `m4a`.
  static func fileExtension(_ mimeType: String) -> String? {
    UTType(mimeType: mimeType)?.preferredFilenameExtension
  }
}

/// Files written for a player or a share, each in a folder of its own so it keeps its own name.
nonisolated enum TemporaryFiles {
  static func write(_ data: Data, name: String) throws -> URL {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: name.isEmpty ? "file" : name)
    try data.write(to: file)
    return file
  }
}

extension MediaItem {
  /// A picture or a clip a message or a tool call carries; nil for anything else. A picture the
  /// host keeps is read by its hash.
  @MainActor init?(ref: ContentRef, sessionId: String, entryId: String, index: Int) {
    let key = CarriedBytes.key(sessionId: sessionId, entryId: entryId, index: index)
    switch ref {
    case .image(let mimeType, let data, let blob):
      if let blob {
        source = .blob(sessionId: sessionId, hash: blob)
      } else if let data {
        CarriedBytes.keep(key, base64: data, mimeType: mimeType)
        source = .carried(key: key)
      } else {
        return nil
      }
      kind = .image
      label = "image." + (CarriedBytes.fileExtension(mimeType) ?? "png")
    case .video(let mimeType, let data, _, let name):
      CarriedBytes.keep(key, base64: data, mimeType: mimeType)
      source = .carried(key: key)
      kind = .video
      label = name ?? "video." + (CarriedBytes.fileExtension(mimeType) ?? "mov")
    default:
      return nil
    }
  }
}

extension ToolEntry {
  /// The pictures a tool call carries, by their place in its content.
  var carriedPictures: [(index: Int, ref: ContentRef)] {
    content.enumerated().compactMap { index, content in
      if case .ref(let ref) = content, case .image = ref { (index, ref) } else { nil }
    }
  }

  /// The pictures and clips a call carries, then the files it names: what its row's thumbnails and
  /// the viewer show.
  @MainActor func pictures(projectPath: String, sessionId: String) -> [MediaItem] {
    let carried = content.enumerated().compactMap { index, content -> MediaItem? in
      guard case .ref(let ref) = content else { return nil }
      return MediaItem(ref: ref, sessionId: sessionId, entryId: id, index: index)
    }
    let named = MediaReferences.inTool(self).compactMap {
      MediaItem(path: $0, projectPath: projectPath, sessionId: sessionId)
    }
    return carried + named
  }
}
