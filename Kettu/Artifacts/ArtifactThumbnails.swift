import KettuKit
import Observation
import SwiftUI
import UIKit
import WebKit

/// A card's thumbnail: a version rendered offscreen in the same locked-down web view as the
/// viewer, a page at the desktop's width and as tall as a library card's sheet, a few at a time in
/// the order cards ask, and kept in memory; a type's content is drawn natively, as its viewer draws
/// it. The host's list carries no thumbnails, so the device makes its own. A page is pictured only
/// once it has loaded, never blank while its styles or fonts are still on their way; one that could
/// not load is tried again the next time its card shows.
@Observable
final class ArtifactThumbnails {
  static let shared = ArtifactThumbnails()

  enum Thumbnail {
    case ready(UIImage)
    /// A type's content, which the card draws itself.
    case typed(TypedPreview)
    /// A version this app has no viewer for, so there is nothing to picture.
    case unknown
    case failed
  }

  /// A canvas's pages in its thumbnail, as shares of its width and height, for their outlines.
  struct PageBox: Hashable {
    var left: Double
    var top: Double
    var width: Double
    var height: Double
  }

  private(set) var made: [String: Thumbnail] = [:]
  private(set) var pages: [String: [PageBox]] = [:]
  @ObservationIgnored private var order: [String] = []
  @ObservationIgnored private var waiting: [(key: String, client: HostClient, summary: ArtifactSummary, dark: Bool)] =
    []
  @ObservationIgnored private var running = 0
  /// In-flight thumbnail render tasks, cancelled once no on-screen card needs that key.
  @ObservationIgnored private var inFlight: [String: Task<Void, Never>] = [:]
  /// Active on-screen card references per thumbnail key, preventing one disappearing card from
  /// cancelling a render still needed by another card for the same artifact version.
  @ObservationIgnored private var activeCounts: [String: Int] = [:]
  /// Coalesced staggered pump task so opening an Artifacts list never allocates multiple
  /// `WKWebView` instances back-to-back in the same main-thread frame.
  @ObservationIgnored private var pumpTask: Task<Void, Never>?

  /// About two screens of cards; older ones render again when asked for.
  private static let kept = 48
  /// Wide enough for a library card's sheet on a 3x display.
  private static let outputWidth: CGFloat = 330
  /// A slow page holds one of these, not every card behind it.
  private static let parallel = 3
  /// WebKit gives up on a resource after 60 s, and the page then finishes loading without it.
  private static let loadWait: Duration = .seconds(65)
  private static let settle: Duration = .milliseconds(400)
  private static let paintWait: Duration = .seconds(2)

  /// A page follows the color mode, so its picture in one mode is not the other's.
  static func key(hostId: String, _ summary: ArtifactSummary, dark: Bool) -> String {
    "\(hostId)/\(summary.id)/\(summary.version)/\(dark ? "dark" : "light")"
  }

  /// Queues the card's thumbnail in the card's color mode, unless it is made, running, or waiting.
  func ask(hostId: String, client: HostClient, summary: ArtifactSummary, dark: Bool) {
    let key = Self.key(hostId: hostId, summary, dark: dark)
    activeCounts[key, default: 0] += 1
    guard made[key] == nil, inFlight[key] == nil, !waiting.contains(where: { $0.key == key }) else { return }
    waiting.append((key, client, summary, dark))
    pump()
  }

  /// Releases one card's claim on a thumbnail key; once no card holds it, any pending or running
  /// render is cancelled, and a failed entry is cleared so the next appearance retries.
  func drop(key: String) {
    let left = (activeCounts[key] ?? 0) - 1
    if left > 0 {
      activeCounts[key] = left
      return
    }
    activeCounts.removeValue(forKey: key)
    waiting.removeAll { $0.key == key }
    inFlight.removeValue(forKey: key)?.cancel()
    if case .failed = made[key] { made[key] = nil }
  }

  /// Whether its card found that this app has no viewer for it, which the host's list does not say.
  func isUnknown(hostId: String, _ summary: ArtifactSummary) -> Bool {
    [false, true].contains { dark in
      if case .unknown = made[Self.key(hostId: hostId, summary, dark: dark)] { true } else { false }
    }
  }

  func drop(hostId: String, summary: ArtifactSummary, dark: Bool) {
    drop(key: Self.key(hostId: hostId, summary, dark: dark))
  }

  /// Drops cached thumbnails that are not currently visible on screen, on memory pressure.
  func trimMemory() {
    let keep = Set(activeCounts.keys)
    for key in order where !keep.contains(key) {
      made[key] = nil
      pages[key] = nil
    }
    order.removeAll { !keep.contains($0) }
  }

