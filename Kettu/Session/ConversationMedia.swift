import KettuKit
import SwiftUI

/// The pictures and videos a reply or a tool call names, under it, each opening the viewer.
struct NamedMedia: View {
  let references: [MediaReference]
  let model: SessionModel
  /// Applied above visible media content so hidden text mentions leave zero vertical gap.
  var topPadding: CGFloat = 0

  init(references: [MediaReference], model: SessionModel, topPadding: CGFloat = 0) {
    self.references = references
    self.model = model
    self.topPadding = topPadding
  }

  init(paths: [String], origin: MediaReference.Origin = .tool, model: SessionModel, topPadding: CGFloat = 0) {
    self.references = paths.map { MediaReference(path: $0, origin: origin) }
    self.model = model
    self.topPadding = topPadding
  }

  static let rowHeight: CGFloat = 108

  private struct ResolvedEntry: Identifiable {
    let item: MediaItem
    let origin: MediaReference.Origin
    var id: MediaItem.Source { item.id }
  }

  var body: some View {
    if let projectPath = model.folder ?? model.projectPath {
      let entries: [ResolvedEntry] = references.compactMap { reference in
        guard let item = MediaItem(path: reference.path, projectPath: projectPath, sessionId: model.id) else {
          return nil
        }
        return ResolvedEntry(item: item, origin: reference.origin)
      }
      let explicit = entries.filter { !MediaReferences.shouldHideFailure(origin: $0.origin, path: $0.item.label) }
      let quiet = entries.filter { MediaReferences.shouldHideFailure(origin: $0.origin, path: $0.item.label) }
      if !entries.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          if !explicit.isEmpty {
            explicitSection(explicit)
              .padding(.top, topPadding)
          }
          if !quiet.isEmpty {
            QuietMediaStrip(items: quiet.map(\.item), model: model, topPadding: explicit.isEmpty ? topPadding : 8)
          }
        }
      }
    }
  }

  @ViewBuilder private func explicitSection(_ entries: [ResolvedEntry]) -> some View {
    let pictures = entries.filter { $0.item.kind != .video }
    // Several pictures of one passage sit side by side at one height, as a row to scroll.
    if pictures.count > 1 {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 8) {
          ForEach(pictures) { entry in
            InlineMedia(item: entry.item, origin: entry.origin, model: model, rowHeight: Self.rowHeight)
          }
        }
      }
      .scrollClipDisabled()
    }
    ForEach(pictures.count > 1 ? entries.filter { $0.item.kind == .video } : entries) { entry in
      InlineMedia(item: entry.item, origin: entry.origin, model: model)
    }
  }
}

/// Text-mentioned or bare-tool media references: loaded quietly in the background and rendered only
/// when the host grants them (or reports a real decoding/size error), so non-existent example names
/// never flash placeholders or show spurious error cards.
private struct QuietMediaStrip: View {
  let items: [MediaItem]
  let model: SessionModel
  var topPadding: CGFloat = 0
  @State private var loaded: [MediaItem.Source: Outcome] = [:]
  @State private var attempts: [MediaItem.Source: Int] = [:]
  @State private var inFlight: Set<MediaItem.Source> = []
  @State private var refreshGeneration: UInt64 = 0
  @Environment(\.displayScale) private var displayScale

  private enum Outcome {
    case image(UIImage, UInt64)
    case video
    case failed(MediaFailure?, String)
    /// 主机已明确返回不存在、无权限或非媒体时记为静默隐藏，避免重连后重复探测占位文件名。
    case hidden

    var isHidden: Bool {
      if case .hidden = self { true } else { false }
    }
  }

  private struct LoadKey: Equatable {
    let ids: [MediaItem.Source]
    let scale: CGFloat
    let attempts: [MediaItem.Source: Int]
    let refreshGeneration: UInt64
  }

  private var fileMediaGeneration: UInt64 {
    items.contains(where: \.isMutableFile) ? model.mediaGeneration : 0
  }

