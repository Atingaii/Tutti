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
  @Environment(\.displayScale) private var displayScale

  private enum Outcome {
    case image(UIImage)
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
                  if case .image(let image) = entry.outcome {
                    InlineMedia.PictureButton(
                      item: entry.item, image: image, model: model, rowHeight: NamedMedia.rowHeight)
                  }
                }
              }
            }
            .scrollClipDisabled()
          } else if let only = pictures.first, case .image(let image) = only.outcome {
            InlineMedia.PictureButton(item: only.item, image: image, model: model, rowHeight: nil)
          }
          ForEach(rest, id: \.item.id) { entry in
            switch entry.outcome {
            case .video:
              VideoPoster(item: entry.item, model: model)
            case .failed(let failure, let message):
              InlineMedia.FailureCard(name: entry.item.name, message: message, retries: failure?.retries ?? true) {
                MediaLoading.invalidateAvailability(for: entry.item, host: model.host)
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
    .task(id: LoadKey(ids: items.map(\.id), scale: displayScale, attempts: attempts)) {
      await loadAll()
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
    guard !pending.isEmpty else { return }
    let pendingSources = Set(pending.map(\.source))
    inFlight.formUnion(pendingSources)
    defer { inFlight.subtract(pendingSources) }

    await withTaskGroup(of: (MediaItem.Source, Outcome?).self) { group in
      for item in pending {
        group.addTask {
          await Self.fetch(item, host: host, fitting: fitSize, scale: scale)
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
        let read = try await host.client.readMediaWithFallback(
          projectPath: projectPath, path: path, sessionId: sessionId, length: 0)
        let availability = MediaAvailability(read)
        await MainActor.run { MediaLoading.recordAvailability(availability, for: item, host: host) }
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
      return (item.source, .image(fitted.image))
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
  @Environment(\.displayScale) private var displayScale

  /// The most a picture on its own is drawn at, in points.
  static let largest = CGSize(width: 600, height: 360)

  private enum Load {
    case loading
    case ready(UIImage)
    case failed(MediaFailure?, String)
  }

  private struct LoadKey: Equatable {
    let id: MediaItem.Source
    let attempt: Int
    let scale: CGFloat
  }

  var body: some View {
    Group {
      if item.kind == .video {
        VideoPoster(item: item, model: model)
      } else {
        picture
          .task(id: LoadKey(id: item.id, attempt: attempt, scale: displayScale)) {
            await load()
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
    case .ready(let image):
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
        MediaLoading.invalidateAvailability(for: item, host: model.host)
        state = .loading
        attempt += 1
      }
    }
  }

  private func load() async {
    state = .loading
    let size = rowHeight.map { CGSize(width: 600, height: $0) } ?? Self.largest
    do {
      let fitted = try await MediaLoading.picture(item, host: model.host, fitting: size, scale: displayScale)
      guard !Task.isCancelled else { return }
      state = .ready(fitted.image)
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
/// its bytes, or a file's name.
struct SentAttachments: View {
  let attachments: [Attachment]
  let model: SessionModel
  /// Optional long-press context menu shared with the parent message bubble.
  var contextMenu: (() -> AnyView)? = nil

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    HStack(spacing: 6) {
      Spacer(minLength: 48)
      ForEach(attachments, id: \.id) { attachment in
        Group {
          if let item = MediaItem(attachment: attachment, sessionId: model.id) {
            Button {
              model.view(item)
            } label: {
              tile(attachment).mediaZoomSource(item)
            }
            .buttonStyle(.plain)
          } else {
            tile(attachment)
          }
        }
        .contentShape(.contextMenuPreview, shape)
        .optionalContextMenu(contextMenu)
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

  private func tile(_ attachment: Attachment) -> some View {
    Group {
      if let thumb = Self.cachedThumb(id: attachment.id, dataURL: attachment.thumb) {
        Image(uiImage: thumb).resizable().scaledToFill()
      } else {
        VStack(spacing: 4) {
          Image(icon: attachment.type == "image" ? .image : .doc).font(Typography.icon(20))
            .accessibilityHidden(true).foregroundStyle(Palette.iconInk)
          Text(attachment.name).font(.caption2).foregroundStyle(Palette.ink2).lineLimit(2)
            .multilineTextAlignment(.center)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.subtle)
      }
    }
    .frame(width: 72, height: 72)
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.lineSubtle, lineWidth: 1))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(attachment.name))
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
