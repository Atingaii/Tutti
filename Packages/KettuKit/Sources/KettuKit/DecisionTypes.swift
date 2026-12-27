import Foundation

// Visual decision request models matching the host `decision` thread protocol.

/// How visual previews inside a decision card can be compared.
public enum DecisionCompareMode: String, Codable, Hashable, Sendable, CaseIterable {
  case swipe
  case side
  case flip

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = DecisionCompareMode(rawValue: raw) ?? .swipe
  }
}

/// Lifecycle state of a `decision` thread entry.
public enum DecisionStatus: String, Codable, Hashable, Sendable {
  case waiting
  case answered
  case withdrawn
  case expired

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = DecisionStatus(rawValue: raw) ?? .expired
  }
}

/// Kind of answer submitted to `decisions.answer`.
public enum DecisionAnswerKind: String, Codable, Hashable, Sendable {
  case pick
  case revise
  case none

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .pick)
  }
}

/// Visual preview attached to a decision option: a session blob image, an artifact, or HTML.
public enum DecisionOptionPreview: Hashable, Sendable, Codable {
  case image(blob: String?, mimeType: String, pngBlob: String?, width: Int?, height: Int?, alt: String?)
  case artifact(artifactId: String, artifactVersion: Int?, frame: String?, pngBlob: String?, width: Int?, height: Int?)
  case html(htmlBlob: String?, html: String?, pngBlob: String?, width: Int?, height: Int?)
  case unsupported(kind: String)

  private enum CodingKeys: String, CodingKey {
    case kind
    case blob, blobId, mimeType, mime, pngBlob, width, height, alt
    case artifactId, artifactVersion, version, frame, path
    case htmlBlob, html
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try c.decode(String.self, forKey: .kind)
    switch kind {
    case "image":
      let blob =
        try c.decodeIfPresent(String.self, forKey: .blob)
        ?? c.decodeIfPresent(String.self, forKey: .blobId)
      let mimeType =
        try c.decodeIfPresent(String.self, forKey: .mimeType)
        ?? c.decodeIfPresent(String.self, forKey: .mime)
        ?? "image/png"
      self = .image(
        blob: blob,
        mimeType: mimeType,
        pngBlob: try c.decodeIfPresent(String.self, forKey: .pngBlob),
        width: try c.decodeIfPresent(Int.self, forKey: .width),
        height: try c.decodeIfPresent(Int.self, forKey: .height),
        alt: try c.decodeIfPresent(String.self, forKey: .alt))
    case "artifact":
      let version =
        try c.decodeIfPresent(Int.self, forKey: .artifactVersion)
        ?? c.decodeIfPresent(Int.self, forKey: .version)
      let frame =
        try c.decodeIfPresent(String.self, forKey: .frame)
        ?? c.decodeIfPresent(String.self, forKey: .path)
      self = .artifact(
        artifactId: try c.decode(String.self, forKey: .artifactId),
        artifactVersion: version,
        frame: frame,
        pngBlob: try c.decodeIfPresent(String.self, forKey: .pngBlob),
        width: try c.decodeIfPresent(Int.self, forKey: .width),
        height: try c.decodeIfPresent(Int.self, forKey: .height))
    case "html":
      self = .html(
        htmlBlob: try c.decodeIfPresent(String.self, forKey: .htmlBlob),
        html: try c.decodeIfPresent(String.self, forKey: .html),
        pngBlob: try c.decodeIfPresent(String.self, forKey: .pngBlob),
        width: try c.decodeIfPresent(Int.self, forKey: .width),
        height: try c.decodeIfPresent(Int.self, forKey: .height))
    default:
      self = .unsupported(kind: kind)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .image(let blob, let mimeType, let pngBlob, let width, let height, let alt):
      try c.encode("image", forKey: .kind)
      try c.encodeIfPresent(blob, forKey: .blob)
      try c.encode(mimeType, forKey: .mimeType)
      try c.encodeIfPresent(pngBlob, forKey: .pngBlob)
      try c.encodeIfPresent(width, forKey: .width)
      try c.encodeIfPresent(height, forKey: .height)
      try c.encodeIfPresent(alt, forKey: .alt)
    case .artifact(let artifactId, let artifactVersion, let frame, let pngBlob, let width, let height):
      try c.encode("artifact", forKey: .kind)
      try c.encode(artifactId, forKey: .artifactId)
      try c.encodeIfPresent(artifactVersion, forKey: .artifactVersion)
      try c.encodeIfPresent(frame, forKey: .frame)
      try c.encodeIfPresent(pngBlob, forKey: .pngBlob)
      try c.encodeIfPresent(width, forKey: .width)
      try c.encodeIfPresent(height, forKey: .height)
    case .html(let htmlBlob, let html, let pngBlob, let width, let height):
      try c.encode("html", forKey: .kind)
      try c.encodeIfPresent(htmlBlob, forKey: .htmlBlob)
      try c.encodeIfPresent(html, forKey: .html)
      try c.encodeIfPresent(pngBlob, forKey: .pngBlob)
      try c.encodeIfPresent(width, forKey: .width)
      try c.encodeIfPresent(height, forKey: .height)
    case .unsupported(let kind):
      try c.encode(kind, forKey: .kind)
    }
  }

