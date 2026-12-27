import KettuKit
import SwiftUI

/// Native rendering for a `ui gallery` reply card: frames one full-width image or a responsive
/// strip of images without cropping, loads local files through `MediaLoading` (with zoom-to-viewer
/// support, file-change revalidation, and reconnect retry), and confirms external web links before
/// opening.
struct ReplyGalleryCard: View {
  let card: ReplyCard
  let model: SessionModel
  let projectPath: String?

  @State private var cardWidth: CGFloat = 0

  private static let cardCornerRadius: CGFloat = 14
  private static let stageCornerRadius: CGFloat = 10
  private static let horizontalPadding: CGFloat = 14
  private static let tileSpacing: CGFloat = 10
  private static let stripStageHeight: CGFloat = 236
  private static let singleStageMaxHeight: CGFloat = 320

  private var innerWidth: CGFloat {
    let raw = cardWidth > 0 ? cardWidth - Self.horizontalPadding * 2 : 320
    return max(200, raw)
  }

  var body: some View {
    let items = card.galleryItems
    let shape = RoundedRectangle(cornerRadius: Self.cardCornerRadius, style: .continuous)

    VStack(alignment: .leading, spacing: 12) {
      if let title = card.title {
        Text(verbatim: title)
          .threadFont(15, .semibold, relativeTo: .callout)
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, Self.horizontalPadding)
      }

      if items.isEmpty && !card.done {
        streamingPlaceholders
      } else if items.count == 1, let only = items.first {
        GalleryTile(
          item: only,
          model: model,
          projectPath: projectPath,
          layout: .single(maxWidth: innerWidth, maxHeight: Self.singleStageMaxHeight)
        )
        .padding(.horizontal, Self.horizontalPadding)
      } else if items.count >= 2 {
        multiItemStrip(items)
      }

      if let note = card.note {
        Text(verbatim: note)
          .threadFont(13, relativeTo: .footnote)
          .foregroundStyle(Palette.threadMuted)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, Self.horizontalPadding)
      }
    }
    .padding(.vertical, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.card, in: shape)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
    .clipShape(shape)
    .onGeometryChange(for: CGFloat.self) { proxy in
      GeometrySafety.nonNegativeFinite(proxy.size.width)
    } action: { next in
      guard next > 0, GeometrySafety.valueChangedMeaningfully(from: cardWidth, to: next) else { return }
      cardWidth = next
    }
    .accessibilityElement(children: .contain)
    .modifier(OptionalAccessibilityLabel(text: card.title))
  }

  /// Side-by-side grid when 2 or 3 tiles each have at least 220pt (such as iPad or landscape),
  /// otherwise a smooth horizontal strip with edge-to-edge scrolling inside the card.
  @ViewBuilder private func multiItemStrip(_ items: [ReplyCard.GalleryItem]) -> some View {
    let gap = Self.tileSpacing
    let fitsTwo = items.count == 2 && (innerWidth - gap) / 2 >= 220
    let fitsThree = items.count == 3 && (innerWidth - gap * 2) / 3 >= 220

    if fitsTwo || fitsThree {
      let columns = CGFloat(items.count)
      let tileWidth = ((innerWidth - gap * (columns - 1)) / columns).rounded(.down)
      HStack(alignment: .top, spacing: gap) {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
          GalleryTile(
            item: item,
            model: model,
            projectPath: projectPath,
            layout: .strip(width: tileWidth, height: Self.stripStageHeight)
          )
        }
      }
      .padding(.horizontal, Self.horizontalPadding)
    } else {
      let tileWidth = Self.stripTileWidth(for: innerWidth)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: gap) {
          ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            GalleryTile(
              item: item,
              model: model,
              projectPath: projectPath,
              layout: .strip(width: tileWidth, height: Self.stripStageHeight)
            )
          }
        }
      }
      .contentMargins(.horizontal, Self.horizontalPadding, for: .scrollContent)
    }
  }

  private var streamingPlaceholders: some View {
    let tileWidth = Self.stripTileWidth(for: innerWidth)
    let stageShape = RoundedRectangle(cornerRadius: Self.stageCornerRadius, style: .continuous)
    return ScrollView(.horizontal, showsIndicators: false) {
      HStack(alignment: .top, spacing: Self.tileSpacing) {
        ForEach(0..<2, id: \.self) { _ in
          VStack(alignment: .leading, spacing: 8) {
            stageShape
              .fill(Palette.subtle)
              .frame(width: tileWidth, height: Self.stripStageHeight)
              .overlay(stageShape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
              .shimmering()
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .fill(Palette.subtle)
              .frame(width: tileWidth * 0.62, height: 12)
              .shimmering()
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .fill(Palette.subtle)
              .frame(width: tileWidth * 0.4, height: 10)
              .shimmering()
          }
          .frame(width: tileWidth, alignment: .leading)
        }
      }
    }
    .contentMargins(.horizontal, Self.horizontalPadding, for: .scrollContent)
    .accessibilityHidden(true)
  }

  private static func stripTileWidth(for innerWidth: CGFloat) -> CGFloat {
    let preferred = min(244, max(216, (innerWidth * 0.74).rounded()))
    return min(preferred, max(180, innerWidth - 24))
  }

  /// Parses an explicit `http://` or `https://` URL with a valid host.
  static func webURL(for rawPath: String) -> URL? {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed),
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      url.host() != nil
    else { return nil }
    return url
  }
}

