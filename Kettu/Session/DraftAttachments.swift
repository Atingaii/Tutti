import AVFoundation
import ImageIO
import KettuKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// The pictures and files that go with a draft, each added on the host as it is picked: a
/// session's composer holds one, and New session one for the host it starts on.
@Observable
final class DraftAttachments {
  /// In the order they were added.
  private(set) var items: [DraftAttachment] = [] {
    didSet { changed?() }
  }
  /// The names of attachments that left with a message still on its way, which may come back, so
  /// what is added meanwhile is numbered past them.
  @ObservationIgnored var namesOut: [String] = []
  /// Weak, since a session's model holds these and the host holds the model.
  @ObservationIgnored private(set) weak var host: HostModel?
  /// Told whenever what the draft holds changes, so a session can keep it on disk.
  @ObservationIgnored var changed: (() -> Void)?
  /// Writes the draft to disk, after which an uploaded share's local copy can go. New session has
  /// none: its page does both itself.
  @ObservationIgnored var persistNow: (() async -> Void)?
  @ObservationIgnored let shareStore = PendingShareStore.appGroup
  /// The names of shared files left out for being over the limit.
  private(set) var overflows: [String] = []
  /// Waits for the host to connect, to upload the shared files waiting for it.
  @ObservationIgnored private var waitTask: Task<Void, Never>?
  @ObservationIgnored private var retries: [UUID: Int] = [:]
  /// The tiles put back from a saved draft that the host has not said it still holds.
  @ObservationIgnored private var unconfirmed: Set<UUID> = []
  /// A draft this device keeps on disk, whose attachments the host keeps for it when this goes.
  private let kept: Bool

  init(host: HostModel, kept: Bool = false) {
    self.host = host
    self.kept = kept
  }

  isolated deinit {
    waitTask?.cancel()
    // Left unsent, as when New sub-session is closed: the host keeps a record until it is removed.
    guard !kept, let client = host?.client else { return }
    let ids = items.compactMap(\.record?.id)
    if !ids.isEmpty { Task { for id in ids { try? await client.removeAttachment(id) } } }
  }

  var shareKeys: Set<String> { Set(items.compactMap(\.shareKey)) }
  var uploadedShareKeys: Set<String> { Set(items.filter(\.isReady).compactMap(\.shareKey)) }
  var uploadedShares: [SharedFile] { items.filter(\.isReady).compactMap(\.shared) }
  var hasWaiting: Bool { items.contains(where: \.isWaiting) }

  var isEmpty: Bool { items.isEmpty }

  /// Every one is added on the host, so the draft can go.
  var isReady: Bool { items.allSatisfy(\.isReady) }

  /// The host takes uploads, and the draft has room for more.
  var canAttach: Bool {
    guard let host else { return false }
    return host.carriesBytes && host.state.isConnected && room > 0
  }

  var room: Int { max(0, AttachmentLimits.count - items.count) }

  /// The session's terminals, tabs and devices the draft mentions, by the word the text holds for
  /// each, such as `@terminal:1a2b3c4d`; mentioning one lets the agent use it.
  private(set) var surfaces: [(token: String, ref: ContentRef)] = [] {
    didSet { changed?() }
  }

  /// The added ones as a message's content.
  var content: [UserContent] {
    items.compactMap(\.record).map { .ref(.attachment($0)) } + surfaces.map { .ref($0.ref) }
  }

  /// Empties the draft once its message went, which holds the host's records now.
  func sent() {
    let uploaded = uploadedShares
    if !uploaded.isEmpty { finishShares(uploaded) }
    items = []
    surfaces = []
    overflows = []
  }

  /// What a message took out of the draft, to put back if it does not go.
  struct Taken {
    fileprivate let items: [DraftAttachment]
    fileprivate let surfaces: [(token: String, ref: ContentRef)]

    /// Nothing taken, for a message that leaves the attachments in the box.
    static var empty: Taken { Taken(items: [], surfaces: []) }

    /// As the message's content, as `content` gives it.
    var content: [UserContent] {
      items.compactMap(\.record).map { .ref(.attachment($0)) } + surfaces.map { .ref($0.ref) }
    }

    /// The host's records it holds, to remove there when its message is dropped.
    var records: [String] { items.compactMap(\.record?.id) }