  /// Session blob hash suitable for loading a raster image preview (prefers `pngBlob` over source `blob`).
  public var imageBlobHash: String? {
    switch self {
    case .image(let blob, _, let pngBlob, _, _, _):
      return pngBlob ?? blob
    case .artifact(_, _, _, let pngBlob, _, _):
      return pngBlob
    case .html(_, _, let pngBlob, _, _):
      return pngBlob
    case .unsupported:
      return nil
    }
  }

  /// Session blob hash for an HTML preview document, when stored out-of-line.
  public var htmlBlobHash: String? {
    if case .html(let htmlBlob, _, _, _, _) = self { return htmlBlob }
    return nil
  }

  /// Inline HTML markup for legacy HTML previews.
  public var inlineHTML: String? {
    if case .html(_, let html, _, _, _) = self { return html }
    return nil
  }

  /// Artifact reference when this preview targets an artifact.
  public var artifactReference: (artifactId: String, version: Int?, frame: String?)? {
    if case .artifact(let artifactId, let version, let frame, _, _, _) = self {
      return (artifactId, version, frame)
    }
    return nil
  }
}

/// One selectable option inside a visual decision card.
public struct DecisionOption: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var label: String
  public var summary: String
  /// What the agent plans to do next if this option is picked.
  public var then: String?
  /// `"current"` when this option represents the existing baseline.
  public var role: String?
  public var recommended: Bool?
  public var preview: DecisionOptionPreview?

  public var isCurrent: Bool { role == "current" }

  public init(
    id: String, label: String, summary: String, then: String? = nil, role: String? = nil,
    recommended: Bool? = nil, preview: DecisionOptionPreview? = nil
  ) {
    self.id = id
    self.label = label
    self.summary = summary
    self.then = then
    self.role = role
    self.recommended = recommended
    self.preview = preview
  }

  private enum CodingKeys: String, CodingKey {
    case id, label, summary, then, role, recommended, preview
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
    summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
    then = try c.decodeIfPresent(String.self, forKey: .then)
    role = try c.decodeIfPresent(String.self, forKey: .role)
    recommended = try c.decodeIfPresent(Bool.self, forKey: .recommended)
    preview = try c.decodeIfPresent(DecisionOptionPreview.self, forKey: .preview)
  }
}

/// Device attribution recorded on an answered decision.
public struct DecisionAnswerDevice: Codable, Hashable, Sendable {
  public var id: String
  public var name: String?

  /// Legacy alias for `id`.
  public var clientId: String { id }

