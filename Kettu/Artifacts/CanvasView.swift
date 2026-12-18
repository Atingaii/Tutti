import KettuKit
import Observation
import SwiftUI
import UIKit
import WebKit

/// 画布外层控制栏展示的状态与下发给画布的指令。
@Observable
final class CanvasControls {
  /// 画布总览模式下的缩放倍率。
  var zoom = 1.0
  /// 画布相机当前是否停留在全部适配的位置。
  var fitted = true
  /// 单页聚焦模式下的实时缩放倍率。
  var focusZoom = 1.0
  /// 单页聚焦模式下是否停留在整页适配位置。
  var focusAtFit = true
  /// 当前聚焦画板是否适合提供“铺满高度”快捷缩放（通常为宽屏桌面稿）。
  var canFillHeight = false
  /// 单页聚焦模式下是否隐藏顶底控制栏以全屏浏览。
  var chromeHidden = false
  var selected = 0
  var focused: Int?
  var count = 0
  /// The page an agent is drawing now, which the viewer marks; its place on the screen follows.
  @ObservationIgnored var drawing: Int? {
    didSet { if drawing != oldValue { view?.redraw() } }
  }
  private(set) var drawingRect: CGRect?
  /// How wide the drawn page's name is on its line, which the mark leaves free; 0 while hidden.
  private(set) var drawingName: CGFloat = 0
  @ObservationIgnored weak var view: CanvasUIView?

  /// 底部缩放栏当前应显示的倍率：聚焦态显示聚焦页实时倍率，总览态显示画布倍率。
  var displayZoom: Double { focused != nil ? focusZoom : zoom }

  /// Moves the drawn page's mark only when its place changed, so a still canvas redraws nothing.
  func place(drawing rect: CGRect?, name: CGFloat = 0) {
    if rect != drawingRect { drawingRect = rect }
    if name != drawingName { drawingName = name }
  }

  /// 全部适配：总览态适配所有画板，聚焦态还原整页适配并恢复控制栏。
  func fitAll() {
    if focused != nil {
      view?.fitFocused()
    } else {
      view?.fitAll(animated: true)
    }
  }

  /// 聚焦态将当前宽屏画板放大至铺满屏幕高度。
  func fillHeight() { view?.fillFocusedHeight() }

  /// 缩放到 100% 原始尺寸，以当前画面中心为锚点。
  func actualSize() {
    if focused != nil {
      view?.zoomFocused(to: 1)
    } else {
      view?.zoom(to: 1)
    }
  }

  func focus(_ index: Int?) { view?.focus(index) }

  /// 切换沉浸式控制栏显隐状态（仅聚焦态生效）。
  func setChromeHidden(_ hidden: Bool, manual: Bool = false) {
    let next = focused != nil ? hidden : false
    if chromeHidden != next { chromeHidden = next }
    view?.syncFocusChromeHidden(next, manual: manual)
  }

  /// The next or previous page: the focused one's neighbor, or the selection's on the canvas.
  func step(_ by: Int) {
    if let focused {
      view?.focus(min(count - 1, max(0, focused + by)))
    } else {
      view?.select(min(count - 1, max(0, selected + by)), reveal: true)
    }
  }
}

/// A page's live web view and the guard it keeps.
struct CanvasFrame {
  let view: WKWebView
  let guardian: ArtifactWebGuard
}

/// An artifact's pages on a surface that pans and zooms: one transform on the layer that holds
/// them and a canvas document's notes over them, with names and titles drawn over it at screen
/// size. The pages near the view stay live and take no touches; one page at a time can be
/// focused, alone and interactive.
struct CanvasRepresentable: UIViewRepresentable {
  let layout: CanvasLayout
  let version: Int
  let controls: CanvasControls
  /// 屏幕物理安全区（包含状态栏、底部指示条及横屏灵动岛区域）。
  let safe: EdgeInsets
  /// 顶栏与底栏在可见时占用的额外高度。
  let topBar: CGFloat
  let bottomBar: CGFloat
  /// 当前顶底栏是否处于沉浸隐藏状态。
  let chromeHidden: Bool
  /// The name of an agent whose session drew a note.
  let author: (String) -> String
  /// A page's live view; nil for a blank page, which has no file to load yet.
  let frame: (CanvasPage) -> CanvasFrame?

  func makeUIView(context: Context) -> CanvasUIView {
    let view = CanvasUIView(controls: controls)
    view.update(layout: layout, version: version, author: author, frame: frame)
    view.setInsets(safe: safe, topBar: topBar, bottomBar: bottomBar)
    view.syncFocusChromeHidden(chromeHidden, manual: false)
    return view
  }

  func updateUIView(_ view: CanvasUIView, context: Context) {
    view.update(layout: layout, version: version, author: author, frame: frame)
    view.setInsets(safe: safe, topBar: topBar, bottomBar: bottomBar)
    view.syncFocusChromeHidden(chromeHidden, manual: false)
  }
}

final class CanvasUIView: UIView, UIGestureRecognizerDelegate {
  private static let labelHeight: CGFloat = 20
  private static let titleAbove: CGFloat = 40
  /// Pages kept live at once; each is a web view of its own.
  private static let liveLimit = 8
  private static let glideSeconds = 0.35

  private let controls: CanvasControls
  private var layout = CanvasLayout(pages: [], titles: [], width: 0, height: 0)
  private var version = 0
  private var makeFrame: ((CanvasPage) -> CanvasFrame?)?
  private var safeInsets = FocusZoom.Insets()
  private var barInsets = FocusZoom.Insets()
  private var top: CGFloat = 0
  private var bottom: CGFloat = 0
  private var left: CGFloat = 0
  private var right: CGFloat = 0