  var body: some View {
    let visible = items.compactMap { item -> (item: MediaItem, outcome: Outcome)? in
      guard let outcome = loaded[item.source], !outcome.isHidden else { return nil }
      return (item, outcome)
    }
    let pictures = visible.filter {
      if case .image = $0.outcome { true } else { false }
    }
    let rest = visible.filter {
      if case .image = $0.outcome { false } else { true }
    }
    // 使用具体容器 VStack 而非透明 Group 挂载 .task，避免初始 visible 为空时 .task 被分发到空内容而永不执行。
    VStack(alignment: .leading, spacing: 0) {
      if !visible.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          if pictures.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(alignment: .top, spacing: 8) {
                ForEach(pictures, id: \.item.id) { entry in
                  if case .image(let image, _) = entry.outcome {
                    InlineMedia.PictureButton(
                      item: entry.item, image: image, model: model, rowHeight: NamedMedia.rowHeight)
                  }
                }
              }
            }
            .scrollClipDisabled()
          } else if let only = pictures.first, case .image(let image, _) = only.outcome {
            InlineMedia.PictureButton(item: only.item, image: image, model: model, rowHeight: nil)
          }
          ForEach(rest, id: \.item.id) { entry in
            switch entry.outcome {
            case .video:
              VideoPoster(item: entry.item, model: model)
            case .failed(let failure, let message):
              InlineMedia.FailureCard(name: entry.item.name, message: message, retries: failure?.retries ?? true) {
                MediaLoading.invalidateItem(entry.item, host: model.host)
                loaded.removeValue(forKey: entry.item.source)
                attempts[entry.item.source, default: 0] += 1
              }
            case .image, .hidden:
              EmptyView()
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, topPadding)
      }
    }
    .task(
      id: LoadKey(
        ids: items.map(\.id), scale: displayScale, attempts: attempts, refreshGeneration: refreshGeneration)
    ) {
      await loadAll()
    }
    .onChange(of: fileMediaGeneration) { _, _ in
      guard items.contains(where: \.isMutableFile) else { return }
      refreshGeneration &+= 1
    }
    .onReceive(NotificationCenter.default.publisher(for: MediaLoading.didChangeFileNotification)) { notification in
      guard let changedKey = MediaLoading.changedCacheKey(from: notification) else { return }
      let hostId = model.host.id
      if items.contains(where: { $0.isMutableFile && $0.cacheKey(hostId: hostId) == changedKey }) {
        refreshGeneration &+= 1
      }
    }
    .onChange(of: model.host.state.isConnected) { _, isConnected in
      guard isConnected else { return }
      // 主机恢复连接后，仅重试此前因离线或瞬时传输错误未完成加载且不在途的条目。
      let retrySources = items.map(\.source).filter { loaded[$0] == nil && !inFlight.contains($0) }
      guard !retrySources.isEmpty else { return }
      for source in retrySources { attempts[source, default: 0] += 1 }
    }
  }

  private func loadAll() async {
    let rowHeight: CGFloat? = items.count(where: { $0.kind != .video }) > 1 ? NamedMedia.rowHeight : nil
    let fitSize = rowHeight.map { CGSize(width: 600, height: $0) } ?? InlineMedia.largest
    let scale = displayScale
    let host = model.host
    let pending = items.filter { loaded[$0.source] == nil }
    let staleImages: [(item: MediaItem, revision: UInt64)] = items.compactMap { item in
      guard item.isMutableFile, item.kind != .video,
        case .image(_, let revision) = loaded[item.source]
      else { return nil }
      if MediaLoading.needsRevalidation(item, host: host)
        || MediaLoading.currentRevision(for: item, host: host) != revision
      {
        return (item, revision)
      }
      return nil
    }
    guard !pending.isEmpty || !staleImages.isEmpty else { return }
    let pendingSources = Set(pending.map(\.source))
    inFlight.formUnion(pendingSources)
    defer { inFlight.subtract(pendingSources) }

    await withTaskGroup(of: (MediaItem.Source, Outcome?).self) { group in
      for item in pending {
        group.addTask {
          await Self.fetch(item, host: host, fitting: fitSize, scale: scale)
        }
      }
      for entry in staleImages {
        group.addTask {
          await Self.revalidate(
            entry.item, host: host, fitting: fitSize, scale: scale, currentRevision: entry.revision)
        }
      }
      for await (source, outcome) in group {
        inFlight.remove(source)
        guard !Task.isCancelled else { return }
        if let outcome { loaded[source] = outcome }
      }
    }
  }

  private static func fetch(
    _ item: MediaItem, host: HostModel, fitting size: CGSize, scale: CGFloat
  ) async -> (MediaItem.Source, Outcome?) {
    if item.kind == .video {
      guard case .file(let projectPath, let path, let sessionId) = item.source else {
        return (item.source, .video)
      }
      // 使用 length = 0 探测视频是否存在，并把结果写入可用性缓存，避免全屏查看器滑到幽灵文本提及。
      do {
        let observedEpoch = await MainActor.run { MediaLoading.currentEpoch(for: item, host: host) }
        let read = try await host.client.readMediaWithFallback(
          projectPath: projectPath, path: path, sessionId: sessionId, length: 0)
        await MainActor.run { MediaLoading.recordProbe(read, for: item, host: host, observedEpoch: observedEpoch) }
        guard case .granted = read else {
          return (item.source, .hidden)
        }
        return (item.source, .video)
      } catch {
        return (item.source, nil)
      }
    }
    do {
      let fitted = try await MediaLoading.picture(item, host: host, fitting: size, scale: scale)
      return (item.source, .image(fitted.image, fitted.revision))
    } catch is CancellationError {
      return (item.source, nil)
    } catch let failure as MediaFailure {
      switch failure {
      case .notFound, .forbidden, .notMedia:
        return (item.source, .hidden)
      case .tooLarge, .unreadable, .unsupported:
        return (item.source, .failed(failure, failure.localizedDescription))
      }
    } catch {
      return (item.source, nil)
    }
  }

  private static func revalidate(
    _ item: MediaItem, host: HostModel, fitting size: CGSize, scale: CGFloat, currentRevision: UInt64
  ) async -> (MediaItem.Source, Outcome?) {
    do {
      guard
        let updated = try await MediaLoading.revalidateFitted(
          item, host: host, fitting: size, scale: scale, currentRevision: currentRevision)
      else {
        return (item.source, nil)
      }
      return (item.source, .image(updated.image, updated.revision))
    } catch is CancellationError {
      return (item.source, nil)
    } catch let failure as MediaFailure {
      switch failure {
      case .notFound, .forbidden, .notMedia:
        return (item.source, .hidden)
      case .tooLarge, .unreadable, .unsupported:
        return (item.source, .failed(failure, failure.localizedDescription))
      }
    } catch {
      return (item.source, nil)
    }
  }
}