  private func pump() {
    guard pumpTask == nil, running < Self.parallel, !waiting.isEmpty else { return }
    pumpTask = Task { [weak self] in
      defer { self?.pumpTask = nil }
      // Let the current SwiftUI layout/paint frame commit before instantiating offscreen WebViews.
      await Task.yield()
      while let self, !Task.isCancelled, self.running < Self.parallel, !self.waiting.isEmpty {
        let shouldStagger = self.running > 0
        if shouldStagger {
          try? await Task.sleep(for: .milliseconds(25))
          guard !Task.isCancelled, self.running < Self.parallel, !self.waiting.isEmpty else { break }
        }
        let next = self.waiting.removeFirst()
        self.running += 1
        let key = next.key
        self.inFlight[key] = Task { [weak self] in
          guard let self else { return }
          let (thumbnail, boxes) = await self.render(client: next.client, summary: next.summary, dark: next.dark)
          self.inFlight.removeValue(forKey: key)
          if !Task.isCancelled {
            self.settle(key, thumbnail, boxes)
          }
          self.running -= 1
          self.pump()
        }
      }
    }
  }

  /// The viewport a version is rendered at: a canvas's pages laid out at the desktop's 1280 by
  /// 800, a page 1280 wide and as tall as a library card's portrait sheet, whose top the thread's
  /// 16:10 card shows as before.
  static func viewport(canvas: Bool) -> CGSize {
    canvas
      ? CGSize(width: Artifacts.thumbnailWidth, height: Artifacts.thumbnailHeight)
      : CGSize(width: Artifacts.thumbnailWidth, height: (Artifacts.thumbnailWidth * sheetAspect).rounded())
  }

  /// A library card's sheet, 104 by 120.
  static let sheetAspect: CGFloat = 120.0 / 104

  private func settle(_ key: String, _ thumbnail: Thumbnail, _ boxes: [PageBox]?) {
    made[key] = thumbnail
    pages[key] = boxes
    order.removeAll { $0 == key }
    order.append(key)
    while order.count > Self.kept {
      let old = order.removeFirst()
      made[old] = nil
      pages[old] = nil
    }
  }

  private func render(client: HostClient, summary: ArtifactSummary, dark: Bool) async -> (Thumbnail, [PageBox]?) {
    let handler = ArtifactSchemeHandler(client: client, artifactId: summary.id)
    guard let content = try? await handler.content(summary.version) else { return (.failed, nil) }
    if content.isUnknown { return (.unknown, nil) }
    if let type = content.type {
      return (
        await TypedPreview.read(type, version: content.version, files: handler).map(Thumbnail.typed) ?? .failed, nil
      )
    }
    // A canvas's pages: a document's first canvas, or what an older canvas's entry marks.
    let pages: [PlacedPage]?
    if content.isCanvasDocument {
      guard let data = try? await handler.file(content.version, path: ArtifactPaths.canvas),
        let found = (try? CanvasDocument.parse(data))?.thumbnailPages(has: content.has)
      else { return (.failed, nil) }
      pages = found
    } else {
      let layout = Canvas.layout(Canvas.rows(html: content.html))
      pages = layout.pages.count >= 2 ? layout.pages : nil
    }
    guard let configuration = await ArtifactWeb.configuration(handler),
      let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first
    else { return (.failed, nil) }
    let canvas = pages != nil
    let guardian = ArtifactWebGuard(origin: handler.origin)
    let view = ArtifactWeb.webView(configuration, guard: guardian)
    // The page draws in the mode the card asked for, whatever the window is in when it renders.
    view.overrideUserInterfaceStyle = dark ? .dark : .light
    let size = Self.viewport(canvas: canvas)
    view.frame = CGRect(origin: .zero, size: size)
    view.isUserInteractionEnabled = false
    view.scrollView.isScrollEnabled = false
    view.isOpaque = !canvas
    view.backgroundColor = canvas ? .clear : .white
    view.underPageBackgroundColor = canvas ? .clear : .white
    // In the window so WebKit draws it, under the app's views and scaled to fit the screen; a
    // snapshot keeps the view's alpha, so it stays opaque.
    view.transform = CGAffineTransform(scaleX: 0.25, y: 0.25)
    view.center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
    window.insertSubview(view, at: 0)
    defer { view.removeFromSuperview() }

    let url = canvas ? handler.thumbnailURL(version: summary.version) : handler.url(version: summary.version)
    guardian.home = url
    let loaded = AsyncStream<Bool> { continuation in
      guardian.onLoaded = { continuation.yield(true) }
      guardian.onFailed = { continuation.yield(false) }
      guardian.onStopped = { continuation.yield(false) }
    }
    view.load(URLRequest(url: url))
    // A snapshot taken before the page loaded is white wherever a style or font it waits for has
    // not come, and would stand for the version from then on; a page that never loads gets none.
    let finished = await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        for await done in loaded { return done }
        return false
      }
      group.addTask {
        try? await Task.sleep(for: Self.loadWait)
        return false
      }
      let first = await group.next() ?? false
      group.cancelAll()
      return first
    }
    guard finished else { return (.failed, nil) }
    await painted(view)
    try? await Task.sleep(for: Self.settle)
    let snapshot = WKSnapshotConfiguration()
    snapshot.rect = CGRect(origin: .zero, size: size)
    snapshot.snapshotWidth = NSNumber(value: Double(Self.outputWidth))
    // 已在 painted() 等待双 rAF + settle 完成渲染，关闭 afterScreenUpdates 避免阻塞主线程同步等窗口提交。
    snapshot.afterScreenUpdates = false
    guard !Task.isCancelled, let image = try? await view.takeSnapshot(configuration: snapshot) else {
      return (.failed, nil)
    }
    guard let pages else { return (.ready(image), nil) }
    let fit = Canvas.thumbnailFit(pages)
    let boxes = pages.prefix(Artifacts.thumbnailPages).map { placed in
      PageBox(
        left: (fit.x + placed.x * fit.scale) / Artifacts.thumbnailWidth,
        top: (fit.y + placed.y * fit.scale) / Artifacts.thumbnailHeight,
        width: placed.page.width * fit.scale / Artifacts.thumbnailWidth,
        height: placed.page.height * fit.scale / Artifacts.thumbnailHeight)
    }
    return (.ready(image), boxes)
  }

  /// Waits for the page to draw what it loaded, its frames' included: its fonts, then two frames
  /// of the screen; a page that never gets there, or stops answering, is captured as it is.
  private func painted(_ view: WKWebView) async {
    await withCheckedContinuation { continuation in
      let once = Once(continuation)
      view.callAsyncJavaScript(
        "await document.fonts.ready; await new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)))",
        in: nil, in: .defaultClient
      ) { _ in once.resume() }
      Task {
        try? await Task.sleep(for: Self.paintWait)
        once.resume()
      }
    }
  }
}