  private let stage = UIView()
  private let notesView = CanvasNotesView()
  private var pageViews: [CanvasPageView] = []
  private var names: [UILabel] = []
  private var titles: [UILabel] = []
  /// The selected page's size, at the end of its name's line.
  private let sizeLabel = UILabel()
  private var live: [Int: CanvasFrame] = [:]
  private var camera = Camera(x: 0, y: 0, z: 1)
  private var fitted = false
  private var atFit = false
  private var selected = 0
  private var focusView: FocusedPageView?
  private var glide: (from: Camera, to: Camera, start: CFTimeInterval, fit: Bool)?
  private var link: CADisplayLink?
  private var syncScheduled = false
  /// 缓存上次完整刷新时的状态，纯平移时跳过重复的样式/路径/富文本重建。
  private var lastZoom: CGFloat = -1
  private var lastSelected = -1
  private var lastDrawing: Int?
  private var lastStyle: UIUserInterfaceStyle = .unspecified
  private var layoutEpoch = 0
  private var lastEpoch = -1
  /// 记录选中页标题与尺寸文本的宽度，平移阶段直接复用免重测布局。
  private var selectedNameWidth: CGFloat = 0
  private var sizeLabelWidth: CGFloat = 0
  /// 拖拽或双指缩放期间暂缓挂载/卸载 WKWebView，手势结束后再同步。
  private var interacting = false
  private let selectionFeedback = UISelectionFeedbackGenerator()

  private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
  private lazy var pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
  private var pinchAnchor = CGPoint.zero
  private var pinchZoom = 1.0