private struct OptionalAccessibilityLabel: ViewModifier {
  let text: String?

  func body(content: Content) -> some View {
    if let text, !text.isEmpty {
      content.accessibilityLabel(Text(verbatim: text))
    } else {
      content
    }
  }
}

private struct GalleryTile: View {
  enum Layout {
    case single(maxWidth: CGFloat, maxHeight: CGFloat)
    case strip(width: CGFloat, height: CGFloat)

    var fixedWidth: CGFloat? {
      if case .strip(let width, _) = self { width } else { nil }
    }

    var placeholderHeight: CGFloat {
      switch self {
      case .single: 200
      case .strip(_, let height): height
      }
    }

    var fitSize: CGSize {
      switch self {
      case .single: CGSize(width: 640, height: 360)
      case .strip: CGSize(width: 360, height: 260)
      }
    }
  }

  let item: ReplyCard.GalleryItem
  let model: SessionModel
  let projectPath: String?
  let layout: Layout

  private enum Target {
    case media(MediaItem)
    case web(URL)
    case file(path: String, displayName: String)
  }

  private var target: Target {
    if let url = ReplyGalleryCard.webURL(for: item.path) {
      return .web(url)
    }
    if let projectPath,
      let localPath = MediaReferences.localMediaPath(item.path),
      let mediaItem = MediaItem(path: localPath, projectPath: projectPath, sessionId: model.id)
    {
      return .media(mediaItem)
    }
    return .file(path: item.path, displayName: MediaReferences.displayName(for: item.path))
  }