  public init(id: String, name: String? = nil) {
    self.id = id
    self.name = name
  }

  public init(clientId: String, name: String? = nil) {
    self.id = clientId
    self.name = name
  }

  private enum CodingKeys: String, CodingKey {
    case id, clientId, name
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id =
      try c.decodeIfPresent(String.self, forKey: .id)
      ?? c.decodeIfPresent(String.self, forKey: .clientId)
      ?? ""
    name = try c.decodeIfPresent(String.self, forKey: .name)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encodeIfPresent(name, forKey: .name)
  }
}

/// The user's recorded answer to a decision request.
public struct DecisionAnswer: Codable, Hashable, Sendable {
  public var kind: DecisionAnswerKind
  public var optionId: String?
  public var optionLabel: String?
  public var note: String?
  public var answeredAt: Double
  public var device: DecisionAnswerDevice?
  /// True during the undo grace window before the answer is sent to the session.
  public var pendingDispatch: Bool?
  /// Epoch ms until which `decisions.undo` cancels dispatch locally before reaching the agent.
  public var undoUntil: Double?

  /// Legacy alias for `answeredAt`.
  public var at: Double { answeredAt }

  public init(
    kind: DecisionAnswerKind,
    optionId: String? = nil,
    optionLabel: String? = nil,
    note: String? = nil,
    answeredAt: Double,
    device: DecisionAnswerDevice? = nil,
    pendingDispatch: Bool? = nil,
    undoUntil: Double? = nil
  ) {
    self.kind = kind
    self.optionId = optionId
    self.optionLabel = optionLabel
    self.note = note
    self.answeredAt = answeredAt
    self.device = device
    self.pendingDispatch = pendingDispatch
    self.undoUntil = undoUntil
  }

  private enum CodingKeys: String, CodingKey {
    case kind, optionId, optionLabel, note, answeredAt, at, device, pendingDispatch, undoUntil
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    kind = try c.decode(DecisionAnswerKind.self, forKey: .kind)
    optionId = try c.decodeIfPresent(String.self, forKey: .optionId)
    optionLabel = try c.decodeIfPresent(String.self, forKey: .optionLabel)
    note = try c.decodeIfPresent(String.self, forKey: .note)
    answeredAt =
      try c.decodeIfPresent(Double.self, forKey: .answeredAt)
      ?? c.decodeIfPresent(Double.self, forKey: .at)
      ?? 0
    device = try c.decodeIfPresent(DecisionAnswerDevice.self, forKey: .device)
    pendingDispatch = try c.decodeIfPresent(Bool.self, forKey: .pendingDispatch)
    undoUntil = try c.decodeIfPresent(Double.self, forKey: .undoUntil)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(kind, forKey: .kind)
    try c.encodeIfPresent(optionId, forKey: .optionId)
    try c.encodeIfPresent(optionLabel, forKey: .optionLabel)
    try c.encodeIfPresent(note, forKey: .note)
    try c.encode(answeredAt, forKey: .answeredAt)
    try c.encodeIfPresent(device, forKey: .device)
    try c.encodeIfPresent(pendingDispatch, forKey: .pendingDispatch)
    try c.encodeIfPresent(undoUntil, forKey: .undoUntil)
  }
}

/// Fallback image captured for a decision option (supports both canonical `{ optionId, label, image }`
/// and legacy `{ blobId, mime, width, height, alt }` wire shapes).
public struct DecisionFallbackImage: Codable, Hashable, Sendable {
  public var optionId: String?
  public var label: String?
  public var image: ContentRef?
  public var blobId: String?
  public var mime: String?
  public var width: Int?
  public var height: Int?
  public var alt: String?