    /// The full host attachment records held in this snapshot.
    var attachmentRecords: [Attachment] { items.compactMap(\.record) }

    /// The uploaded shared files carried by this snapshot so a completed send can remove local copies.
    var uploadedShares: [SharedFile] { items.filter(\.isReady).compactMap(\.shared) }

    /// `@file` mention tokens keyed by host record id.
    var mentionsByRecordId: [String: String] {
      var result: [String: String] = [:]
      for item in items {
        guard let id = item.record?.id, let mention = item.mention else { continue }
        result[id] = mention
      }
      return result
    }

    /// Original pasted-text contents keyed by host record id.
    var pastedByRecordId: [String: String] {
      var result: [String: String] = [:]
      for item in items {
        guard let id = item.record?.id, let pasted = item.pasted else { continue }
        result[id] = pasted
      }
      return result
    }

    /// What a saved draft keeps of it, as `saved` gives the draft's.
    var saved: (items: [SessionDraft.Item], surfaces: [SessionDraft.Surface]) {
      DraftAttachments.saved(items, surfaces)
    }

    /// What a held message took, as a saved draft kept it.
    init(saved items: [SessionDraft.Item], surfaces: [SessionDraft.Surface]) {
      self.init(items: items.map(DraftAttachment.init(saved:)), surfaces: surfaces.map { ($0.token, $0.ref) })
    }

    fileprivate init(items: [DraftAttachment], surfaces: [(token: String, ref: ContentRef)]) {
      self.items = items
      self.surfaces = surfaces
    }
  }

  /// Takes attachments from the draft for a message according to `disposition`, keeping unsent
  /// tray attachments in the composer when `disposition` is `.preserveTrayAttachments`.
  func take(disposition: PermissionDenyAttachmentDisposition = .takeAll) -> Taken {
    let (keptItems, takenItems) = PermissionDenyPlan.partitionAttachments(
      items,
      disposition: disposition,
      isMention: { $0.mention != nil }
    )
    let takenSurfaces = surfaces
    // A message is on its way: the note about files left out has been seen.
    overflows = []
    if !takenItems.isEmpty {
      items = keptItems
    }
    if !takenSurfaces.isEmpty {
      surfaces = []
    }
    return Taken(items: takenItems, surfaces: takenSurfaces)
  }

  /// Puts back what a message that did not go took, ahead of what was added since.
  func putBack(_ taken: Taken) {
    if !taken.items.isEmpty {
      items = taken.items + items.filter { item in !taken.items.contains { $0.id == item.id } }
    }
    if !taken.surfaces.isEmpty {
      surfaces = taken.surfaces + surfaces.filter { surface in !taken.surfaces.contains { $0.token == surface.token } }
    }
  }

  /// Prepends host-held attachments and surface references from a rewound or edited queued message
  /// ahead of what the composer already holds, deduplicating by record id and token.
  func prependRestored(
    attachments restored: [Attachment],
    surfaces restoredSurfaces: [ContentRef],
    mentions: [String: String] = [:],
    pasted: [String: String] = [:]
  ) {
    if !restored.isEmpty {
      let existingIds = Set(items.compactMap(\.record?.id))
      var seen = existingIds
      var added: [DraftAttachment] = []
      for record in restored where seen.insert(record.id).inserted {
        var tile = DraftAttachment(record: record)
        tile.mention = mentions[record.id]
        tile.pasted = pasted[record.id]
        added.append(tile)
      }
      if !added.isEmpty {
        items = Array((added + items).prefix(AttachmentLimits.count))
      }
    }
    if !restoredSurfaces.isEmpty {
      var seenTokens = Set(surfaces.map(\.token))
      var addedSurfaces: [(token: String, ref: ContentRef)] = []
      for ref in restoredSurfaces {
        guard let token = Self.surfaceToken(for: ref), seenTokens.insert(token).inserted else { continue }
        addedSurfaces.append((token, ref))
      }
      if !addedSurfaces.isEmpty {
        surfaces = addedSurfaces + surfaces
      }
    }
  }