  init(controls: CanvasControls) {
    self.controls = controls
    super.init(frame: .zero)
    controls.view = self
    clipsToBounds = true
    stage.layer.anchorPoint = .zero
    addSubview(stage)
    stage.addSubview(notesView)
    pan.maximumNumberOfTouches = 1
    pan.delegate = self
    pinch.delegate = self
    let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
    doubleTap.numberOfTapsRequired = 2
    let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
    tap.require(toFail: doubleTap)
    [pan, pinch, doubleTap, tap].forEach(addGestureRecognizer)
    // The desk's dot grid, a dot every 16 points.
    backgroundColor = UIColor { traits in
      let ground = UIColor(Palette.desk).resolvedColor(with: traits)
      let dot = UIColor(Palette.lineStrong).resolvedColor(with: traits)
      let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
        ground.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        dot.setFill()
        context.cgContext.fillEllipse(in: CGRect(x: 7.2, y: 7.2, width: 1.6, height: 1.6))
      }
      return UIColor(patternImage: image)
    }
    sizeLabel.textAlignment = .right
    sizeLabel.isAccessibilityElement = false
    addSubview(sizeLabel)
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: CanvasUIView, _: UITraitCollection) in
      view.notesView.draw()
      view.draw()
    }
  }

  required init?(coder: NSCoder) { nil }

  isolated deinit {
    link?.invalidate()
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    if newWindow == nil {
      // 离开视图树时立即停止 CADisplayLink（解除强引用环）并回收常驻 WKWebView。
      stopGlide()
      for (index, frame) in live {
        frame.view.removeFromSuperview()
        if pageViews.indices.contains(index) { pageViews[index].showName() }
      }
      live = [:]
    } else if !layout.pages.isEmpty {
      scheduleSync()
    }
  }

  // MARK: Updates from SwiftUI

  func update(
    layout: CanvasLayout, version: Int, author: @escaping (String) -> String,
    frame: @escaping (CanvasPage) -> CanvasFrame?
  ) {
    makeFrame = frame
    notesView.author = author
    guard layout != self.layout || version != self.version else { return }
    let reshaped = layout != self.layout
    self.layout = layout
    self.version = version
    // A new version may hold other pages: every live page loads it, and a fitted camera fits again.
    live.values.forEach { $0.view.removeFromSuperview() }
    live = [:]
    if reshaped { build() }
    selected = min(selected, max(0, layout.pages.count - 1))
    if let focused = controls.focused { showFocus(min(focused, layout.pages.count - 1)) }
    if fitted, atFit { fit(animated: false) } else { draw() }
  }

  func setInsets(safe: EdgeInsets, topBar: CGFloat, bottomBar: CGFloat) {
    let nextSafe = FocusZoom.Insets(top: safe.top, bottom: safe.bottom, left: safe.leading, right: safe.trailing)
    let nextBars = FocusZoom.Insets(
      top: safe.top + topBar, bottom: safe.bottom + bottomBar, left: safe.leading, right: safe.trailing)
    guard nextSafe != safeInsets || nextBars != barInsets else { return }
    safeInsets = nextSafe
    barInsets = nextBars
    top = nextBars.top
    bottom = nextBars.bottom
    left = nextBars.left
    right = nextBars.right
    if fitted, atFit { fit(animated: false) }
    focusView?.updateInsets(safe: nextSafe, bars: nextBars)
  }

  func fitFocused() { focusView?.fitPage(animated: true) }
  func fillFocusedHeight() { focusView?.fillHeight(animated: true) }
  func zoomFocused(to scale: Double) { focusView?.zoom(to: scale, animated: true) }
  func syncFocusChromeHidden(_ hidden: Bool, manual: Bool) { focusView?.setChromeHidden(hidden, manual: manual) }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0 else { return }
    if !fitted || atFit {
      fitted = true
      fit(animated: false)
    } else {
      draw()
    }
    focusView?.frame = bounds
  }

  private func build() {
    pageViews.forEach { $0.removeFromSuperview() }
    (names + titles).forEach { $0.removeFromSuperview() }
    pageViews = layout.pages.enumerated().map { index, placed in
      let view = CanvasPageView(name: name(placed.page), blank: placed.page.blank) { [weak self] in
        self?.focus(index)
      }
      view.frame = CGRect(x: placed.x, y: placed.y, width: placed.page.width, height: placed.page.height)
      stage.insertSubview(view, belowSubview: notesView)
      return view
    }
    notesView.show(layout.notes, pages: layout.pageBoxes)
    names = layout.pages.map { label(name($0.page), style: .footnote) }
    titles = layout.titles.map { label($0.title, style: .footnote) }
    accessibilityElements = pageViews
    layoutEpoch += 1
  }

  private func label(_ text: String, style: UIFont.TextStyle) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = Typography.preferred(style)
    label.adjustsFontForContentSizeCategory = true
    label.lineBreakMode = .byTruncatingTail
    label.isAccessibilityElement = false
    addSubview(label)
    return label
  }

  private func name(_ page: CanvasPage) -> String {
    page.name ?? String(localized: "Page \(page.number)")
  }

  // MARK: The camera

  func fitAll(animated: Bool) { fit(animated: animated) }

  func zoom(to z: Double) {
    let middle = CGPoint(
      x: left + (bounds.width - left - right) / 2, y: top + (bounds.height - top - bottom) / 2)
    let worldX = (middle.x - camera.x) / camera.z
    let worldY = (middle.y - camera.y) / camera.z
    move(to: Camera(x: middle.x - worldX * z, y: middle.y - worldY * z, z: z))
  }

  private func fit(animated: Bool) {
    let target = Camera.fit(
      layout.box, width: bounds.width, height: bounds.height, top: top, bottom: bottom, left: left, right: right)
    if animated { move(to: target, fit: true) } else { place(target, fit: true) }
  }

  private func place(_ next: Camera, fit: Bool = false) {
    stopGlide()
    atFit = fit
    camera = next
    draw()
  }

  /// Moves the camera for a button: a glide, or a jump under Reduce Motion.
  private func move(to target: Camera, fit: Bool = false) {
    if UIAccessibility.isReduceMotionEnabled { return place(target, fit: fit) }
    stopGlide()
    glide = (camera, target, CACurrentMediaTime(), fit)
    let link = CADisplayLink(target: self, selector: #selector(stepGlide))
    // The eye follows a glide, so it runs at a ProMotion screen's full rate.
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  @objc private func stepGlide() {
    guard let glide else { return stopGlide() }
    let t = min(1, (CACurrentMediaTime() - glide.start) / Self.glideSeconds)
    let eased = 1 - pow(1 - t, 4)
    camera = Camera.between(glide.from, glide.to, t: eased, width: bounds.width, height: bounds.height)
    atFit = glide.fit
    draw()
    if t >= 1 {
      camera = glide.to
      stopGlide()
      draw()
    }
  }

  private func stopGlide() {
    link?.invalidate()
    link = nil
    glide = nil
  }

  func redraw() { draw() }

  /// A page's line over it: its number, then its name.
  private func nameText(_ index: Int, _ page: CanvasPage, selected: Bool) -> NSAttributedString {
    let font = Typography.scale(.systemFont(ofSize: 12), like: .caption1)
    let number = Typography.scale(.systemFont(ofSize: 12, weight: .medium), like: .caption1)
    let text = NSMutableAttributedString(
      string: "\(index + 1)",
      attributes: [.font: number, .foregroundColor: UIColor(selected ? Palette.ink : Palette.ink2)])
    text.append(
      NSAttributedString(
        string: "  " + name(page), attributes: [.font: font, .foregroundColor: UIColor(Palette.ink3)]))
    return text
  }

  private func draw() {
    let z = camera.z
    stage.transform = CGAffineTransform(a: z, b: 0, c: 0, d: z, tx: camera.x, ty: camera.y)
    let style = traitCollection.userInterfaceStyle
    let needsStyleRefresh =
      abs(z - lastZoom) > 0.0001 || selected != lastSelected || controls.drawing != lastDrawing
      || style != lastStyle || layoutEpoch != lastEpoch
    let room = camera.labelRoom
    if needsStyleRefresh {
      let ring = UIColor(Palette.ink).resolvedColor(with: traitCollection).cgColor
      let edge = UIColor(Palette.line).resolvedColor(with: traitCollection).cgColor
      for (index, view) in pageViews.enumerated() {
        view.draw(zoom: z, ring: index == selected ? ring : nil, edge: edge)
      }
      sizeLabel.isHidden = true
      selectedNameWidth = 0
      sizeLabelWidth = 0
      for (index, placed) in layout.pages.enumerated() where index < names.count {
        let label = names[index]
        // A canvas document's pages lie anywhere, each with room for its name above it.
        let shown =
          placed.page.width * z >= Camera.nameMinWidth && (placed.page.file != nil || placed.y == 0 || room.names)
        label.isHidden = !shown
        guard shown else { continue }
        label.attributedText = nameText(index, placed.page, selected: index == selected)
        let line = CGRect(
          x: placed.x * z + camera.x, y: placed.y * z + camera.y - Self.labelHeight,
          width: placed.page.width * z, height: Self.labelHeight)
        label.frame = line
        // The selected page's size at the line's end, unless an agent's drawing takes that place.
        if index == selected, index != controls.drawing {
          sizeLabel.font = Typography.scale(.systemFont(ofSize: 12), like: .caption1)
          sizeLabel.textColor = UIColor(Palette.ink3)
          sizeLabel.text = "\(Int(placed.page.width)) \u{00D7} \(Int(placed.page.height))"
          sizeLabelWidth = sizeLabel.intrinsicContentSize.width
          selectedNameWidth = label.intrinsicContentSize.width
          let avail = line.width - sizeLabelWidth - 8
          if avail >= min(selectedNameWidth, 64) {
            sizeLabel.isHidden = false
            sizeLabel.frame = line
            label.frame.size.width = avail
          }
        }
      }
      for (index, row) in layout.titles.enumerated() where index < titles.count {
        let label = titles[index]
        let first = row.y == 0
        let shown = row.width * z >= Camera.titleMinWidth && (first || room.title)
        label.isHidden = !shown
        guard shown else { continue }
        label.textColor = UIColor(Palette.ink2)
        let lift = first || room.names ? Self.titleAbove : Self.labelHeight
        label.frame = CGRect(
          x: row.x * z + camera.x, y: row.y * z + camera.y - lift - 4, width: row.width * z, height: Self.labelHeight)
      }
      lastZoom = z
      lastSelected = selected
      lastDrawing = controls.drawing
      lastStyle = style
      lastEpoch = layoutEpoch
    } else {
      // 纯平移快路径：仅更新可见标签坐标，跳过路径重建、字体缩放与富文本分配。
      for (index, placed) in layout.pages.enumerated() where index < names.count {
        let label = names[index]
        guard !label.isHidden else { continue }
        let origin = CGPoint(x: placed.x * z + camera.x, y: placed.y * z + camera.y - Self.labelHeight)
        label.frame.origin = origin
        if index == selected, !sizeLabel.isHidden {
          sizeLabel.frame.origin = origin
        }
      }
      for (index, row) in layout.titles.enumerated() where index < titles.count {
        let label = titles[index]
        guard !label.isHidden else { continue }
        let lift = row.y == 0 || room.names ? Self.titleAbove : Self.labelHeight
        label.frame.origin = CGPoint(x: row.x * z + camera.x, y: row.y * z + camera.y - lift - 4)
      }
    }
    if let drawing = controls.drawing, layout.pages.indices.contains(drawing) {
      let placed = layout.pages[drawing]
      let name = names.indices.contains(drawing) && !names[drawing].isHidden
      controls.place(
        drawing: CGRect(
          x: placed.x * z + camera.x, y: placed.y * z + camera.y, width: placed.page.width * z,
          height: placed.page.height * z),
        name: name ? names[drawing].intrinsicContentSize.width : 0)
    } else {
      controls.place(drawing: nil)
    }
    // 仅在状态实际变化时写入可观察对象，避免平移每帧触发外层 SwiftUI 控制栏重绘。
    if abs(controls.zoom - z) >= 0.005 { controls.zoom = z }
    if controls.fitted != atFit { controls.fitted = atFit }
    if controls.count != layout.pages.count { controls.count = layout.pages.count }
    if controls.selected != selected { controls.selected = selected }
    if !interacting { scheduleSync() }
  }

  /// Live pages follow the camera, nearest first, a few more each frame.
  private func scheduleSync() {
    guard !syncScheduled else { return }
    syncScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      syncScheduled = false
      syncLive()
    }
  }

  private func syncLive() {
    guard let makeFrame, bounds.width > 0 else { return }
    let wanted = camera.livePages(
      layout.pages, width: bounds.width, height: bounds.height, max: Self.liveLimit)
    for (index, frame) in live where !wanted.contains(index) {
      frame.view.removeFromSuperview()
      live[index] = nil
      pageViews[index].showName()
    }
    var added = 0
    for index in wanted where live[index] == nil && !layout.pages[index].page.blank {
      guard added < 2 else {
        scheduleSync()
        break
      }
      guard let frame = makeFrame(layout.pages[index].page) else { continue }
      frame.view.isUserInteractionEnabled = false
      pageViews[index].show(frame.view)
      live[index] = frame
      added += 1
    }
  }

  // MARK: Selection and focus

  func select(_ index: Int, reveal: Bool) {
    guard layout.pages.indices.contains(index) else { return }
    selected = index
    controls.selected = index
    if reveal {
      var box = layout.pages[index].box
      box.y -= Self.labelHeight / camera.z
      box.height += Self.labelHeight / camera.z
      let target = camera.revealing(
        box, width: bounds.width, height: bounds.height, top: top, bottom: bottom, left: left, right: right)
      if target != camera { move(to: target) }
    }
    draw()
  }

  func focus(_ index: Int?) {
    guard let index, layout.pages.indices.contains(index) else {
      focusView?.removeFromSuperview()
      focusView = nil
      controls.focused = nil
      controls.chromeHidden = false
      controls.canFillHeight = false
      UIAccessibility.post(
        notification: .screenChanged, argument: pageViews.indices.contains(selected) ? pageViews[selected] : nil)
      return
    }
    selected = index
    controls.selected = index
    controls.focused = index
    showFocus(index)
    draw()
  }

  /// 为当前聚焦页创建独立的全屏可缩放交互视图。
  private func showFocus(_ index: Int) {
    guard let makeFrame else { return }
    focusView?.removeFromSuperview()
    controls.chromeHidden = false
    let page = layout.pages[index].page
    let view = FocusedPageView(
      page: page, frame: page.blank ? nil : makeFrame(page), name: name(page),
      safe: safeInsets, bars: barInsets,
      onZoomChange: { [weak self] zoom, atFit, canFillHeight in
        guard let controls = self?.controls else { return }
        if abs(controls.focusZoom - zoom) >= 0.005 { controls.focusZoom = zoom }
        if controls.focusAtFit != atFit { controls.focusAtFit = atFit }
        if controls.canFillHeight != canFillHeight { controls.canFillHeight = canFillHeight }
      },
      onChromeChange: { [weak self] hidden in
        guard let controls = self?.controls, controls.focused != nil else { return }
        if controls.chromeHidden != hidden { controls.chromeHidden = hidden }
      },
      onStep: { [weak self] delta in
        self?.controls.step(delta)
      })
    view.frame = bounds
    addSubview(view)
    focusView = view
    UIAccessibility.post(notification: .screenChanged, argument: view)
  }

  // MARK: Gestures

  func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
    (a === pan && b === pinch) || (a === pinch && b === pan)
  }

  override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
    focusView == nil
  }

  @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
    switch recognizer.state {
    case .began, .changed:
      interacting = true
      guard pinch.state != .began, pinch.state != .changed else {
        recognizer.setTranslation(.zero, in: self)
        return
      }
      let move = recognizer.translation(in: self)
      recognizer.setTranslation(.zero, in: self)
      place(Camera(x: camera.x + move.x, y: camera.y + move.y, z: camera.z))
    case .ended, .cancelled, .failed:
      interacting = pinch.state == .began || pinch.state == .changed
      if !interacting { scheduleSync() }
    default: break
    }
  }

  /// Zooms around the point between the fingers, which stays under them as they move.
  @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
    let point = recognizer.location(in: self)
    switch recognizer.state {
    case .began:
      interacting = true
      pinchZoom = camera.z
      pinchAnchor = CGPoint(x: (point.x - camera.x) / camera.z, y: (point.y - camera.y) / camera.z)
    case .changed:
      interacting = true
      let z = Camera.clampZoom(pinchZoom * recognizer.scale)
      place(Camera(x: point.x - pinchAnchor.x * z, y: point.y - pinchAnchor.y * z, z: z))
    case .ended, .cancelled, .failed:
      interacting = pan.state == .began || pan.state == .changed
      if !interacting { scheduleSync() }
    default: break
    }
  }

  @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
    let point = recognizer.location(in: self)
    if let index = camera.page(at: point.x, point.y, in: layout.pages) {
      selectionFeedback.selectionChanged()
      select(index, reveal: false)
    }
  }

  @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
    let point = recognizer.location(in: self)
    if let index = camera.page(at: point.x, point.y, in: layout.pages) { focus(index) }
  }
}

