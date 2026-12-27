import AVFoundation
import KettuKit
import SwiftUI

/// What a message or a tool call carries, in the thread: a picture, a clip, a sound, a link, or
/// what cannot show here as a quiet line. `pictureHeight` is the tallest a picture draws.
struct CarriedRef: View {
  let ref: ContentRef
  let entryId: String
  let index: Int
  let model: SessionModel
  var pictureHeight: CGFloat = 288
  @Environment(\.openAttachment) private var openAttachment

  var body: some View {
    switch ref {
    case .image:
      if let item = MediaItem(ref: ref, sessionId: model.id, entryId: entryId, index: index) {
        CarriedPicture(item: item, model: model, maxHeight: pictureHeight)
      }
    case .video:
      if let item = MediaItem(ref: ref, sessionId: model.id, entryId: entryId, index: index) {
        VideoPoster(item: item, model: model)
      }
    case .audio:
      if let source = AudioSource(ref: ref, sessionId: model.id, entryId: entryId, index: index) {
        AudioClipView(source: source, host: model.host)
      }
    case .link(let uri, let name):
      LinkChip(uri: uri, name: name)
    case .attachment(let attachment):
      if let openAttachment {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button {
          openAttachment(attachment)
        } label: {
          HStack(spacing: 6) {
            Image(icon: attachment.type == "folder" ? .folder : .doc)
              .font(Typography.icon(13))
              .foregroundStyle(Palette.iconInk)
              .accessibilityHidden(true)
            Text(verbatim: attachment.name)
              .threadFont(13.5, .medium, relativeTo: .footnote)
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
              .truncationMode(.middle)
          }
          .padding(.horizontal, 10)
          .frame(minHeight: 30)
          .background(Palette.card, in: shape)
          .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
          .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Opens the attachment"))
      } else {
        Text(verbatim: attachment.name).threadFont(12.5, relativeTo: .caption).foregroundStyle(Palette.ink3)
      }
    case .terminal(_, let label), .page(_, let label), .device(_, let label), .unsupported(let label):
      Text(verbatim: label).threadFont(12.5, relativeTo: .caption).foregroundStyle(Palette.ink3)
    case .plugin(let mention):
      Text(verbatim: mention.name).threadFont(12.5, relativeTo: .caption).foregroundStyle(Palette.ink3)
    }
  }
}

/// A picture a message carries, at its size up to the column and `maxHeight`, with its size under
/// it; a tap opens the viewer. Nothing shows until it has loaded, so one that cannot be read
/// leaves no empty box.
struct CarriedPicture: View {
  let item: MediaItem
  let model: SessionModel
  var maxHeight: CGFloat = 288
  @State private var picture: FittedPicture?
  @State private var failed = false
  @Environment(\.displayScale) private var displayScale

  /// The widest it is drawn, in points.
  private static let widest: CGFloat = 600

  var body: some View {
    Group {
      if let picture {
        VStack(alignment: .leading, spacing: 6) {
          Button {
            model.view(item)
          } label: {
            // The edge goes round the fitted picture, not the larger box it may fit in.
            Image(uiImage: picture.image)
              .resizable()
              .scaledToFit()
              .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 0.5)
              )
              .mediaZoomSource(item)
              .frame(maxWidth: min(picture.image.size.width, Self.widest), maxHeight: maxHeight, alignment: .leading)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text(item.name))
          .accessibilityAddTraits(.isImage)
          MediaCaption(name: item.name, facts: [Self.pixels(picture)])
        }
      } else if failed {
        Text("This picture can't be shown here.").threadFont(12.5, relativeTo: .caption).foregroundStyle(Palette.ink3)
      } else {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(Palette.subtle)
          .frame(width: 160, height: min(120, maxHeight))
          .shimmering()
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .task(id: item.id) {
      guard picture == nil else { return }
      do {
        picture = try await MediaLoading.picture(
          item, host: model.host, fitting: CGSize(width: Self.widest, height: maxHeight), scale: displayScale)
      } catch is CancellationError {
      } catch {
        failed = true
      }
    }
  }