  /// Replaces the draft's attachments and surface references with what Put back restored, reusing
  /// matching tiles, preserving items and mentions added after `snapshot` was captured, and
  /// releasing only dropped unsent uploads.
  func replaceRestored(
    attachments restored: [Attachment],
    surfaces restoredSurfaces: [ContentRef],
    preserving snapshot: PutBackDraftSnapshot? = nil
  ) {
    let attachmentIdsAtStart = snapshot?.attachmentIds ?? Set(items.map(\.id))
    let surfaceTokensAtStart = snapshot?.surfaceTokens ?? Set(surfaces.map(\.token))

    let mergedAttachments = Rewind.reconcilePutBackAttachments(
      restored: restored,
      current: items,
      attachmentIdsAtStart: attachmentIdsAtStart,
      limit: AttachmentLimits.count,
      itemId: \.id,
      recordOf: \.record,
      makeItem: DraftAttachment.init(record:)
    )
    if let client = host?.client, !mergedAttachments.droppedUnsentRecordIds.isEmpty {
      let droppedUnsent = mergedAttachments.droppedUnsentRecordIds
      Task {
        for id in droppedUnsent { try? await client.removeAttachment(id) }
      }
    }
    items = mergedAttachments.items

    surfaces = Rewind.reconcilePutBackSurfaces(
      restored: restoredSurfaces,
      current: surfaces,
      surfaceTokensAtStart: surfaceTokensAtStart,
      tokenForRef: Self.surfaceToken(for:)
    )
  }

  /// What a saved draft keeps: the attachments the host holds, without their bytes, and the
  /// mentions of terminals, tabs and devices.
  var saved: (items: [SessionDraft.Item], surfaces: [SessionDraft.Surface]) { Self.saved(items, surfaces) }

  fileprivate static func saved(_ items: [DraftAttachment], _ surfaces: [(token: String, ref: ContentRef)]) -> (
    items: [SessionDraft.Item], surfaces: [SessionDraft.Surface]
  ) {
    (
      items.compactMap { item in
        item.record.map { SessionDraft.Item(attachment: $0, mention: item.mention, shareKey: item.shareKey) }
      },
      surfaces.map { SessionDraft.Surface(token: $0.token, ref: $0.ref) }
    )
  }

  /// Puts back what a saved draft held, each attachment as the host held it then, until
  /// `confirmRestored` asks whether it still does.
  func restore(_ draft: SessionDraft) {
    let tiles = draft.items.map(DraftAttachment.init(saved:))
    unconfirmed = Set(tiles.map(\.id))
    items = tiles
    surfaces = draft.surfaces.map { ($0.token, $0.ref) }
  }

  /// Asks the connected host which of a saved draft's attachments it still holds, which keeps
  /// them there from now; the others say they are gone, to be removed and added again.
  func confirmRestored() async {
    guard let host, host.state.isConnected, !unconfirmed.isEmpty else { return }
    let asked = items.filter { unconfirmed.contains($0.id) }
    unconfirmed = []
    let ids = asked.compactMap(\.record?.id)
    guard !ids.isEmpty else { return }
    do {
      let held = Set(try await host.client.heldAttachments(ids))
      for tile in asked where tile.record.map({ !held.contains($0.id) }) == true {
        fail(tile.id, message: String(localized: "It's no longer on \(host.displayName). Remove it and add it again."))
      }
    } catch {
      // Asked again the next time the session is shown.
      unconfirmed.formUnion(asked.map(\.id))
    }
  }

  /// Mentions a terminal, tab or device of the session; the text holds `token` for it.
  func attachSurface(_ ref: ContentRef, token: String) {
    guard !surfaces.contains(where: { $0.token == token }) else { return }
    surfaces.append((token, ref))
  }

  /// How the text mentions a terminal, tab or device, as the desktop writes it: its kind and
  /// enough of its id, since a name with spaces would end the mention.
  static func surfaceToken(kind: String, id: String) -> String {
    "@\(kind):" + SessionBrowserTab.shortId(for: id)
  }

  /// The mention token for a terminal, browser page, device, or plugin reference, or nil for other refs.
  static func surfaceToken(for ref: ContentRef) -> String? {
    ref.surfaceMentionToken
  }

  /// Adds a picture from the photo library or the camera as "Image 1", "Image 2", its tile at once
  /// and its bytes once `load` has them.
  func attachImage(_ load: @escaping @Sendable () async throws -> Data) {
    let name = String(localized: "Image \(nextImageNumber)")
    let tile = DraftAttachment(name: name, kind: .image)
    items.append(tile)
    Task {
      do {
        let data = try await load()
        await addImage(tile.id, data, name: name)
      } catch {
        fail(tile.id, error)
      }
    }
  }