/// One page lying on the desk: its live web view, or its name while it is far from the view. Its
/// edge and ring keep their screen width at any zoom.
final class CanvasPageView: UIView {
  private let content = UIView()
  private let placeholder = UILabel()
  private let dash = CAShapeLayer()
  /// The selected page's ring in dark mode, standing off the page by a gap of the desk, since a
  /// light page would swallow a light ring drawn on its edge.
  private let offsetRing = CAShapeLayer()
  private let open: () -> Void
  private let blank: Bool
  private static let radius: CGFloat = 6

  init(name: String, blank: Bool, open: @escaping () -> Void) {
    self.open = open
    self.blank = blank
    super.init(frame: .zero)
    layer.shadowColor = UIColor.black.cgColor
    layer.shadowOpacity = blank ? 0 : 0.06
    content.backgroundColor = .white
    content.clipsToBounds = true
    content.layer.cornerCurve = .continuous
    // A frame the user drew stays empty until an agent writes its file.
    placeholder.text = blank ? "\(name)\n\(String(localized: "Empty until an agent draws it"))" : name
    placeholder.numberOfLines = blank ? 0 : 1
    placeholder.textAlignment = .center
    placeholder.textColor = UIColor(Palette.ink3)
    content.addSubview(placeholder)
    dash.fillColor = nil
    content.layer.addSublayer(dash)
    addSubview(content)
    offsetRing.fillColor = nil
    offsetRing.isHidden = true
    layer.addSublayer(offsetRing)
    isAccessibilityElement = true
    accessibilityLabel = name
    accessibilityTraits = .button
    accessibilityHint = String(localized: "Focuses the page")
  }