  /// "800 × 520".
  static func pixels(_ picture: LoadedPicture) -> String {
    let image = picture.image
    let width = picture.media?.width ?? Int(image.size.width * image.scale)
    let height = picture.media?.height ?? Int(image.size.height * image.scale)
    return "\(width) × \(height)"
  }

  private static func pixels(_ picture: FittedPicture) -> String {
    "\(picture.media?.width ?? Int(picture.pixels.width)) × \(picture.media?.height ?? Int(picture.pixels.height))"
  }
}

/// A picture a tool gave back, in its step's Result: a thumbnail at most 160 points tall, its size
/// beside it, and a tap opens the viewer.
struct ToolPicture: View {
  let item: MediaItem
  let model: SessionModel
  @State private var picture: LoadedPicture?
  @State private var failed = false

  var body: some View {
    Button {
      model.view(item)
    } label: {
      HStack(alignment: .bottom, spacing: 12) {
        Group {
          if let picture {
            let fitted = Self.fitted(picture.image.size)
            Image(uiImage: picture.image)
              .resizable()
              .frame(width: fitted.width, height: fitted.height)
              .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 0.5)
              )
              .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
              .mediaZoomSource(item)
          } else if failed {
            Image(icon: .image).font(Typography.icon(16)).foregroundStyle(Palette.ink3)
              .frame(width: 60, height: 44)
              .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.subtle).frame(width: 74, height: 120)
              .shimmering()
          }
        }
        if let picture {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: CarriedPicture.pixels(picture)).threadFont(13, relativeTo: .footnote)
              .foregroundStyle(Palette.ink2)
              .monospacedDigit()
            Text("Tap to open larger").threadFont(12.5, relativeTo: .caption).foregroundStyle(Palette.ink3)
          }
          .padding(.bottom, 2)
        } else if failed {
          Text("This picture can't be shown here.").threadFont(12.5, relativeTo: .caption)
            .foregroundStyle(Palette.ink3)
        }
        Spacer(minLength: 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(picture == nil)
    .accessibilityLabel(Text("Open larger"))
    .accessibilityAddTraits(.isImage)
    .task(id: item.id) {
      guard picture == nil else { return }
      do {
        picture = try await MediaLoading.picture(item, host: model.host)
      } catch is CancellationError {
      } catch {
        failed = true
      }
    }
  }

  /// The thumbnail's size: the picture fitted within 220 by 160 points, never larger than it is.
  private static func fitted(_ size: CGSize) -> CGSize {
    guard size.width > 0, size.height > 0 else { return CGSize(width: 1, height: 1) }
    let scale = min(1, 220 / size.width, 160 / size.height)
    return CGSize(width: size.width * scale, height: size.height * scale)
  }
}

/// A clip behind its poster: the first frame with a play button and its length, its name and size
/// under it. A tap plays it full screen.
struct VideoPoster: View {
  let item: MediaItem
  let model: SessionModel
  @State private var poster: VideoFacts?

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Button {
        model.view(item)
      } label: {
        ZStack {
          Palette.toast
          if let image = poster?.image {
            Image(uiImage: image).resizable().scaledToFit()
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
        .frame(width: 212, height: 119)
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
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .mediaZoomSource(item)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Video, \(item.name)"))
      MediaCaption(
        name: item.name,
        facts: [poster?.duration.map(AudioClipView.clock), poster?.size.map(FilePreview.bytes)].compactMap(\.self))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .task(id: item.id) {
      guard poster == nil else { return }
      poster = await VideoFacts.read(item, client: model.host.client)
    }
  }
}

/// A clip's first frame, its length and its bytes, read as little of it as AVFoundation needs.
struct VideoFacts {
  var image: UIImage?
  var duration: TimeInterval?
  var size: Int?

  private static var kept: [MediaItem.Source: VideoFacts] = [:]

  static func read(_ item: MediaItem, client: HostClient) async -> VideoFacts {
    if let facts = kept[item.source] { return facts }
    let source = item.source
    let reader: MediaRangeReader? =
      if case .file(let projectPath, let path, let sessionId) = source {
        MediaRangeReader(client: client, projectPath: projectPath, path: path, sessionId: sessionId)
      } else {
        nil
      }
    let read: VideoLoader.Read = { offset, length in
      guard let reader else { return .notMedia }
      return try await reader.read(offset: offset, length: length)
    }
    let fileExtension = (item.name as NSString).pathExtension.lowercased()
    let (events, continuation) = AsyncStream<VideoLoader.Event>.makeStream()
    let loader = VideoLoader(kind: .video, fileExtension: fileExtension, read: read, events: continuation)
    let asset: AVURLAsset
    var facts = VideoFacts()
    if case .carried(let key) = source, let file = CarriedBytes.file(key, name: item.name) {
      asset = AVURLAsset(url: file)
      facts.size = CarriedBytes.data(key)?.count
    } else {
      asset = AVURLAsset(url: VideoLoader.url(name: item.name))
      asset.resourceLoader.setDelegate(loader, queue: loader.queue)
    }
    let learning = Task {
      for await event in events {
        if case .learned(let media) = event { return Optional(media.size) }
      }
      return nil
    }
    if let duration = try? await asset.load(.duration), duration.isNumeric { facts.duration = duration.seconds }
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 780, height: 780)
    if let frame = try? await generator.image(at: .zero).image { facts.image = UIImage(cgImage: frame) }
    loader.cancelAll()
    continuation.finish()
    if facts.size == nil { facts.size = await learning.value }
    kept[source] = facts
    return facts
  }
}

/// A link a message or a tool carries, as a small chip: its site's icon, its name and its site.
struct LinkChip: View {
  let uri: String
  let name: String
  @Environment(\.openFileLink) private var openFileLink
  @Environment(\.threadRefs) private var threadRefs