  private var accessibleTitle: String {
    if !item.caption.isEmpty { return item.caption }
    if let url = ReplyGalleryCard.webURL(for: item.path) {
      return url.host(percentEncoded: false) ?? url.absoluteString
    }
    return MediaReferences.displayName(for: item.path)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      switch target {
      case .media(let mediaItem) where mediaItem.kind == .video:
        GalleryVideoStage(item: mediaItem, accessibleTitle: accessibleTitle, model: model, layout: layout)
      case .media(let mediaItem):
        GalleryImageStage(item: mediaItem, accessibleTitle: accessibleTitle, model: model, layout: layout)
      case .web(let url):
        GalleryLinkStage(url: url, accessibleTitle: accessibleTitle, layout: layout)
      case .file(let path, let displayName):
        GalleryFileFallbackStage(path: path, displayName: displayName, layout: layout)
      }

      if !item.caption.isEmpty || !item.detail.isEmpty {
        captionBlock
      }
    }
    .frame(width: layout.fixedWidth, alignment: .leading)
    .frame(maxWidth: layout.fixedWidth == nil ? .infinity : nil, alignment: .leading)
  }

  private var captionBlock: some View {
    VStack(alignment: .leading, spacing: 2) {
      if !item.caption.isEmpty {
        let weight: Font.Weight =
          if !item.detail.isEmpty {
            .semibold
          } else if item.caption.count > 28 {
            .regular
          } else {
            .medium
          }
        Text(verbatim: item.caption)
          .threadFont(13.5, weight, relativeTo: .footnote)
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
      }
      if !item.detail.isEmpty {
        Text(verbatim: item.detail)
          .threadFont(12.5, relativeTo: .caption)
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct GalleryImageStage: View {
  let item: MediaItem
  let accessibleTitle: String
  let model: SessionModel
  let layout: GalleryTile.Layout

  @State private var loadState: LoadState = .loading
  @State private var attempt = 0
  @State private var refreshGeneration: UInt64 = 0
  @Environment(\.displayScale) private var displayScale

  private static let stageShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

  private enum LoadState {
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
    stageContent
      .task(id: LoadKey(id: item.id, attempt: attempt, scale: displayScale, refreshGeneration: refreshGeneration)) {
        await load()
      }
      .onChange(of: fileMediaGeneration) { _, _ in
        guard item.isMutableFile else { return }
        refreshGeneration &+= 1
      }
      .onReceive(NotificationCenter.default.publisher(for: MediaLoading.didChangeFileNotification)) { notification in
        guard item.isMutableFile,
          let changedKey = MediaLoading.changedCacheKey(from: notification),
          changedKey == item.cacheKey(hostId: model.host.id)
        else { return }
        refreshGeneration &+= 1
      }
      .onChange(of: model.host.state.isConnected) { _, isConnected in
        if isConnected, case .failed(let failure, _) = loadState, failure == nil {
          attempt += 1
        }
      }
  }

  @ViewBuilder private var stageContent: some View {
    switch loadState {
    case .loading:
      Self.stageShape
        .fill(Palette.subtle)
        .frame(width: layout.fixedWidth, height: layout.placeholderHeight)
        .frame(maxWidth: layout.fixedWidth == nil ? .infinity : nil)
        .overlay(Self.stageShape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
        .shimmering()
        .accessibilityHidden(true)

    case .ready(let image, _, _, _):
      Button {
        model.view(item)
      } label: {
        framedImage(image)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(verbatim: accessibleTitle))
      .accessibilityAddTraits(.isImage)
      .accessibilityHint(Text("Tap to open larger"))

    case .failed(let failure, let message):
      let retries = failure?.retries ?? true
      if retries {
        Button {
          MediaLoading.invalidateItem(item, host: model.host)
          loadState = .loading
          attempt += 1
        } label: {
          failureStage(message: message, retries: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(item.name), \(message)"))
        .accessibilityHint(Text("Try again"))
      } else {
        failureStage(message: message, retries: false)
          .accessibilityElement(children: .combine)
      }
    }
  }

  @ViewBuilder private func framedImage(_ image: UIImage) -> some View {
    switch layout {
    case .single(let maxWidth, let maxHeight):
      ZStack {
        Palette.subtle
        Image(uiImage: image)
          .resizable()
          .scaledToFit()
          .frame(
            maxWidth: min(image.size.width, maxWidth),
            maxHeight: min(image.size.height, maxHeight))
      }
      .frame(maxWidth: .infinity, minHeight: min(140, maxHeight))
      .clipShape(Self.stageShape)
      .overlay(Self.stageShape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
      .mediaZoomSource(item)
      .contentShape(Self.stageShape)

    case .strip(let width, let height):
      ZStack {
        Palette.subtle
        Image(uiImage: image)
          .resizable()
          .scaledToFit()
          .frame(
            maxWidth: min(image.size.width, width),
            maxHeight: min(image.size.height, height))
      }
      .frame(width: width, height: height)
      .clipShape(Self.stageShape)
      .overlay(Self.stageShape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
      .mediaZoomSource(item)
      .contentShape(Self.stageShape)
    }
  }

  private func failureStage(message: String, retries: Bool) -> some View {
    VStack(spacing: 8) {
      GalleryBrokenImageIcon()
      Text(verbatim: item.name)
        .font(Typography.mono(12, relativeTo: .caption))
        .foregroundStyle(Palette.ink2)
        .lineLimit(2)
        .truncationMode(.middle)
        .multilineTextAlignment(.center)
      Text(verbatim: message)
        .threadFont(11.5, relativeTo: .caption2)
        .foregroundStyle(Palette.ink3)
        .lineLimit(2)
        .multilineTextAlignment(.center)
      if retries {
        HStack(spacing: 4) {
          Image(icon: .refresh)
            .font(Typography.icon(12, .medium))
            .accessibilityHidden(true)
          Text("Try again")
            .threadFont(12, .medium, relativeTo: .caption)
        }
        .foregroundStyle(Palette.control)
        .padding(.top, 2)
      }
    }
    .padding(14)
    .frame(width: layout.fixedWidth, height: layout.placeholderHeight)
    .frame(maxWidth: layout.fixedWidth == nil ? .infinity : nil)
    .background(Palette.subtle, in: Self.stageShape)
    .overlay(Self.stageShape.strokeBorder(Palette.line, lineWidth: 0.5))
    .contentShape(Self.stageShape)
  }

  private func load() async {
    let fitSize = layout.fitSize
    if case .ready(_, let loadedSource, let loadedScale, let currentRevision) = loadState,
      loadedSource == item.source,
      loadedScale == displayScale,
      item.isMutableFile
    {
      do {
        if let updated = try await MediaLoading.revalidateFitted(
          item, host: model.host, fitting: fitSize, scale: displayScale, currentRevision: currentRevision)
        {
          guard !Task.isCancelled else { return }
          loadState = .ready(updated.image, source: item.source, scale: displayScale, revision: updated.revision)
        }
      } catch is CancellationError {
      } catch let failure as MediaFailure {
        guard !Task.isCancelled else { return }
        loadState = .failed(failure, failure.localizedDescription)
      } catch {
        // Keep the existing image visible if background revalidation hits a transient error.
      }
      return
    }
    loadState = .loading
    do {
      let fitted = try await MediaLoading.picture(item, host: model.host, fitting: fitSize, scale: displayScale)
      guard !Task.isCancelled else { return }
      loadState = .ready(fitted.image, source: item.source, scale: displayScale, revision: fitted.revision)
    } catch is CancellationError {
    } catch {
      guard !Task.isCancelled else { return }
      loadState = .failed(error as? MediaFailure, error.localizedDescription)
    }
  }
}

private struct GalleryVideoStage: View {
  let item: MediaItem
  let accessibleTitle: String
  let model: SessionModel
  let layout: GalleryTile.Layout

  @State private var poster: VideoFacts?

  private static let stageShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

  var body: some View {
    Button {
      model.view(item)
    } label: {
      ZStack {
        Palette.toast
        if let image = poster?.image {
          Image(uiImage: image)
            .resizable()
            .scaledToFit()
        }
        Image(icon: .play)
          .font(Typography.icon(18))
          .foregroundStyle(.white)
          .padding(.leading, 2)
          .frame(width: 42, height: 42)
          .background(.ultraThinMaterial.opacity(0.9), in: Circle())
          .environment(\.colorScheme, .dark)
          .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
      }
      .frame(width: layout.fixedWidth, height: layout.placeholderHeight)
      .frame(maxWidth: layout.fixedWidth == nil ? .infinity : nil)
      .overlay(alignment: .bottomTrailing) {
        if let duration = poster?.duration {
          Text(verbatim: AudioClipView.clock(duration))
            .font(.system(size: 11.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(7)
        }
      }
      .clipShape(Self.stageShape)
      .overlay(Self.stageShape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
      .mediaZoomSource(item)
      .contentShape(Self.stageShape)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Video, \(accessibleTitle)"))
    .task(id: item.id) {
      guard poster == nil else { return }
      poster = await VideoFacts.read(item, client: model.host.client)
    }
  }
}

private struct GalleryLinkStage: View {
  let url: URL
  let accessibleTitle: String
  let layout: GalleryTile.Layout

  private static let stageShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

  private var hostLabel: String {
    let host = url.host(percentEncoded: false) ?? url.absoluteString
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }

  private var pathLabel: String? {
    let path = url.path(percentEncoded: false)
    guard !path.isEmpty, path != "/" else { return nil }
    return path
  }

  var body: some View {
    Button {
      _ = LinkConfirmation.shared.ask(url)
    } label: {
      VStack(spacing: 8) {
        Group {
          if let icon = SiteIcons.shared.icon(for: url) {
            Image(uiImage: icon)
              .resizable()
              .frame(width: 18, height: 18)
          } else {
            Image(icon: .globe)
              .font(Typography.icon(17))
              .foregroundStyle(Palette.iconInk)
          }
        }
        .frame(width: 38, height: 38)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
        )
        .accessibilityHidden(true)

        Text(verbatim: hostLabel)
          .threadFont(13.5, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .truncationMode(.middle)

        if let pathLabel {
          Text(verbatim: pathLabel)
            .font(Typography.mono(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .truncationMode(.middle)
        }

        HStack(spacing: 4) {
          Text("Open")
            .threadFont(12, .medium, relativeTo: .caption)
          Image(icon: .openLink)
            .font(Typography.icon(12, .medium))
            .accessibilityHidden(true)
        }
        .foregroundStyle(Palette.link)
        .padding(.top, 2)
      }
      .padding(14)
      .frame(width: layout.fixedWidth, height: layout.placeholderHeight)
      .frame(maxWidth: layout.fixedWidth == nil ? .infinity : nil)
      .background(Palette.subtle, in: Self.stageShape)
      .overlay(Self.stageShape.strokeBorder(Palette.line, lineWidth: 0.5))
      .contentShape(Self.stageShape)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(verbatim: accessibleTitle))
    .accessibilityHint(Text(verbatim: url.absoluteString))
    .task(id: url) {
      await SiteIcons.shared.load([url])
    }
  }
}

private struct GalleryFileFallbackStage: View {
  let path: String
  let displayName: String
  let layout: GalleryTile.Layout

  @Environment(\.openFileLink) private var openFileLink

  private static let stageShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

  private var wrappedLink: URL? {
    guard openFileLink != nil, LocalFileLink.isLocalTarget(path) else { return nil }
    return LocalFileLink.wrap(target: path)
  }

  var body: some View {
    if let wrappedLink, let openFileLink {
      Button {
        _ = openFileLink(wrappedLink)
      } label: {
        content
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(verbatim: displayName))
    } else {
      content
        .accessibilityElement(children: .combine)
    }
  }

  private var content: some View {
    VStack(spacing: 8) {
      GalleryBrokenImageIcon()
      Text(verbatim: displayName)
        .font(Typography.mono(12, relativeTo: .caption))
        .foregroundStyle(Palette.ink2)
        .lineLimit(2)
        .truncationMode(.middle)
        .multilineTextAlignment(.center)
      Text("This picture can't be shown here.")
        .threadFont(11.5, relativeTo: .caption2)
        .foregroundStyle(Palette.ink3)
        .lineLimit(2)
        .multilineTextAlignment(.center)
    }
    .padding(14)
    .frame(width: layout.fixedWidth, height: layout.placeholderHeight)
    .frame(maxWidth: layout.fixedWidth == nil ? .infinity : nil)
    .background(Palette.subtle, in: Self.stageShape)
    .overlay(Self.stageShape.strokeBorder(Palette.line, lineWidth: 0.5))
    .contentShape(Self.stageShape)
  }
}

private struct GalleryBrokenImageIcon: View {
  var body: some View {
    ZStack {
      Image(icon: .image)
        .font(Typography.icon(22))
        .foregroundStyle(Palette.ink3)
      Rectangle()
        .fill(Palette.ink3)
        .frame(width: 24, height: 1.5)
        .overlay {
          Rectangle()
            .fill(Palette.subtle)
            .frame(width: 24, height: 1.5)
            .offset(y: -1.5)
        }
        .rotationEffect(.degrees(-45))
    }
    .frame(width: 28, height: 28)
    .accessibilityHidden(true)
  }
}