/// A picture drawn at its size up to the column's width, or a video as a tile to play; either opens
/// the viewer. A picture loads once it comes near the screen, in one read.
struct InlineMedia: View {
  let item: MediaItem
  var origin: MediaReference.Origin = .image
  let model: SessionModel
  /// In a row of pictures: drawn at this height.
  var rowHeight: CGFloat?
  @State private var state: Load = .loading
  @State private var attempt = 0
  @State private var refreshGeneration: UInt64 = 0
  @Environment(\.displayScale) private var displayScale

  /// The most a picture on its own is drawn at, in points.
  static let largest = CGSize(width: 600, height: 360)

  private enum Load {
    case loading
    case ready(UIImage, source: MediaItem.Source, scale: CGFloat, revision: UInt64)
    case failed(MediaFailure?, String)
  }

  private struct LoadKey: Equatable {
    let id: MediaItem.Source
    let attempt: Int
    let scale: CGFloat
    let refreshGeneration: UInt64
  }

  private var fileMediaGeneration: UInt64 {
    item.isMutableFile ? model.mediaGeneration : 0
  }

  var body: some View {
    Group {
      if item.kind == .video {
        VideoPoster(item: item, model: model)
      } else {
        picture
          .task(id: LoadKey(id: item.id, attempt: attempt, scale: displayScale, refreshGeneration: refreshGeneration)) {
            await load()
          }
          .onChange(of: fileMediaGeneration) { _, _ in
            guard item.isMutableFile else { return }
            refreshGeneration &+= 1
          }
          .onReceive(
            NotificationCenter.default.publisher(for: MediaLoading.didChangeFileNotification)
          ) { notification in
            guard item.isMutableFile,
              let changedKey = MediaLoading.changedCacheKey(from: notification),
              changedKey == item.cacheKey(hostId: model.host.id)
            else { return }
            refreshGeneration &+= 1
          }
          .onChange(of: model.host.state.isConnected) { _, isConnected in
            // 主机恢复连接后，自动重试此前因离线或传输异常失败的显式图片。
            if isConnected, case .failed(let failure, _) = state, failure == nil {
              attempt += 1
            }
          }
      }
    }
    .frame(maxWidth: rowHeight == nil ? .infinity : nil, alignment: .leading)
  }