  public init(
    optionId: String? = nil,
    label: String? = nil,
    image: ContentRef? = nil,
    blobId: String? = nil,
    mime: String? = nil,
    width: Int? = nil,
    height: Int? = nil,
    alt: String? = nil
  ) {
    self.optionId = optionId
    self.label = label
    self.image = image
    if let blobId {
      self.blobId = blobId
    } else if case .image(_, _, let blob) = image {
      self.blobId = blob
    } else {
      self.blobId = nil
    }
    if let mime {
      self.mime = mime
    } else if case .image(let mimeType, _, _) = image {
      self.mime = mimeType
    } else {
      self.mime = nil
    }
    self.width = width
    self.height = height
    self.alt = alt
  }

  private enum CodingKeys: String, CodingKey {
    case optionId, label, image, blobId, mime, width, height, alt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    optionId = try c.decodeIfPresent(String.self, forKey: .optionId)
    label = try c.decodeIfPresent(String.self, forKey: .label)
    image = try c.decodeIfPresent(ContentRef.self, forKey: .image)
    let rawBlobId = try c.decodeIfPresent(String.self, forKey: .blobId)
    if let rawBlobId {
      blobId = rawBlobId
    } else if case .image(_, _, let blob) = image {
      blobId = blob
    } else {
      blobId = nil
    }
    let rawMime = try c.decodeIfPresent(String.self, forKey: .mime)
    if let rawMime {
      mime = rawMime
    } else if case .image(let mimeType, _, _) = image {
      mime = mimeType
    } else {
      mime = nil
    }
    width = try c.decodeIfPresent(Int.self, forKey: .width)
    height = try c.decodeIfPresent(Int.self, forKey: .height)
    alt = try c.decodeIfPresent(String.self, forKey: .alt)
  }

  /// Inline decoded image bytes when `image` carries base64 data instead of a session blob hash.
  public var inlineImageData: Data? {
    if case .image(_, let data?, _) = image {
      return Data(base64Encoded: data)
    }
    return nil
  }
}

/// Archived snapshot of a previous round of the same decision.
public struct DecisionSnapshot: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var version: Int?
  public var title: String
  public var context: String?
  public var compare: DecisionCompareMode
  public var options: [DecisionOption]
  public var status: DecisionStatus
  public var answer: DecisionAnswer?
  public var fallbackMarkdown: String?
  public var withdrawnReason: String?
  public var fallbackImages: [DecisionFallbackImage]?
  public var at: Double?
  public var updatedAt: Double?

  /// Legacy alias for `context`.
  public var prompt: String? { context }

  private enum CodingKeys: String, CodingKey {
    case id, version, title, context, prompt, compare, options, status, answer
    case fallbackMarkdown, withdrawnReason, fallbackImages, at, updatedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    version = try c.decodeIfPresent(Int.self, forKey: .version)
    id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? "v\(version ?? 0)"
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    context =
      try c.decodeIfPresent(String.self, forKey: .context)
      ?? c.decodeIfPresent(String.self, forKey: .prompt)
    compare = try c.decodeIfPresent(DecisionCompareMode.self, forKey: .compare) ?? .swipe
    options = try c.decodeIfPresent([DecisionOption].self, forKey: .options) ?? []
    status = try c.decodeIfPresent(DecisionStatus.self, forKey: .status) ?? .waiting
    answer = try c.decodeIfPresent(DecisionAnswer.self, forKey: .answer)
    fallbackMarkdown = try c.decodeIfPresent(String.self, forKey: .fallbackMarkdown)
    withdrawnReason = try c.decodeIfPresent(String.self, forKey: .withdrawnReason)
    fallbackImages = try c.decodeIfPresent([DecisionFallbackImage].self, forKey: .fallbackImages)
    at = try c.decodeIfPresent(Double.self, forKey: .at)
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encodeIfPresent(version, forKey: .version)
    try c.encode(title, forKey: .title)
    try c.encodeIfPresent(context, forKey: .context)
    try c.encode(compare, forKey: .compare)
    try c.encode(options, forKey: .options)
    try c.encode(status, forKey: .status)
    try c.encodeIfPresent(answer, forKey: .answer)
    try c.encodeIfPresent(fallbackMarkdown, forKey: .fallbackMarkdown)
    try c.encodeIfPresent(withdrawnReason, forKey: .withdrawnReason)
    try c.encodeIfPresent(fallbackImages, forKey: .fallbackImages)
    try c.encodeIfPresent(at, forKey: .at)
    try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
  }
}