  /// Adds a file from Files or a staged temporary export under its own name: a picture as a
  /// picture, text as text, and any other file (including video) as a file, which the host keeps
  /// and gives the agent a link to. When `cleanupDirectory` is set, that temporary directory is
  /// removed once reading finishes or fails.
  func attachFile(_ url: URL, cleanupDirectory: URL? = nil) {
    let name = url.lastPathComponent
    let picture = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    let video = !picture && PhotoLibraryAttachment.isVideoFileName(name)
    let tile = DraftAttachment(name: name, kind: picture ? .image : (video ? .video : .file))
    items.append(tile)
    Task {
      defer {
        if let cleanupDirectory {
          try? FileManager.default.removeItem(at: cleanupDirectory)
        }
      }
      await uploadFile(
        tileId: tile.id,
        url: url,
        name: name,
        picture: picture,
        video: video,
        cleanupDirectory: cleanupDirectory
      )
    }
  }

  /// Adds a video picked from the photo library, showing an `.adding` tile while Photos exports it
  /// to a temporary file, then routing the staged URL through the same size-checked upload pipeline
  /// as `attachFile(_:)` and removing its temporary directory once read or failed.
  func attachVideo(
    contentTypes: [UTType],
    _ load: @escaping @Sendable (_ fallbackBaseName: String) async throws -> PhotoLibraryVideoOutcome
  ) {
    let fallbackBaseName = String(localized: "Video \(nextVideoNumber)")
    let placeholderName = PhotoLibraryAttachment.defaultVideoFileName(
      baseName: fallbackBaseName,
      contentTypes: contentTypes
    )
    let tile = DraftAttachment(name: placeholderName, kind: .video)
    items.append(tile)
    Task {
      do {
        let outcome = try await load(fallbackBaseName)
        switch outcome {
        case .staged(let staged):
          defer { staged.cleanup() }
          guard items.contains(where: { $0.id == tile.id }) else { return }
          let name = staged.url.lastPathComponent
          update(tile.id) { $0.name = name }
          await uploadFile(
            tileId: tile.id,
            url: staged.url,
            name: name,
            picture: false,
            video: true,
            cleanupDirectory: staged.directory
          )
        case .tooLarge(let fileName, _):
          if !fileName.isEmpty {
            update(tile.id) { $0.name = fileName }
          }
          fail(tile.id, message: RemoteChannel.tooLarge)
        case .unreadable:
          fail(tile.id, message: String(localized: "This video can't be read."))
        case .failed(let message):
          fail(tile.id, message: message)
        }
      } catch is CancellationError {
        remove(tile.id)
      } catch {
        fail(tile.id, error)
      }
    }
  }

  /// The host can read a file of the project an `@` mention names, and the draft has room for it.
  var canMention: Bool {
    guard let host else { return false }
    return host.state.isConnected && room > 0
  }

  /// Keep the short name until a second path would share the same removal token.
  func mentionName(for row: MentionRow) -> String {
    let used = Set(mentionTokens)
    guard used.contains("@" + row.name) else { return row.name }
    var name = row.path + (row.folder ? "/" : "")
    while used.contains("@" + name) { name = "./" + name }
    return name
  }

  /// Adds a file or folder of the project that an `@` mention chose, by its path in the project;
  /// the host reads it. Its tile stays out of the tray, since the mention in the text stands for it.
  func attachMention(projectPath: String, path: String, folder: Bool, token: String) {
    guard let host else { return }
    var tile = DraftAttachment(name: FilePath.name(path), kind: folder ? .folder : .file)
    tile.mention = token
    items.append(tile)
    Task {
      do {
        added(tile.id, try await host.client.addProjectAttachment(projectPath: projectPath, path: path))
      } catch {
        fail(tile.id, error)
      }
    }
  }

  /// Removes the mentions whose words are no longer in `text`.
  func keepMentions(in text: String) {
    for item in items {
      guard let token = item.mention, PlainTextEditor.references([token], in: text).isEmpty else { continue }
      remove(item.id)
    }
    surfaces.removeAll { PlainTextEditor.references([$0.token], in: text).isEmpty }
  }