  @ViewBuilder private var picture: some View {
    switch state {
    case .loading:
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(Palette.subtle)
        .frame(width: rowHeight.map { $0 * 4 / 3 } ?? 220, height: rowHeight ?? 160)
        .overlay { ProgressView() }
    case .ready(let image, _, _, _):
      PictureButton(item: item, image: image, model: model, rowHeight: rowHeight)
    case .failed(.forbidden, _):
      // The host does not let this device read it, so the reply's own words stand alone.
      EmptyView()
    case .failed(.notFound, _),
      .failed(.notMedia, _)
    where MediaReferences.shouldHideFailure(origin: origin, path: item.label):
      EmptyView()
    case .failed(let failure, let message):
      FailureCard(name: item.name, message: message, retries: failure?.retries ?? true) {
        MediaLoading.invalidateItem(item, host: model.host)
        state = .loading
        attempt += 1
      }
    }
  }

  private func load() async {
    let size = rowHeight.map { CGSize(width: 600, height: $0) } ?? Self.largest
    if case .ready(_, let loadedSource, let loadedScale, let currentRevision) = state,
      loadedSource == item.source,
      loadedScale == displayScale,
      item.isMutableFile
    {
      do {
        if let updated = try await MediaLoading.revalidateFitted(
          item, host: model.host, fitting: size, scale: displayScale, currentRevision: currentRevision)
        {
          guard !Task.isCancelled else { return }
          state = .ready(updated.image, source: item.source, scale: displayScale, revision: updated.revision)
        }
      } catch is CancellationError {
      } catch let failure as MediaFailure {
        guard !Task.isCancelled else { return }
        state = .failed(failure, failure.localizedDescription)
      } catch {
        // Keep the existing image visible if a background revalidation hits a transient error.
      }
      return
    }
    state = .loading
    do {
      let fitted = try await MediaLoading.picture(item, host: model.host, fitting: size, scale: displayScale)
      guard !Task.isCancelled else { return }
      state = .ready(fitted.image, source: item.source, scale: displayScale, revision: fitted.revision)
    } catch is CancellationError {
      // Scrolled away before it came; it loads again when it is back.
    } catch {
      guard !Task.isCancelled else { return }
      state = .failed(error as? MediaFailure, error.localizedDescription)
    }
  }

  /// A decoded picture button that opens the full-screen viewer with a zoom transition.
  struct PictureButton: View {
    let item: MediaItem
    let image: UIImage
    let model: SessionModel
    let rowHeight: CGFloat?

    var body: some View {
      Button {
        model.view(item)
      } label: {
        // The edge goes round the fitted picture, not the larger box it may fit in.
        Group {
          if let rowHeight {
            Image(uiImage: image).resizable().scaledToFit().frame(height: rowHeight)
          } else {
            Image(uiImage: image).resizable().scaledToFit()
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 0.5)
        )
        .mediaZoomSource(item)
        .frame(
          maxWidth: rowHeight == nil ? min(image.size.width, InlineMedia.largest.width) : nil,
          maxHeight: rowHeight ?? InlineMedia.largest.height, alignment: .leading)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(item.name))
      .accessibilityAddTraits(.isImage)
    }
  }

  /// Fallback card for an explicit image that failed to load, with an optional retry button.
  struct FailureCard: View {
    let name: String
    let message: String
    let retries: Bool
    let retry: () -> Void

    var body: some View {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
          Image(icon: .image).font(Typography.icon(20)).foregroundStyle(Palette.iconInk)
            .accessibilityHidden(true)
          Text(verbatim: name).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
            .lineLimit(1)
            .truncationMode(.middle)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        HStack(spacing: 8) {
          Text(message).font(.footnote).foregroundStyle(Palette.ink3)
          if retries {
            Button("Try again", action: retry)
              .font(.footnote.weight(.medium))
          }
        }
      }
    }
  }
}