/// A `decision` entry in a session's thread asking the user to pick among visual/text options.
public struct DecisionEntry: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var version: Int?
  public var at: Double?
  public var title: String
  public var context: String?
  public var compare: DecisionCompareMode
  /// True only while a blocking decision call is actively waiting on this card.
  public var blocking: Bool
  public var options: [DecisionOption]
  public var status: DecisionStatus
  public var answer: DecisionAnswer?
  public var withdrawnReason: String?
  public var fallbackMarkdown: String?
  public var fallbackImages: [DecisionFallbackImage]?
  public var history: [DecisionSnapshot]?
  public var updatedAt: Double?

  /// Compatibility accessor for `context` (supports older callers referencing `prompt`).
  public var prompt: String? {
    get { context }
    set { context = newValue }
  }

  private enum CodingKeys: String, CodingKey {
    case id, version, at, title, context, prompt, compare, blocking, options, status, answer
    case withdrawnReason, fallbackMarkdown, fallbackImages, history, updatedAt
  }

  public init(
    id: String,
    version: Int? = nil,
    at: Double? = nil,
    title: String,
    context: String? = nil,
    compare: DecisionCompareMode = .swipe,
    blocking: Bool = true,
    options: [DecisionOption],
    status: DecisionStatus = .waiting,
    answer: DecisionAnswer? = nil,
    withdrawnReason: String? = nil,
    fallbackMarkdown: String? = nil,
    fallbackImages: [DecisionFallbackImage]? = nil,
    history: [DecisionSnapshot]? = nil,
    updatedAt: Double? = nil
  ) {
    self.id = id
    self.version = version
    self.at = at
    self.title = title
    self.context = context
    self.compare = compare
    self.blocking = blocking
    self.options = options
    self.status = status
    self.answer = answer
    self.withdrawnReason = withdrawnReason
    self.fallbackMarkdown = fallbackMarkdown
    self.fallbackImages = fallbackImages
    self.history = history
    self.updatedAt = updatedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    version = try c.decodeIfPresent(Int.self, forKey: .version)
    at = try c.decodeIfPresent(Double.self, forKey: .at)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    context =
      try c.decodeIfPresent(String.self, forKey: .context)
      ?? c.decodeIfPresent(String.self, forKey: .prompt)
    compare = try c.decodeIfPresent(DecisionCompareMode.self, forKey: .compare) ?? .swipe
    blocking = try c.decodeIfPresent(Bool.self, forKey: .blocking) ?? true
    options = try c.decodeIfPresent([DecisionOption].self, forKey: .options) ?? []
    status = try c.decodeIfPresent(DecisionStatus.self, forKey: .status) ?? .waiting
    answer = try c.decodeIfPresent(DecisionAnswer.self, forKey: .answer)
    withdrawnReason = try c.decodeIfPresent(String.self, forKey: .withdrawnReason)
    fallbackMarkdown = try c.decodeIfPresent(String.self, forKey: .fallbackMarkdown)
    fallbackImages = try c.decodeIfPresent([DecisionFallbackImage].self, forKey: .fallbackImages)
    history = try c.decodeIfPresent([DecisionSnapshot].self, forKey: .history)
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encodeIfPresent(version, forKey: .version)
    try c.encodeIfPresent(at, forKey: .at)
    try c.encode(title, forKey: .title)
    try c.encodeIfPresent(context, forKey: .context)
    try c.encode(compare, forKey: .compare)
    try c.encode(blocking, forKey: .blocking)
    try c.encode(options, forKey: .options)
    try c.encode(status, forKey: .status)
    try c.encodeIfPresent(answer, forKey: .answer)
    try c.encodeIfPresent(withdrawnReason, forKey: .withdrawnReason)
    try c.encodeIfPresent(fallbackMarkdown, forKey: .fallbackMarkdown)
    try c.encodeIfPresent(fallbackImages, forKey: .fallbackImages)
    try c.encodeIfPresent(history, forKey: .history)
    try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
  }

  /// True while the decision is waiting for the user's answer.
  public var isWaiting: Bool { status == .waiting }

  /// True while a blocking decision call is waiting on the user's answer (gates blocking dock/inbox attention).
  public var isBlockingWaiting: Bool { status == .waiting && blocking }

  /// Options ordered with `role == "current"` first, preserving original order otherwise.
  public var orderedOptions: [DecisionOption] {
    let current = options.filter(\.isCurrent)
    let others = options.filter { !$0.isCurrent }
    return current + others
  }

  /// Letter badge (`A`, `B`, `C`, ...) assigned to non-current options in display order; nil for `current`.
  public func optionLetter(for optionId: String) -> String? {
    let letters = ["A", "B", "C", "D", "E", "F", "G", "H"]
    let candidates = orderedOptions.filter { !$0.isCurrent }
    guard let index = candidates.firstIndex(where: { $0.id == optionId }), index < letters.count else {
      return nil
    }
    return letters[index]
  }

  /// Short label used on primary button (`"A"`, `"Current"`, or the option's label).
  public func shortLabel(for option: DecisionOption) -> String {
    if option.isCurrent { return option.label.isEmpty ? "Current" : option.label }
    return optionLetter(for: option.id) ?? option.label
  }

  /// Option pre-selected when opening the dock: recommended option, else first non-current, else first.
  public var defaultOptionId: String? {
    let ordered = orderedOptions
    return ordered.first { $0.recommended == true }?.id
      ?? ordered.first { !$0.isCurrent }?.id
      ?? ordered.first?.id
  }

  /// True when any option carries a visual preview (or fallback images are present).
  public var hasVisualPreviews: Bool {
    options.contains { $0.preview != nil } || !(fallbackImages ?? []).isEmpty
  }

  /// Finds the best matching fallback image for an option (matches `optionId` first, else positional legacy fallback).
  public func fallbackImage(for option: DecisionOption, at index: Int) -> DecisionFallbackImage? {
    guard let fallbackImages, !fallbackImages.isEmpty else { return nil }
    if let byId = fallbackImages.first(where: { $0.optionId == option.id }) {
      return byId
    }
    if fallbackImages.allSatisfy({ $0.optionId == nil }), fallbackImages.indices.contains(index) {
      return fallbackImages[index]
    }
    return nil
  }

  /// First artifact preview reference, if any option is backed by an artifact.
  public func artifactPreview(preferredOptionId: String? = nil) -> (artifactId: String, version: Int?)? {
    if let preferredOptionId,
      let ref = options.first(where: { $0.id == preferredOptionId })?.preview?.artifactReference
    {
      return (ref.artifactId, ref.version)
    }
    for option in orderedOptions {
      if let ref = option.preview?.artifactReference {
        return (ref.artifactId, ref.version)
      }
    }
    return nil
  }

  /// Whether Undo is still available for the answered decision at `nowMs`.
  public func canUndo(nowMs: Double = Date.now.timeIntervalSince1970 * 1000) -> Bool {
    guard status == .answered, let answer else { return false }
    if answer.pendingDispatch == true { return true }
    if let undoUntil = answer.undoUntil { return undoUntil > nowMs }
    return false
  }
}

/// Response from `decisions.answer`.
public struct DecisionAnswerResult: Codable, Hashable, Sendable {
  public var answeredAt: Double
  public var undoUntil: Double?
}

/// Response from `decisions.undo`.
public struct DecisionUndoResult: Codable, Hashable, Sendable {
  public var dispatched: Bool
}