  /// The words of the mentions, as the text holds them.
  var mentionTokens: [String] { items.compactMap(\.mention) + surfaces.map(\.token) }

  /// Adds a long paste as "Pasted text 1", "Pasted text 2", as the desktop does past 10,000
  /// characters; false when the host takes no uploads, and the paste goes in as text.
  func attachPastedText(_ text: String) -> Bool {
    guard let host, host.carriesBytes, room > 0 else { return false }
    let name = String(localized: "Pasted text \(nextNumber(of: "Pasted text"))")
    var tile = DraftAttachment(name: name, kind: .text)
    tile.pasted = text
    items.append(tile)
    Task {
      do {
        let record = try await host.client.addAttachment(
          bytes: Data(text.utf8), mimeType: "text/plain", name: name, thumb: nil)
        added(tile.id, record)
      } catch {
        fail(tile.id, error)
      }
    }
    return true
  }

  /// Adds what was shared from another app: a waiting tile at once, uploaded once the host is
  /// connected.
  func addShared(_ files: [SharedFile]) {
    guard !files.isEmpty else { return }
    let existing = shareKeys
    for file in files where !existing.contains(file.shareKey) {
      let name = file.url.lastPathComponent
      guard room > 0 else {
        shareStore?.markFilesOverflow(file.shareId, indices: [file.fileIndex])
        overflows.append(name)
        continue
      }
      let picture =
        file.kind == .image || UTType(filenameExtension: file.url.pathExtension)?.conforms(to: .image) == true
      let video = !picture && PhotoLibraryAttachment.isVideoFileName(name)
      var tile = DraftAttachment(name: name, kind: picture ? .image : (video ? .video : .file))
      tile.status = .waiting
      tile.shareKey = file.shareKey
      tile.shared = file
      items.append(tile)
      if picture {
        let tileId = tile.id
        let fileURL = file.url
        Task { [weak self] in
          let thumb = await Task.detached(priority: .utility) { Self.imageThumbnail(at: fileURL) }.value
          guard let thumb else { return }
          self?.update(tileId) { if $0.thumb == nil { $0.thumb = thumb } }
        }
      }
    }
    uploadShared()
  }