/// What a sent message carried: a picture's thumbnail, opening the viewer when the thread keeps
/// its bytes, or a file's name. Wraps into a trailing-aligned multi-row grid bounded by the user
/// bubble's available width and folds excess items past two rows into a `+N` expand tile.
struct SentAttachments: View {
  let attachments: [Attachment]
  let model: SessionModel
  /// Optional long-press context menu shared with the parent message bubble.
  var contextMenu: (() -> AnyView)? = nil

  @Environment(\.sessionUserBubbleAvailableWidth) private var environmentAvailableWidth
  @Environment(\.openInPlace) private var openInPlace
  @Environment(\.openAttachment) private var openAttachment
  @State private var expanded = false
  @State private var measuredWidth: CGFloat = 0

  private static let tileSize = CGFloat(SentAttachmentsLayout.tileSize)
  private static let tileSpacing = CGFloat(SentAttachmentsLayout.tileSpacing)
  private static let tileShape = RoundedRectangle(cornerRadius: 14, style: .continuous)

  private var effectiveAvailableWidth: Double? {
    if measuredWidth > 0 { return Double(measuredWidth) }
    if environmentAvailableWidth > 0 { return Double(environmentAvailableWidth) }
    return nil
  }

  var body: some View {
    let plan = SentAttachmentsLayout.plan(
      totalCount: attachments.count,
      availableWidth: effectiveAvailableWidth,
      expanded: expanded
    )
    let visibleAttachments = attachments.prefix(plan.visibleCount)
    let fallbackWidth = CGFloat(SentAttachmentsLayout.rowWidth(columns: plan.columns))
    TrailingWrapLayout(
      spacing: Self.tileSpacing,
      lineSpacing: Self.tileSpacing,
      fallbackMaxWidth: fallbackWidth
    ) {
      ForEach(visibleAttachments, id: \.id) { attachment in
        Group {
          if let item = MediaItem(attachment: attachment, sessionId: model.id) {
            Button {
              model.view(item)
            } label: {
              tile(attachment).mediaZoomSource(item)
            }
            .buttonStyle(.plain)
          } else if let openAttachment {
            Button {
              openAttachment(attachment)
            } label: {
              tile(attachment)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Opens the attachment"))
          } else {
            tile(attachment)
          }
        }
        .contentShape(.contextMenuPreview, Self.tileShape)
        .optionalContextMenu(contextMenu)
      }
      if plan.overflowCount > 0 {
        moreTile(remaining: plan.overflowCount)
      }
    }
    .frame(maxWidth: .infinity, alignment: .trailing)
    .onGeometryChange(for: CGFloat.self) { proxy in
      GeometrySafety.nonNegativeFinite(proxy.size.width)
    } action: { next in
      guard next > 0 else { return }
      if GeometrySafety.valueChangedMeaningfully(from: measuredWidth, to: next) {
        measuredWidth = next
      }
    }
  }

  private static let thumbCache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.countLimit = 128
    return cache
  }()

  private static func cachedThumb(id: String, dataURL: String?) -> UIImage? {
    guard let dataURL else { return nil }
    let key = "\(id)#\(dataURL.count)" as NSString
    if let cached = thumbCache.object(forKey: key) { return cached }
    guard let decoded = DraftAttachment.image(dataURL: dataURL) else { return nil }
    thumbCache.setObject(decoded, forKey: key)
    return decoded
  }

  private static func tileIcon(for attachment: Attachment) -> ImageResource {
    if attachment.type == "image" { return .image }
    if attachment.mimeType?.lowercased().hasPrefix("video/") == true
      || PhotoLibraryAttachment.isVideoFileName(attachment.name)
    {
      return .video
    }
    return .doc
  }