  private var isLocal: Bool { LocalFileLink.isLocalTarget(uri) }

  var body: some View {
    let url = URL(string: uri)
    let isWeb = url?.scheme == "http" || url?.scheme == "https"
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    Button {
      if let url, threadRefs?.open(url) == true { return }
      if isLocal, let wrapped = LocalFileLink.wrap(target: uri), openFileLink?(wrapped) == true { return }
      if let url { _ = LinkConfirmation.shared.ask(url) }
    } label: {
      HStack(spacing: 6) {
        if isWeb, let url, let icon = SiteIcons.shared.icon(for: url) {
          Image(uiImage: icon).resizable().frame(width: 14, height: 14)
        } else if isLocal {
          let isImage = FilePath.mediaKind(LocalFileLink.splitLineSuffix(uri).path) == .image
          Image(icon: isImage ? .image : .doc).font(Typography.icon(13)).foregroundStyle(Palette.iconInk)
        } else {
          Image(icon: .globe).font(Typography.icon(13)).foregroundStyle(.secondary)
        }
        Text(verbatim: name.isEmpty ? uri : name).threadFont(13.5, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.ink).lineLimit(1)
        if isWeb, let site = url?.host(), !name.isEmpty {
          Text(verbatim: site).threadFont(12.5, relativeTo: .caption).foregroundStyle(Palette.ink3).lineLimit(1)
        }
      }
      .padding(.horizontal, 10)
      .frame(minHeight: 30)
      .background(Palette.card, in: shape)
      .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityHint(Text(verbatim: uri))
    .task(id: uri) { if isWeb, let url { await SiteIcons.shared.load([url]) } }
  }
}

/// The sounds a reply names, each with the player, under it.
struct NamedAudio: View {
  let references: [MediaReference]
  let model: SessionModel
  var topPadding: CGFloat = 0

  init(references: [MediaReference], model: SessionModel, topPadding: CGFloat = 0) {
    self.references = references
    self.model = model
    self.topPadding = topPadding
  }

  init(paths: [String], origin: MediaReference.Origin = .text, model: SessionModel, topPadding: CGFloat = 0) {
    self.references = paths.map { MediaReference(path: $0, origin: origin) }
    self.model = model
    self.topPadding = topPadding
  }

  var body: some View {
    if let projectPath = model.folder ?? model.projectPath {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(references, id: \.self) { reference in
          AudioClipView(
            source: AudioSource(path: reference.path, projectPath: projectPath, sessionId: model.id),
            host: model.host,
            hideMissing: MediaReferences.shouldHideFailure(origin: reference.origin, path: reference.path),
            topPadding: topPadding)
        }
      }
    }
  }
}
