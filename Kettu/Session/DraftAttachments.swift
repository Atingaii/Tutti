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
  /// Weak, since a session's model holds these and the host holds the model.
  @ObservationIgnored private(set) weak var host: HostModel?
  /// Told whenever what the draft holds changes, so a session can keep it on disk.
  @ObservationIgnored var changed: (() -> Void)?
  /// The tiles put back from a saved draft that the host has not said it still holds.
  @ObservationIgnored private var unconfirmed: Set<UUID> = []
  /// A draft this device keeps on disk, whose attachments the host keeps for it when this goes.
  private let kept: Bool

  init(host: HostModel, kept: Bool = false) {
    self.host = host
    self.kept = kept
  }

  isolated deinit {
    // Left unsent, as when New sub-session is closed: the host keeps a record until it is removed.
    guard !kept, let client = host?.client else { return }
    let ids = items.compactMap(\.record?.id)
    if !ids.isEmpty { Task { for id in ids { try? await client.removeAttachment(id) } } }
  }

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
    items = []
    surfaces = []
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

  /// Empties the draft for a message, handing over what it held.
  func take() -> Taken {
    let taken = Taken(items: items, surfaces: surfaces)
    items = []
    surfaces = []
    return taken
  }

  /// Puts back what a message that did not go took, ahead of what was added since.
  func putBack(_ taken: Taken) {
    items = taken.items + items.filter { item in !taken.items.contains { $0.id == item.id } }
    surfaces = taken.surfaces + surfaces.filter { surface in !taken.surfaces.contains { $0.token == surface.token } }
  }

  /// Prepends host-held attachments and surface references from a rewound message ahead of what
  /// the composer already holds, deduplicating by record id and token.
  func prependRestored(attachments restored: [Attachment], surfaces restoredSurfaces: [ContentRef]) {
    if !restored.isEmpty {
      let existingIds = Set(items.compactMap(\.record?.id))
      var seen = existingIds
      var added: [DraftAttachment] = []
      for record in restored where seen.insert(record.id).inserted {
        added.append(DraftAttachment(record: record))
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
  /// matching tiles and releasing only newly uploaded unsent records that are no longer kept.
  func replaceRestored(attachments restored: [Attachment], surfaces restoredSurfaces: [ContentRef]) {
    let existingById = Dictionary(
      items.compactMap { item in item.record.map { ($0.id, item) } },
      uniquingKeysWith: { first, _ in first }
    )
    var seenIds: Set<String> = []
    var nextItems: [DraftAttachment] = []
    for record in restored where seenIds.insert(record.id).inserted {
      nextItems.append(existingById[record.id] ?? DraftAttachment(record: record))
    }
    let keptIds = seenIds
    if let client = host?.client {
      // Only remove unsent uploads added during the edit; never remove already-sent message records.
      let droppedUnsent = items.compactMap { item -> String? in
        guard let record = item.record, !keptIds.contains(record.id), record.sent == nil else { return nil }
        return record.id
      }
      if !droppedUnsent.isEmpty {
        Task {
          for id in droppedUnsent { try? await client.removeAttachment(id) }
        }
      }
    }
    items = Array(nextItems.prefix(AttachmentLimits.count))

    var existingTokens: [ContentRef: String] = [:]
    for entry in surfaces where existingTokens[entry.ref] == nil {
      existingTokens[entry.ref] = entry.token
    }
    var seenTokens: Set<String> = []
    var nextSurfaces: [(token: String, ref: ContentRef)] = []
    for ref in restoredSurfaces {
      guard let token = existingTokens[ref] ?? Self.surfaceToken(for: ref),
        seenTokens.insert(token).inserted
      else { continue }
      nextSurfaces.append((token, ref))
    }
    surfaces = nextSurfaces
  }

  /// What a saved draft keeps: the attachments the host holds, without their bytes, and the
  /// mentions of terminals, tabs and devices.
  var saved: (items: [SessionDraft.Item], surfaces: [SessionDraft.Surface]) { Self.saved(items, surfaces) }

  fileprivate static func saved(_ items: [DraftAttachment], _ surfaces: [(token: String, ref: ContentRef)]) -> (
    items: [SessionDraft.Item], surfaces: [SessionDraft.Surface]
  ) {
    (
      items.compactMap { item in item.record.map { SessionDraft.Item(attachment: $0, mention: item.mention) } },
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
    switch ref {
    case .terminal(let id, _): surfaceToken(kind: "terminal", id: id)
    case .page(let tabId, _): surfaceToken(kind: "page", id: tabId)
    case .device(let id, _): surfaceToken(kind: "device", id: id)
    case .plugin(let mention): "@" + mention.word
    default: nil
    }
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

  /// Adds a file from Files under its own name: a picture as a picture, text as text, and any
  /// other file as a file, which the host keeps and gives the agent a link to.
  func attachFile(_ url: URL) {
    let name = url.lastPathComponent
    let picture = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    let tile = DraftAttachment(name: name, kind: picture ? .image : .file)
    items.append(tile)
    Task {
      do {
        let data = try await Task.detached(priority: .userInitiated) {
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          return try Data(contentsOf: url)
        }.value
        if picture { return await addImage(tile.id, data, name: name) }
        guard data.count <= ByteStreams.maxUpload else { return fail(tile.id, message: RemoteChannel.tooLarge) }
        guard let host else { return }
        let mimeType = AttachmentFile.mimeType(data, name: name)
        let record = try await host.client.addAttachment(bytes: data, mimeType: mimeType, name: name, thumb: nil)
        added(tile.id, record)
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

  /// Adds what was shared from another app, once the host is connected.
  func addShared(_ files: [SharedFile]) {
    guard let host, !files.isEmpty else { return }
    Task {
      // Uploads need the connection, which a share taken at launch is still making.
      if !host.state.isConnected {
        for await update in host.updates() {
          if case .connected = update { break }
          if case .resumed = update { break }
        }
      }
      for file in files.prefix(room) {
        switch file.kind {
        case .image:
          let url = file.url
          attachImage { try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value }
        case .file:
          attachFile(file.url)
        }
      }
    }
  }

  func remove(_ id: UUID) {
    guard let index = items.firstIndex(where: { $0.id == id }) else { return }
    let removed = items.remove(at: index)
    // The host keeps a record until it is sent or removed.
    if let record = removed.record, let client = host?.client { Task { try? await client.removeAttachment(record.id) } }
  }

  /// Removes every one, on the host too.
  func removeAll() {
    items.map(\.id).forEach(remove)
  }

  /// One past the highest "Image N" the draft holds.
  private var nextImageNumber: Int { nextNumber(of: "Image") }

  /// One past the highest "Image N" or "Pasted text N" the draft holds.
  private func nextNumber(of kind: String) -> Int {
    let numbers = items.compactMap { tile -> Int? in
      guard let last = tile.name.split(separator: " ").last, let number = Int(last) else { return nil }
      let name = kind == "Image" ? String(localized: "Image \(number)") : String(localized: "Pasted text \(number)")
      return tile.name == name ? number : nil
    }
    return (numbers.max() ?? 0) + 1
  }

  /// Scaled and thumbnailed as the desktop does, then uploaded.
  private func addImage(_ id: UUID, _ data: Data, name: String) async {
    do {
      let prepared = try await Task.detached(priority: .userInitiated) { try AttachmentImage.prepare(data) }.value
      update(id) { $0.thumb = DraftAttachment.image(dataURL: prepared.thumb) }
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
    guard items.contains(where: { $0.id == id }) else {
      if let client = host?.client { Task { try? await client.removeAttachment(record.id) } }
      return
    }
    update(id) { $0.status = .ready(record) }
  }

  private func fail(_ id: UUID, _ error: any Error) {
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
    case image, file, folder, text

    /// The kind of an attachment the host holds, by its `type`.
    init(_ type: String) {
      switch type {
      case "image": self = .image
      case "folder": self = .folder
      case "text": self = .text
      default: self = .file
      }
    }
  }

  enum Status {
    case adding
    case ready(Attachment)
    case failed(String)
  }

  let id = UUID()
  var name: String
  var kind: Kind
  var thumb: UIImage?
  var status = Status.adding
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
  }

  /// A ready tile restored from a host attachment record (for example after Edit from here or Put back).
  init(record: Attachment) {
    self.init(name: record.name, kind: Kind(record.type))
    thumb = Self.image(dataURL: record.thumb)
    status = .ready(record)
  }

  var record: Attachment? {
    if case .ready(let record) = status { record } else { nil }
  }

  var isReady: Bool { record != nil }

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
    case AttachmentImage.Failure.tooLarge:
      String(localized: "This picture is too large to send, even scaled down.")
    case AttachmentImage.Failure.unreadable:
      String(localized: "This picture can't be read.")
    default:
      error.localizedDescription
    }
  }
}