  private func tile(_ attachment: Attachment) -> some View {
    Group {
      if let thumb = Self.cachedThumb(id: attachment.id, dataURL: attachment.thumb) {
        Image(uiImage: thumb).resizable().scaledToFill()
      } else {
        VStack(spacing: 4) {
          Image(icon: Self.tileIcon(for: attachment)).font(Typography.icon(20))
            .accessibilityHidden(true).foregroundStyle(Palette.iconInk)
          Text(attachment.name)
            .font(.caption2)
            .foregroundStyle(Palette.ink2)
            .lineLimit(2)
            .truncationMode(.middle)
            .multilineTextAlignment(.center)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.subtle)
      }
    }
    .frame(width: Self.tileSize, height: Self.tileSize)
    .clipShape(Self.tileShape)
    .overlay(Self.tileShape.strokeBorder(Palette.lineSubtle, lineWidth: 1))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(attachment.name))
  }

  private func moreTile(remaining: Int) -> some View {
    Button {
      openInPlace { expanded = true }
    } label: {
      VStack(spacing: 2) {
        Text(verbatim: "+\(remaining)")
          .font(Typography.scaled(16, .semibold, relativeTo: .callout))
          .monospacedDigit()
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .minimumScaleFactor(0.75)
        Text("More")
          .font(.caption2)
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
      .padding(6)
      .frame(width: Self.tileSize, height: Self.tileSize)
      .background(Palette.subtle, in: Self.tileShape)
      .overlay(Self.tileShape.strokeBorder(Palette.line, lineWidth: 1))
      .contentShape(Self.tileShape)
    }
    .buttonStyle(.plain)
    .contentShape(.contextMenuPreview, Self.tileShape)
    .optionalContextMenu(contextMenu)
    .accessibilityLabel(Text("Show \(remaining) more"))
  }
}

/// Right-aligned multi-row wrapping layout that packs items left-to-right per row while anchoring
/// every row flush to the trailing edge without ever exceeding a finite proposed width.
private struct TrailingWrapLayout: Layout {
  var spacing: CGFloat = CGFloat(SentAttachmentsLayout.tileSpacing)
  var lineSpacing: CGFloat = CGFloat(SentAttachmentsLayout.tileSpacing)
  var fallbackMaxWidth: CGFloat? = nil

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard !subviews.isEmpty else { return .zero }
    let proposedWidth = GeometrySafety.proposalWidth(proposal.width)
    let limit = resolvedLimit(proposedWidth: proposedWidth)
    let sizes = subviews.map { measuredSize(of: $0, maxWidth: limit) }
    let result = SentAttachmentsLayout.trailingRowFrames(
      itemSizes: sizes,
      maxWidth: limit,
      spacing: spacing,
      lineSpacing: lineSpacing
    )
    let resolvedWidth = proposedWidth.map { min(result.size.width, $0) } ?? result.size.width
    return CGSize(
      width: GeometrySafety.nonNegativeFinite(resolvedWidth),
      height: GeometrySafety.nonNegativeFinite(result.size.height)
    )
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard !subviews.isEmpty else { return }
    let limit = GeometrySafety.nonNegativeFinite(bounds.width)
    let sizes = subviews.map { measuredSize(of: $0, maxWidth: limit) }
    let result = SentAttachmentsLayout.trailingRowFrames(
      itemSizes: sizes,
      maxWidth: limit,
      spacing: spacing,
      lineSpacing: lineSpacing
    )
    let originX = max(bounds.minX, bounds.maxX - result.size.width)
    for (index, frame) in result.frames.enumerated() {
      subviews[index].place(
        at: CGPoint(x: originX + frame.minX, y: bounds.minY + frame.minY),
        proposal: ProposedViewSize(frame.size)
      )
    }
  }

  private func resolvedLimit(proposedWidth: CGFloat?) -> CGFloat {
    if let proposedWidth { return proposedWidth }
    if let fallbackMaxWidth, fallbackMaxWidth.isFinite, fallbackMaxWidth > 0 {
      return fallbackMaxWidth
    }
    return .infinity
  }

  private func measuredSize(of view: LayoutSubview, maxWidth limit: CGFloat) -> CGSize {
    let raw = view.sizeThatFits(.unspecified)
    let rawWidth = GeometrySafety.nonNegativeFinite(raw.width)
    let rawHeight = GeometrySafety.nonNegativeFinite(raw.height)
    if limit.isFinite, rawWidth > limit {
      let constrained = view.sizeThatFits(ProposedViewSize(width: limit, height: nil))
      return CGSize(
        width: GeometrySafety.cappedDimension(constrained.width, max: limit),
        height: GeometrySafety.nonNegativeFinite(constrained.height)
      )
    }
    return CGSize(width: rawWidth, height: rawHeight)
  }
}

extension View {
  @ViewBuilder func optionalContextMenu(_ menu: (() -> AnyView)?) -> some View {
    if let menu {
      contextMenu { menu() }
    } else {
      self
    }
  }
}