  /// Generates a small upright thumbnail directly from a local image URL without loading full bytes.
  private nonisolated static func imageThumbnail(at url: URL) -> UIImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: AttachmentLimits.thumbSide,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map(UIImage.init(cgImage:))
  }

  /// Marks shared files done, which deletes their local copies.
  func finishShares(_ files: [SharedFile]) {
    for file in files { shareStore?.markFileCompleted(file.shareId, index: file.fileIndex) }
  }

  /// Uploads the waiting shared files now, or once the host connects.
  private func uploadShared() {
    guard let host, hasWaiting else { return }
    guard host.state.isConnected else {
      guard waitTask == nil else { return }
      // The stream alone, so waiting does not keep a removed host alive.
      let updates = host.updates()
      waitTask = Task { [weak self] in
        for await update in updates {
          if case .connected = update { break }
          if case .resumed = update { break }
        }
        guard !Task.isCancelled else { return }
        self?.waitTask = nil
        self?.uploadShared()
      }
      return
    }
    guard host.carriesBytes else {
      for tile in items where tile.isWaiting {
        fail(tile.id, message: String(localized: "Update Tutti on \(host.displayName) to attach files."))
      }
      return
    }
    for tile in items where tile.isWaiting {
      guard let url = tile.shared?.url else { continue }
      update(tile.id) { $0.status = .adding }
      Task { [weak self] in
        await self?.uploadFile(
          tileId: tile.id, url: url, name: tile.name, picture: tile.kind == .image, video: tile.kind == .video,
          cleanupDirectory: nil)
        // It failed in a way worth another try.
        guard self?.hasWaiting == true else { return }
        try? await Task.sleep(for: .seconds(2))
        self?.uploadShared()
      }
    }
  }

  func remove(_ id: UUID) {
    guard let index = items.firstIndex(where: { $0.id == id }) else { return }
    let removed = items.remove(at: index)
    if let file = removed.shared { finishShares([file]) }
    // The host keeps a record until it is sent or removed.
    if let record = removed.record, let client = host?.client { Task { try? await client.removeAttachment(record.id) } }
  }

  /// Removes every one, on the host too.
  func removeAll() {
    items.map(\.id).forEach(remove)
    overflows = []
  }

  /// One past the highest "Image N" the draft holds.
  private var nextImageNumber: Int { nextNumber(of: "Image") }

  /// One past the highest "Video N.<ext>" the draft holds.
  private var nextVideoNumber: Int {
    let numbers = (items.map(\.name) + namesOut).compactMap { name -> Int? in
      let base = (name as NSString).deletingPathExtension
      guard let last = base.split(separator: " ").last, let number = Int(last) else { return nil }
      return base == String(localized: "Video \(number)") ? number : nil
    }
    return (numbers.max() ?? 0) + 1
  }

  /// One past the highest "Image N" or "Pasted text N" the draft holds.
  private func nextNumber(of kind: String) -> Int {
    let numbers = (items.map(\.name) + namesOut).compactMap { held -> Int? in
      guard let last = held.split(separator: " ").last, let number = Int(last) else { return nil }
      let name = kind == "Image" ? String(localized: "Image \(number)") : String(localized: "Pasted text \(number)")
      return held == name ? number : nil
    }
    return (numbers.max() ?? 0) + 1
  }

  /// Reads a file from disk with size pre-checking and bounded bytes, extracts a best-effort
  /// first-frame thumbnail for videos, and uploads it to the host.
  private func uploadFile(
    tileId: UUID,
    url: URL,
    name: String,
    picture: Bool,
    video: Bool,
    cleanupDirectory: URL?
  ) async {
    do {
      if picture {
        let data = try await Task.detached(priority: .userInitiated) {
          defer {
            if let cleanupDirectory {
              try? FileManager.default.removeItem(at: cleanupDirectory)
            }
          }
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          return try AttachmentFile.readBoundedBytes(at: url, maxBytes: ByteStreams.maxUpload)
        }.value
        return await addImage(tileId, data, name: name)
      }

      let loaded = try await Task.detached(priority: .userInitiated) {
        defer {
          if let cleanupDirectory {
            try? FileManager.default.removeItem(at: cleanupDirectory)
          }
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try AttachmentFile.readBoundedBytes(at: url, maxBytes: ByteStreams.maxUpload)
        let thumb = video ? await Self.videoThumbnail(at: url) : nil
        return (data, thumb)
      }.value

      guard items.contains(where: { $0.id == tileId }) else { return }
      if let thumb = loaded.1 {
        update(tileId) { $0.thumb = thumb }
      }
      guard let host else { return }
      let mimeType = AttachmentFile.mimeType(loaded.0, name: name)
      let record = try await host.client.addAttachment(bytes: loaded.0, mimeType: mimeType, name: name, thumb: nil)
      added(tileId, record)
    } catch AttachmentFile.ReadFailure.tooLarge {
      fail(tileId, message: RemoteChannel.tooLarge)
    } catch {
      fail(tileId, error)
    }
  }

  /// Extracts a small upright first frame for a local video file; returns `nil` on any failure.
  private nonisolated static func videoThumbnail(at url: URL) async -> UIImage? {
    let asset = AVURLAsset(url: url)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(
      width: AttachmentLimits.thumbSide,
      height: AttachmentLimits.thumbSide
    )
    guard let frame = try? await generator.image(at: .zero).image else { return nil }
    return UIImage(cgImage: frame)
  }

  /// Scaled and thumbnailed as the desktop does, then uploaded.
  private func addImage(_ id: UUID, _ data: Data, name: String) async {
    do {
      let prepared = try await Task.detached(priority: .userInitiated) { try AttachmentImage.prepare(data) }.value
      update(id) {
        $0.thumb = DraftAttachment.image(dataURL: prepared.thumb)
        $0.picture = prepared.bytes
      }
      guard let host else { return }
      let record = try await host.client.addAttachment(
        bytes: prepared.bytes, mimeType: prepared.mimeType, name: name, thumb: prepared.thumb)
      added(id, record)
    } catch {
      fail(id, error)
    }
  }

  private func added(_ id: UUID, _ record: Attachment) {
    // Removed while it was being added: the host's record goes too.
    guard let tile = items.first(where: { $0.id == id }) else {
      if let client = host?.client { Task { try? await client.removeAttachment(record.id) } }
      return
    }
    update(id) { $0.status = .ready(record) }
    if let file = tile.shared, let persistNow {
      Task {
        await persistNow()
        finishShares([file])
      }
    }
  }

  private func fail(_ id: UUID, _ error: any Error) {
    if items.first(where: { $0.id == id })?.shared != nil {
      // A shared file waits out a disconnect. A connection can drop before the host says so, so
      // such an error gets two more tries before it shows.
      let lost = ["offline", "host_restarted", "timeout"].contains((error as? HostRequestError)?.code)
      if host?.state.isConnected != true {
        return update(id) { $0.status = .waiting }
      }
      if lost, retries[id, default: 0] < 2 {
        retries[id, default: 0] += 1
        return update(id) { $0.status = .waiting }
      }
    }
    fail(id, message: DraftAttachment.message(for: error))
  }

  private func fail(_ id: UUID, message: String) {
    update(id) { $0.status = .failed(message) }
  }

  private func update(_ id: UUID, _ change: (inout DraftAttachment) -> Void) {
    guard let index = items.firstIndex(where: { $0.id == id }) else { return }
    change(&items[index])
  }
}