  required init?(coder: NSCoder) { nil }

  override func layoutSubviews() {
    super.layoutSubviews()
    content.frame = bounds
    placeholder.frame = bounds.insetBy(dx: 12, dy: 0)
    content.subviews.forEach { if $0 !== placeholder { $0.frame = content.bounds } }
  }

  override func accessibilityActivate() -> Bool {
    open()
    return true
  }

  func show(_ web: UIView) {
    placeholder.isHidden = true
    web.frame = content.bounds
    content.addSubview(web)
  }

  func showName() { placeholder.isHidden = false }

  func draw(zoom z: CGFloat, ring: CGColor?, edge: CGColor) {
    content.layer.cornerRadius = Self.radius / z
    let offset = ring != nil && traitCollection.userInterfaceStyle == .dark
    let inner = offset ? nil : ring
    // A blank page's edge is dashed, unless the ring stands in for it.
    content.layer.borderWidth = (inner != nil ? 2 : blank ? 0 : 0.5) / z
    content.layer.borderColor = inner ?? edge
    dash.isHidden = !blank || inner != nil
    offsetRing.isHidden = !offset
    if offset {
      // 2 pt of desk, then the 2 pt ring.
      let out = 3 / z
      offsetRing.path =
        UIBezierPath(roundedRect: bounds.insetBy(dx: -out, dy: -out), cornerRadius: (Self.radius + 3) / z).cgPath
      offsetRing.lineWidth = 2 / z
      offsetRing.strokeColor = ring
    }
    if blank {
      // Drawn before the first layout too, so from the page's own size.
      let box = CGRect(origin: .zero, size: bounds.size)
      dash.frame = box
      dash.path = UIBezierPath(roundedRect: box, cornerRadius: Self.radius / z).cgPath
      dash.lineWidth = 1.5 / z
      dash.lineDashPattern = [NSNumber(value: 5 / z), NSNumber(value: 4 / z)]
      dash.strokeColor = UIColor(Palette.ink3).resolvedColor(with: traitCollection).cgColor
    }
    content.backgroundColor = placeholder.isHidden ? .white : UIColor(blank ? Palette.desk : Palette.subtle)
    placeholder.font = .systemFont(ofSize: 13 / z)
    layer.shadowRadius = 6 / z
    layer.shadowOffset = CGSize(width: 0, height: 2 / z)
    layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: Self.radius / z).cgPath
  }
}