/// A wait that the first of several events ends.
private final class Once {
  private var continuation: CheckedContinuation<Void, Never>?

  init(_ continuation: CheckedContinuation<Void, Never>) {
    self.continuation = continuation
  }

  func resume() {
    continuation?.resume()
    continuation = nil
  }
}

/// A type's content as a card shows it: a deck's first slide, a document's opening.
struct TypedPreview {
  enum Content {
    case slides(SlideDeck)
    case document([DocumentBlock])
    case sheet(Workbook)
  }

  let content: Content
  let version: Int
  let files: ArtifactSchemeHandler

  /// Enough of a document to fill a card, cut at a paragraph's end.
  private nonisolated static let documentChars = 3_000

  static func read(_ type: ArtifactTypeInfo, version: Int, files: ArtifactSchemeHandler) async -> TypedPreview? {
    guard let name = ArtifactTypeName(rawValue: type.name), type.format == name.format,
      let data = try? await files.file(version, path: name.entry)
    else { return nil }
    switch name {
    case .slides:
      // 幻灯片与文档缩略图解析迁至后台线程，避免打开 Artifacts 列表时阻塞主线程。
      let deck = await Task.detached(priority: .userInitiated) { try? SlideDeck.parse(data) }.value
      guard let deck, !deck.slides.isEmpty else { return nil }
      return TypedPreview(content: .slides(deck), version: version, files: files)
    case .document:
      let blocks = await Task.detached(priority: .userInitiated) {
        var text = String(decoding: data, as: UTF8.self)
        if text.count > documentChars {
          text = String(text.prefix(documentChars))
          if let end = text.range(of: "\n\n", options: .backwards) { text = String(text[..<end.lowerBound]) }
        }
        return DocumentBlock.parse(text)
      }.value
      return TypedPreview(content: .document(blocks), version: version, files: files)
    case .sheet:
      let workbook = await Task.detached(priority: .userInitiated) { try? Workbook.parse(data) }.value
      guard let workbook, !workbook.sheets.isEmpty else { return nil }
      return TypedPreview(content: .sheet(workbook), version: version, files: files)
    }
  }
}

/// A type's content drawn as the desktop draws its thumbnail: a deck's first slide fitted on its
/// own ground, a document's opening at its viewer's size enlarged so the column fills the card.
struct TypedThumbnail: View {
  let preview: TypedPreview

  var body: some View {
    GeometryReader { geometry in
      switch preview.content {
      case .slides(let deck):
        ZStack {
          SlidePalette(deck.theme).background
          if let firstSlide = deck.slides.first {
            SlideStage(size: deck.size) {
              SlideView(deck: deck, slide: firstSlide, version: preview.version, files: preview.files)
            }
          }
        }
      case .document(let blocks):
        let containerWidth = GeometrySafety.nonNegativeFinite(geometry.size.width)
        let containerHeight = GeometrySafety.nonNegativeFinite(geometry.size.height)
        let docHeight = containerWidth > 0 ? 800 * containerHeight / containerWidth : 800
        let scale = containerWidth > 0 ? containerWidth / 800 : 1
        // Render card thumbnails with lightweight non-selectable Text to avoid live UITextView overhead.
        DocumentContent(blocks: blocks, version: preview.version, files: preview.files, selectsText: false)
          .fixedSize(horizontal: false, vertical: true)
          .frame(width: 608, alignment: .topLeading)
          .padding(.top, 48)
          .frame(width: 800, height: GeometrySafety.nonNegativeFinite(docHeight), alignment: .top)
          .clipped()
          .scaleEffect(scale, anchor: .topLeading)
          .frame(width: containerWidth, height: containerHeight, alignment: .topLeading)
          .background(Palette.desk)
      case .sheet(let workbook):
        SheetMiniPreview(workbook: workbook)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .allowsHitTesting(false)
  }
}