/// A picture or file the composer holds for the draft: added on the host, being added, or
/// refused with why.
struct DraftAttachment: Identifiable {
  enum Kind {
    case image, video, file, folder, text

    /// The kind of an attachment the host holds, by its `type` and metadata.
    init(_ type: String, name: String = "", mimeType: String? = nil) {
      switch type {
      case "image": self = .image
      case "folder": self = .folder
      case "text": self = .text
      default:
        if mimeType?.lowercased().hasPrefix("video/") == true
          || PhotoLibraryAttachment.isVideoFileName(name)
        {
          self = .video
        } else {
          self = .file
        }
      }
    }
  }

  enum Status {
    case waiting
    case adding
    case ready(Attachment)
    case failed(String)
  }

  let id = UUID()
  var name: String
  var kind: Kind
  var thumb: UIImage?
  /// The picture as it goes to the host, for a look at it before it is sent.
  var picture: Data?
  var status = Status.adding
  /// The local copy a shared file uploads from.
  var shared: SharedFile?
  /// The share and file it came from, kept with the draft.
  var shareKey: String?
  /// The word an `@` mention wrote for it in the text, such as `@report.ts`.
  var mention: String?
  /// A long paste's text, which Paste as text puts back in the box.
  var pasted: String?

  /// A pasted text's lines.
  var lines: Int? { pasted.map { $0.split(separator: "\n", omittingEmptySubsequences: false).count } }

  init(name: String, kind: Kind) {
    self.name = name
    self.kind = kind
  }

  /// A tile of a saved draft, as the host held its attachment then.
  init(saved item: SessionDraft.Item) {
    self.init(record: item.attachment)
    mention = item.mention
    shareKey = item.shareKey
  }

  /// A ready tile restored from a host attachment record (for example after Edit from here or Put back).
  init(record: Attachment) {
    self.init(name: record.name, kind: Kind(record.type, name: record.name, mimeType: record.mimeType))
    thumb = Self.image(dataURL: record.thumb)
    status = .ready(record)
  }

  var record: Attachment? {
    if case .ready(let record) = status { record } else { nil }
  }

  var isReady: Bool { record != nil }
  var isWaiting: Bool { if case .waiting = status { true } else { false } }

  var failure: String? {
    if case .failed(let message) = status { message } else { nil }
  }

  /// A thumbnail's data URL as a picture.
  static func image(dataURL: String?) -> UIImage? {
    guard let dataURL, let comma = dataURL.firstIndex(of: ","),
      let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]))
    else { return nil }
    return UIImage(data: data)
  }

  /// Why an attachment did not go, in the words the composer says it in.
  static func message(for error: any Error) -> String {
    switch error {
    case let error as HostRequestError where error.code == "busy":
      String(localized: "Too many files are uploading at once. Remove this one and add it again.")
    case AttachmentFile.ReadFailure.tooLarge:
      RemoteChannel.tooLarge
    case AttachmentImage.Failure.tooLarge:
      String(localized: "This picture is too large to send, even scaled down.")
    case AttachmentImage.Failure.unreadable:
      String(localized: "This picture can't be read.")
    default:
      error.localizedDescription
    }
  }
}