/// 单页聚焦视图：以全屏 UIScrollView 承载保持原始尺寸（page.width × page.height）的画板，
/// 未放大时在栏位间居中呈现全貌，双指捏合或双击放大后突破边框铺满整块屏幕并自动进入沉浸浏览。
final class FocusedPageView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
  private static let cornerRadius: CGFloat = 12

  private let page: CanvasPage
  /// 空白页无网页视图，仅显示等待 Agent 绘制的占位提示。
  private let frameView: CanvasFrame?
  private let scrollView = UIScrollView()
  private let holder = UIView()
  private var safeInsets: FocusZoom.Insets
  private var barInsets: FocusZoom.Insets
  private let onZoomChange: (Double, Bool, Bool) -> Void
  private let onChromeChange: (Bool) -> Void
  private let onStep: (Int) -> Void

  private var metrics = FocusZoom.Metrics(
    fitScale: 1, initialScale: 1, startsAtTop: false, fillHeightScale: 1, canFillHeight: false,
    readingScale: 1, maxScale: 2.5)
  private var chromeHidden = false
  /// 用户在放大态主动展开顶底栏后暂不自动收起，直至下一次缩放或双击手势再恢复自动沉浸。
  private var chromeManuallyShown = false
  /// 当前是否贴合整页全貌态：旋转横竖屏或安全区变化时据此决定自动重新适配，避免多帧布局交错误判。
  private var pinnedToFit = true
  private var hasLaidOut = false
  private var lastBoundsSize: CGSize = .zero
  private var contentSizeObservation: NSKeyValueObservation?

  private lazy var doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
  private lazy var backgroundTap = UITapGestureRecognizer(target: self, action: #selector(handleBackgroundTap))
  private lazy var swipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipe))
  private lazy var swipeRight = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipe))

  init(
    page: CanvasPage, frame: CanvasFrame?, name: String, safe: FocusZoom.Insets, bars: FocusZoom.Insets,
    onZoomChange: @escaping (Double, Bool, Bool) -> Void, onChromeChange: @escaping (Bool) -> Void,
    onStep: @escaping (Int) -> Void
  ) {
    self.page = page
    frameView = frame
    safeInsets = safe
    barInsets = bars
    self.onZoomChange = onZoomChange
    self.onChromeChange = onChromeChange
    self.onStep = onStep
    super.init(frame: .zero)

    backgroundColor = UIColor(Palette.desk)

    // 全屏滚动缩放容器：禁用系统自动 inset 调整，由 FocusZoom 统一控制居中与全屏铺满。
    scrollView.delegate = self
    scrollView.contentInsetAdjustmentBehavior = .never
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.showsVerticalScrollIndicator = false
    scrollView.decelerationRate = .fast
    scrollView.delaysContentTouches = false
    scrollView.bouncesZoom = true
    scrollView.backgroundColor = .clear
    addSubview(scrollView)

    holder.frame = CGRect(x: 0, y: 0, width: page.width, height: page.height)
    holder.backgroundColor = .white
    holder.clipsToBounds = true
    holder.layer.cornerCurve = .continuous
    holder.accessibilityLabel = name
    scrollView.addSubview(holder)
    scrollView.contentSize = holder.bounds.size

    if let frame {
      let webView = frame.view
      webView.transform = .identity
      webView.frame = holder.bounds
      webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      configureWebView(webView)
      holder.addSubview(webView)
      accessibilityElements = [webView]
    } else {
      let hint = UILabel()
      hint.text = String(localized: "Empty until an agent draws it")
      hint.font = Typography.preferred(.footnote)
      hint.textColor = UIColor(Palette.ink3)
      hint.textAlignment = .center
      hint.frame = holder.bounds
      hint.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      holder.backgroundColor = UIColor(Palette.subtle)
      holder.addSubview(hint)
      accessibilityElements = [hint]
    }

    // 手势配置：双击智能缩放、点击空白桌面切换沉浸栏、未放大时左右轻扫切页。
    doubleTap.numberOfTapsRequired = 2
    doubleTap.delegate = self
    backgroundTap.require(toFail: doubleTap)
    backgroundTap.delegate = self
    swipeLeft.direction = .left
    swipeLeft.delegate = self
    swipeRight.direction = .right
    swipeRight.delegate = self
    [doubleTap, backgroundTap, swipeLeft, swipeRight].forEach(scrollView.addGestureRecognizer)

    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: FocusedPageView, _: UITraitCollection) in
      view.updateChromeStyle()
    }
  }

  required init?(coder: NSCoder) { nil }

  isolated deinit {
    contentSizeObservation?.invalidate()
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    if newWindow == nil {
      contentSizeObservation?.invalidate()
      contentSizeObservation = nil
    }
  }

  /// 关闭 WKWebView 自身捏合与回弹，保证外层全屏 UIScrollView 丝滑接管缩放平移，同时保留页面点击与溢出滚动。
  private func configureWebView(_ webView: WKWebView) {
    let inner = webView.scrollView
    inner.contentInsetAdjustmentBehavior = .never
    inner.bounces = false
    inner.alwaysBounceVertical = false
    inner.alwaysBounceHorizontal = false
    inner.bouncesZoom = false
    inner.minimumZoomScale = 1
    inner.maximumZoomScale = 1
    inner.showsHorizontalScrollIndicator = false
    inner.showsVerticalScrollIndicator = false
    inner.pinchGestureRecognizer?.isEnabled = false
    inner.isScrollEnabled = false

    // 仅当页面根内容确实超出画板声明尺寸时才启用内部滚动，避免定高设计稿拦截外层拖拽。
    contentSizeObservation = inner.observe(\.contentSize, options: [.initial, .new]) { [weak self, weak inner] _, _ in
      MainActor.assumeIsolated {
        guard let self, let inner else { return }
        inner.pinchGestureRecognizer?.isEnabled = false
        let overflows =
          inner.contentSize.height > self.page.height + 2 || inner.contentSize.width > self.page.width + 2
        if inner.isScrollEnabled != overflows { inner.isScrollEnabled = overflows }
      }
    }
  }

  // MARK: 外部更新与指令

  func updateInsets(safe: FocusZoom.Insets, bars: FocusZoom.Insets) {
    guard safe != safeInsets || bars != barInsets else { return }
    safeInsets = safe
    barInsets = bars
    guard bounds.width > 0, bounds.height > 0, hasLaidOut else { return }
    recalculateMetrics(keepFit: pinnedToFit)
  }

  func setChromeHidden(_ hidden: Bool, manual: Bool) {
    if manual { chromeManuallyShown = !hidden }
    guard chromeHidden != hidden else { return }
    chromeHidden = hidden
    guard hasLaidOut, !scrollView.isZooming else { return }
    applyContentInsets(preserveVisibleCenter: !pinnedToFit)
  }

  /// 还原至整页完整适配：竖屏恢复顶底控制栏，横屏宽屏沉浸态下撑满可用安全区高度。
  func fitPage(animated: Bool) {
    chromeManuallyShown = false
    pinnedToFit = true
    let isLandscape = bounds.width > bounds.height
    let target: Double
    if isLandscape, metrics.canFillHeight {
      // 横屏下“适配整页”直接以沉浸态展示完整画板（避免上下栏压缩掉近一半横屏高度）。
      target = landscapeFullScale()
      if !chromeHidden {
        chromeHidden = true
        onChromeChange(true)
      }
    } else {
      target = metrics.fitScale
      if chromeHidden {
        chromeHidden = false
        onChromeChange(false)
      }
    }
    let shouldAnimate = animated && !UIAccessibility.isReduceMotionEnabled
    let apply = {
      self.scrollView.zoomScale = target
      self.applyContentInsets(preserveVisibleCenter: false)
      self.resetOffsetForFit()
      self.updateChromeStyle()
    }
    if shouldAnimate {
      UIView.animate(
        withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.92, initialSpringVelocity: 0,
        options: [.beginFromCurrentState, .allowUserInteraction], animations: apply
      ) { _ in
        self.reportZoom()
      }
    } else {
      apply()
      reportZoom()
    }
  }

  /// 将宽屏设计稿缩放到铺满屏幕高度，并从画板左缘起便于从左往右扫读。
  func fillHeight(animated: Bool) {
    chromeManuallyShown = false
    let target = metrics.fillHeightScale
    let isLandscape = bounds.width > bounds.height
    pinnedToFit = isLandscape && abs(target - landscapeFullScale()) <= 0.02
    if target > metrics.fitScale * 1.15, !chromeHidden {
      chromeHidden = true
      onChromeChange(true)
    }
    let anchor: CGPoint
    if isNearFit {
      // 从全貌态切到铺满高度时，默认对齐左侧区域（桌面稿通常左侧是导航/主内容区），垂直居中。
      anchor = CGPoint(x: min(page.width / 2, bounds.width / (2 * target)), y: page.height / 2)
    } else {
      anchor = visibleCenterInPage()
    }
    zoomTo(scale: target, aroundPagePoint: anchor, animated: animated)
  }

  /// 缩放到指定倍率（如 100%），以当前可视中心为锚点。
  func zoom(to scale: Double, animated: Bool) {
    chromeManuallyShown = false
    let clamped = min(metrics.maxScale, max(metrics.fitScale, scale))
    pinnedToFit = clamped <= metrics.fitScale + 0.01
    if clamped > metrics.fitScale * 1.15, !chromeHidden {
      chromeHidden = true
      onChromeChange(true)
    } else if clamped <= metrics.fitScale * 1.06, chromeHidden {
      chromeHidden = false
      onChromeChange(false)
    }
    zoomTo(scale: clamped, aroundPagePoint: visibleCenterInPage(), animated: animated)
  }

  // MARK: 布局与横竖屏自适应

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0, bounds.height > 0 else { return }
    let sizeChanged = bounds.size != lastBoundsSize
    if !hasLaidOut {
      scrollView.frame = bounds
      lastBoundsSize = bounds.size
      metrics = currentMetrics()
      scrollView.minimumZoomScale = metrics.fitScale
      scrollView.maximumZoomScale = metrics.maxScale
      pinnedToFit = true
      if bounds.width > bounds.height, metrics.canFillHeight {
        // 已在横屏下进入单页聚焦：直接沉浸铺满横屏高度，避免上下栏挤占空间。
        chromeHidden = true
        onChromeChange(true)
        scrollView.zoomScale = max(metrics.fitScale, landscapeFullScale())
      } else {
        scrollView.zoomScale = metrics.initialScale
      }
      hasLaidOut = true
      applyContentInsets(preserveVisibleCenter: false)
      resetOffsetForFit()
      updateChromeStyle()
      reportZoom()
      return
    }
    guard sizeChanged else { return }
    let wasLandscape = lastBoundsSize.width > lastBoundsSize.height
    let isLandscape = bounds.width > bounds.height
    let oldZoom = scrollView.zoomScale
    let anchor = CGPoint(
      x: (scrollView.contentOffset.x + lastBoundsSize.width / 2) / max(0.01, oldZoom),
      y: (scrollView.contentOffset.y + lastBoundsSize.height / 2) / max(0.01, oldZoom))

    scrollView.frame = bounds
    lastBoundsSize = bounds.size
    metrics = currentMetrics()
    scrollView.minimumZoomScale = metrics.fitScale
    scrollView.maximumZoomScale = metrics.maxScale

    if pinnedToFit {
      if isLandscape && metrics.canFillHeight {
        // 全貌态进入横屏时自动沉浸铺满横屏可用高度，让桌面稿可视面积最大化。
        chromeManuallyShown = false
        if !chromeHidden {
          chromeHidden = true
          onChromeChange(true)
        }
        scrollView.zoomScale = max(metrics.fitScale, landscapeFullScale())
      } else {
        if !isLandscape && wasLandscape && chromeHidden {
          chromeHidden = false
          onChromeChange(false)
        }
        scrollView.zoomScale = metrics.initialScale
      }
      applyContentInsets(preserveVisibleCenter: false)
      resetOffsetForFit()
    } else {
      // 旋转前处于放大细节态：保持原缩放倍率与视觉焦点，不打断浏览。
      let nextZoom = min(metrics.maxScale, max(metrics.fitScale, oldZoom))
      scrollView.zoomScale = nextZoom
      applyContentInsets(preserveVisibleCenter: false)
      centerOn(pagePoint: anchor, at: nextZoom)
    }
    updateChromeStyle()
    reportZoom()
  }

  private func recalculateMetrics(keepFit: Bool) {
    metrics = currentMetrics()
    scrollView.minimumZoomScale = metrics.fitScale
    scrollView.maximumZoomScale = metrics.maxScale
    if keepFit, !scrollView.isZooming, !scrollView.isTracking {
      let isLandscape = bounds.width > bounds.height
      if isLandscape, chromeHidden, metrics.canFillHeight {
        scrollView.zoomScale = max(metrics.fitScale, landscapeFullScale())
      } else {
        scrollView.zoomScale = metrics.initialScale
      }
      applyContentInsets(preserveVisibleCenter: false)
      resetOffsetForFit()
    } else {
      if scrollView.zoomScale < metrics.fitScale {
        scrollView.zoomScale = metrics.fitScale
      } else if scrollView.zoomScale > metrics.maxScale {
        scrollView.zoomScale = metrics.maxScale
      }
      applyContentInsets(preserveVisibleCenter: true)
    }
    updateChromeStyle()
    reportZoom()
  }

  private func landscapeFullScale() -> Double {
    min(metrics.fillHeightScale, max(1, bounds.width - safeInsets.left - safeInsets.right) / page.width)
  }

  private func currentMetrics() -> FocusZoom.Metrics {
    FocusZoom.metrics(
      pageWidth: page.width, pageHeight: page.height, viewportWidth: bounds.width, viewportHeight: bounds.height,
      safe: safeInsets, bars: barInsets)
  }

  private var isNearFit: Bool {
    if bounds.width > bounds.height, chromeHidden, metrics.canFillHeight {
      if abs(scrollView.zoomScale - landscapeFullScale()) <= 0.03 { return true }
    }
    let baseline = metrics.startsAtTop ? metrics.initialScale : metrics.fitScale
    return abs(scrollView.zoomScale - baseline) <= 0.02 || scrollView.zoomScale <= metrics.fitScale + 0.01
  }

  private func applyContentInsets(preserveVisibleCenter: Bool) {
    let previousCenter = preserveVisibleCenter ? visibleCenterInPage() : nil
    let insets = FocusZoom.contentInsets(
      viewportWidth: bounds.width, viewportHeight: bounds.height,
      contentWidth: page.width * scrollView.zoomScale, contentHeight: page.height * scrollView.zoomScale,
      safe: safeInsets, bars: barInsets, chromeHidden: chromeHidden)
    let uiInsets = UIEdgeInsets(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right)
    if scrollView.contentInset != uiInsets {
      scrollView.contentInset = uiInsets
    }
    if let center = previousCenter {
      let minX = -uiInsets.left
      let maxX = max(minX, scrollView.contentSize.width - bounds.width + uiInsets.right)
      let minY = -uiInsets.top
      let maxY = max(minY, scrollView.contentSize.height - bounds.height + uiInsets.bottom)
      let rawX = center.x * scrollView.zoomScale - bounds.width / 2
      let rawY = center.y * scrollView.zoomScale - bounds.height / 2
      let clamped = CGPoint(x: min(maxX, max(minX, rawX)), y: min(maxY, max(minY, rawY)))
      if abs(scrollView.contentOffset.x - clamped.x) > 0.5 || abs(scrollView.contentOffset.y - clamped.y) > 0.5 {
        scrollView.contentOffset = clamped
      }
    }
  }

  private func resetOffsetForFit() {
    scrollView.contentOffset = CGPoint(x: -scrollView.contentInset.left, y: -scrollView.contentInset.top)
  }

  private func visibleCenterInPage() -> CGPoint {
    let z = max(0.01, scrollView.zoomScale)
    return CGPoint(
      x: (scrollView.contentOffset.x + bounds.width / 2) / z,
      y: (scrollView.contentOffset.y + bounds.height / 2) / z)
  }

  private func centerOn(pagePoint: CGPoint, at scale: CGFloat) {
    let minX = -scrollView.contentInset.left
    let maxX = max(minX, page.width * scale - bounds.width + scrollView.contentInset.right)
    let minY = -scrollView.contentInset.top
    let maxY = max(minY, page.height * scale - bounds.height + scrollView.contentInset.bottom)
    let targetX = min(maxX, max(minX, pagePoint.x * scale - bounds.width / 2))
    let targetY = min(maxY, max(minY, pagePoint.y * scale - bounds.height / 2))
    scrollView.contentOffset = CGPoint(x: targetX, y: targetY)
  }

  private func zoomTo(scale: Double, aroundPagePoint point: CGPoint, animated: Bool) {
    let target = min(metrics.maxScale, max(metrics.fitScale, scale))
    let shouldAnimate = animated && !UIAccessibility.isReduceMotionEnabled
    // 使用自定义弹簧动画同步更新缩放、内边距、锚点居中与圆角，避免 UIScrollView.zoom(to:) 边界裁剪偏差。
    let apply = {
      self.scrollView.zoomScale = target
      self.applyContentInsets(preserveVisibleCenter: false)
      self.centerOn(pagePoint: point, at: target)
      self.updateChromeStyle()
    }
    if shouldAnimate {
      UIView.animate(
        withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.92, initialSpringVelocity: 0,
        options: [.beginFromCurrentState, .allowUserInteraction], animations: apply
      ) { _ in
        self.reportZoom()
      }
    } else {
      apply()
      reportZoom()
    }
  }

  /// 随缩放倍率动态调整画板圆角与描边：全貌态保留精致画板边框，放大铺满屏幕后收平圆角。
  private func updateChromeStyle() {
    let z = max(0.01, scrollView.zoomScale)
    let fillsScreen =
      page.width * z >= bounds.width - 1 || page.height * z >= bounds.height - safeInsets.top - safeInsets.bottom - 1
    holder.layer.cornerRadius = fillsScreen ? 0 : Self.cornerRadius / z
    holder.layer.borderWidth = fillsScreen ? 0 : 0.5 / z
    holder.layer.borderColor = UIColor(Palette.line).resolvedColor(with: traitCollection).cgColor
  }

  private func reportZoom() {
    onZoomChange(scrollView.zoomScale, isNearFit, metrics.canFillHeight)
  }

  // MARK: UIScrollViewDelegate

  func viewForZooming(in scrollView: UIScrollView) -> UIView? { holder }

  func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
    // 开始新的双指缩放时解除手动固定，允许放大后自动沉浸隐藏顶底栏。
    chromeManuallyShown = false
  }

  func scrollViewDidZoom(_ scrollView: UIScrollView) {
    applyContentInsets(preserveVisibleCenter: false)
    updateChromeStyle()
    reportZoom()
    guard !chromeManuallyShown else { return }
    let z = scrollView.zoomScale
    if z > metrics.fitScale * 1.18, !chromeHidden {
      chromeHidden = true
      onChromeChange(true)
    } else if z <= metrics.fitScale * 1.06, chromeHidden {
      chromeHidden = false
      onChromeChange(false)
    }
  }

  func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
    pinnedToFit = isNearFit
    applyContentInsets(preserveVisibleCenter: false)
    updateChromeStyle()
    reportZoom()
  }

  // MARK: 手势交互

  @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
    chromeManuallyShown = false
    let point = gesture.location(in: holder)
    let clamped = CGPoint(x: min(page.width, max(0, point.x)), y: min(page.height, max(0, point.y)))
    if !pinnedToFit && !isNearFit {
      fitPage(animated: true)
      return
    }
    // 若当前已接近铺满高度（例如横屏沉浸全貌态），双击进一步放大至 100% 细节阅读。
    let target =
      scrollView.zoomScale >= metrics.readingScale * 0.92
      ? min(metrics.maxScale, max(1.0, scrollView.zoomScale * 2.0))
      : metrics.readingScale
    pinnedToFit = false
    if target > metrics.fitScale * 1.15, !chromeHidden {
      chromeHidden = true
      onChromeChange(true)
    }
    zoomTo(scale: target, aroundPagePoint: clamped, animated: true)
  }

  @objc private func handleBackgroundTap() {
    let next = !chromeHidden
    chromeHidden = next
    chromeManuallyShown = !next
    onChromeChange(next)
    applyContentInsets(preserveVisibleCenter: !isNearFit)
  }

  @objc private func handleSwipe(_ gesture: UISwipeGestureRecognizer) {
    if gesture.direction == .left {
      onStep(1)
    } else if gesture.direction == .right {
      onStep(-1)
    }
  }

  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    // 单击切换控制栏仅作用于画板外的空白桌面区，绝不拦截或延迟网页内按钮点击。
    if gestureRecognizer === backgroundTap {
      let pt = touch.location(in: holder)
      return !holder.bounds.contains(pt)
    }
    return true
  }

  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if gestureRecognizer === swipeLeft || gestureRecognizer === swipeRight {
      // 仅在未放大且宽度未超出视口时支持左右轻扫翻页，放大平移时绝不误翻。
      return scrollView.zoomScale <= metrics.fitScale + 0.01 && page.width * scrollView.zoomScale <= bounds.width + 1
    }
    return super.gestureRecognizerShouldBegin(gestureRecognizer)
  }

  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
  ) -> Bool {
    // 双击缩放允许与 WebKit 内部手势共存，避免被 WKContentView 拦截导致双击失效。
    gestureRecognizer === doubleTap || other === doubleTap
  }
}
