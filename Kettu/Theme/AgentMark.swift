import KettuKit
import SwiftUI

/// The agent's mark: with the Kettu icon, the only brand colors in the interface. Every harness the
/// desktop draws a mark for has its art in `AgentMarkArt.swift`; another shows its initial on a
/// tile. `mono` draws the mark in the foreground style, as the desktop's one-color marks are.
struct AgentMark: View {
  let agentId: String
  let mono: Bool
  private let base: CGFloat
  @ScaledMetric private var scaled: CGFloat
  private var size: CGFloat { min(scaled, base * IconGrowth.largest) }

  init(_ provider: ExternalProvider, size: CGFloat = 20) {
    self.init(provider.markKey, size: size)
  }

  init(_ agentId: String, size: CGFloat = 20, mono: Bool = false) {
    self.agentId = agentId
    self.mono = mono
    base = size
    _scaled = ScaledMetric(wrappedValue: size, relativeTo: .body)
  }

  /// The harness an agent id names: `claude-code~work` is Claude Code signed in to another account.
  /// An external Bot's id names its service.
  static func harness(_ agentId: String) -> String {
    ExternalProvider(agentId: agentId)?.markKey ?? String(agentId.prefix { $0 != "~" })
  }

  /// Whether the harness has a mark of its own; the others show their initial on a tile.
  static func hasMark(_ agentId: String) -> Bool {
    MarkArt.named(harness(agentId)) != nil
  }

  var body: some View {
    Group {
      let harness = Self.harness(agentId)
      if let drawn = MarkArt.drawn(harness, mono: mono) {
        if mono || !drawn.needsRasterization {
          // Pure-vector marks (including mono marks and single/multi-layer solid or gradient marks
          // with no blur, clip, or elliptical transform) draw directly as SwiftUI vector shapes.
          // This avoids WidgetKit serialization issues with dynamic `UIImageAsset` bitmaps and
          // prevents offscreen `ImageRenderer` mask failures from caching blank icons (e.g. Codex).
          AgentMarkVector(harness: harness, size: size, mono: mono)
        } else {
          let bucket = (size * 2).rounded() / 2
          if let image = AgentImageCache.image(harness, size: bucket) {
            Image(uiImage: image)
              .resizable()
              .interpolation(.high)
          } else {
            AgentMarkVector(harness: harness, size: size, mono: false)
          }
        }
      } else {
        Text(agentId.prefix(1).uppercased())
          .font(.system(size: size * 0.6, weight: .semibold))
          .foregroundStyle(mono ? AnyShapeStyle(.foreground) : AnyShapeStyle(Palette.ink2))
          .frame(width: size, height: size)
          .background(mono ? Color.clear : Palette.subtle, in: RoundedRectangle(cornerRadius: size * 0.25))
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// 底层纯矢量渲染：单色标志直接以此绘制，彩色多图层标志则经 `AgentImageCache` 首次光栅化缓存，
/// 避免在列表滚动期逐帧触发多图层模糊与遮罩离屏渲染。
private struct AgentMarkVector: View {
  let harness: String
  let size: CGFloat
  let mono: Bool

  var body: some View {
    Group {
      if let art = MarkArt.drawn(harness, mono: mono) {
        ZStack {
          ForEach(art.layers.indices, id: \.self) { index in
            MarkLayerView(layer: art.layers[index], box: art.viewBox, size: size, mono: mono)
          }
        }
      }
    }
    .frame(width: size, height: size)
  }
}

// MARK: The art

/// A mark as the desktop's SVG draws it: its view box and its layers back to front, in full color
/// and in one color. Written by tools/agent-marks/generate.mjs.
struct MarkArt {
  let viewBox: CGRect
  let color: [MarkLayer]
  let mono: [MarkLayer]
}

/// One shape of a mark: SVG path data in its own coordinates, which `transform` places in the view
/// box, filled with `paint`, or outlined first when it is a stroke. `clip`, placed by
/// `clipTransform`, is the outline of a mask over it.
struct MarkLayer {
  let d: String
  var transform: CGAffineTransform = .identity
  let paint: MarkPaint
  var evenOdd = false
  var stroke: StrokeStyle?
  var opacity: Double = 1
  /// A Gaussian blur's standard deviation, in the view box's units.
  var blur: CGFloat = 0
  var clip: String?
  var clipTransform: CGAffineTransform = .identity

  init(
    _ d: String, transform: CGAffineTransform = .identity, paint: MarkPaint, evenOdd: Bool = false,
    stroke: StrokeStyle? = nil, opacity: Double = 1, blur: CGFloat = 0, clip: String? = nil,
    clipTransform: CGAffineTransform = .identity
  ) {
    self.d = d
    self.transform = transform
    self.paint = paint
    self.evenOdd = evenOdd
    self.stroke = stroke
    self.opacity = opacity
    self.blur = blur
    self.clip = clip
    self.clipTransform = clipTransform
  }
}

enum MarkPaint {
  /// SVG's `currentColor`: the ink, or the foreground style in a one-color mark.
  case ink
  case color(Color)
  case gradient(MarkGradient)
}

/// An SVG gradient: `points` are x1, y1, x2, y2 for a linear one and cx, cy, r for a radial one,
/// in the shape's bounding box when `objectBox`, then moved by `transform`.
struct MarkGradient {
  let stops: [Gradient.Stop]
  let radial: Bool
  let points: [CGFloat]
  var objectBox = false
  var transform: CGAffineTransform = .identity
}

/// A mark's layers resolved once into the view box: outlines and where their gradients lie.
struct DrawnMark {
  let viewBox: CGRect
  let layers: [DrawnLayer]
  /// True only when at least one layer needs offscreen blur, clip masking, or elliptical gradient
  /// compositing; simple vector marks render directly without `ImageRenderer` rasterization.
  let needsRasterization: Bool

  init(viewBox: CGRect, layers: [DrawnLayer]) {
    self.viewBox = viewBox
    self.layers = layers
    self.needsRasterization = layers.contains { layer in
      if layer.blur > 0 || layer.clip != nil { return true }
      if case .ellipse = layer.fill { return true }
      return false
    }
  }
}

struct DrawnLayer {
  let path: CGPath
  let evenOdd: Bool
  let fill: DrawnFill
  let opacity: Double
  let blur: CGFloat
  let clip: CGPath?
}

enum DrawnFill {
  case ink
  case color(Color)
  case linear(Gradient, from: CGPoint, to: CGPoint)
  case radial(Gradient, center: CGPoint, radius: CGFloat)
  /// A radial gradient stretched out of round: drawn round in its own space, which `transform`
  /// carries into the view box.
  case ellipse(Gradient, transform: CGAffineTransform, center: CGPoint, radius: CGFloat)
}

extension MarkArt {
  private static var drawn: [String: DrawnMark] = [:]

  /// The harness's mark resolved for drawing, kept once made.
  static func drawn(_ harness: String, mono: Bool) -> DrawnMark? {
    let key = mono ? harness + "#mono" : harness
    if let mark = drawn[key] { return mark }
    guard let art = named(harness) else { return nil }
    let mark = DrawnMark(viewBox: art.viewBox, layers: (mono ? art.mono : art.color).map(resolve))
    drawn[key] = mark
    return mark
  }

  private static func resolve(_ layer: MarkLayer) -> DrawnLayer {
    let local = SVGPath.parse(layer.d)
    var outline = local
    if let stroke = layer.stroke {
      if !stroke.dash.isEmpty {
        outline = outline.copy(dashingWithPhase: stroke.dashPhase, lengths: stroke.dash)
      }
      outline = outline.copy(
        strokingWithWidth: stroke.lineWidth, lineCap: stroke.lineCap, lineJoin: stroke.lineJoin,
        miterLimit: stroke.miterLimit)
    }
    var place = layer.transform
    let clip = layer.clip.map { d in
      var clipPlace = layer.clipTransform
      let path = SVGPath.parse(d)
      return path.copy(using: &clipPlace) ?? path
    }
    return DrawnLayer(
      path: outline.copy(using: &place) ?? outline,
      // A stroke's outline fills by the nonzero rule, whatever the shape's own rule is.
      evenOdd: layer.stroke == nil && layer.evenOdd,
      fill: fill(layer.paint, box: local.boundingBoxOfPath, place: layer.transform),
      opacity: layer.opacity, blur: layer.blur, clip: clip)
  }

  private static func fill(_ paint: MarkPaint, box: CGRect, place: CGAffineTransform) -> DrawnFill {
    switch paint {
    case .ink: return .ink
    case .color(let color): return .color(color)
    case .gradient(let gradient):
      // From the gradient's own space into the view box.
      var space = gradient.transform
      if gradient.objectBox {
        space = space.concatenating(
          CGAffineTransform(a: box.width, b: 0, c: 0, d: box.height, tx: box.minX, ty: box.minY))
      }
      space = space.concatenating(place)
      let colors = Gradient(stops: gradient.stops)
      let last = gradient.stops.last?.color ?? .clear
      let p = gradient.points
      if gradient.radial {
        let center = CGPoint(x: p[0], y: p[1])
        let column = hypot(space.a, space.b)
        let round =
          abs(column - hypot(space.c, space.d)) < 1e-6 * max(column, 1)
          && abs(space.a * space.c + space.b * space.d) < 1e-6 * max(column * column, 1)
        if round {
          return .radial(colors, center: center.applying(space), radius: p[2] * column)
        }
        return .ellipse(colors, transform: space, center: center, radius: p[2])
      }
      // The gradient's share at a point is linear in the point in any space; find where it runs
      // from 0 to 1 in the view box.
      let dx = p[2] - p[0]
      let dy = p[3] - p[1]
      let length = dx * dx + dy * dy
      let back = space.inverted()
      guard length > 0 else { return .color(last) }
      let slope = CGPoint(x: (back.a * dx + back.b * dy) / length, y: (back.c * dx + back.d * dy) / length)
      let offset = ((back.tx - p[0]) * dx + (back.ty - p[1]) * dy) / length
      let steep = slope.x * slope.x + slope.y * slope.y
      guard steep > 0 else { return .color(last) }
      let from = CGPoint(x: -offset * slope.x / steep, y: -offset * slope.y / steep)
      return .linear(colors, from: from, to: CGPoint(x: from.x + slope.x / steep, y: from.y + slope.y / steep))
    }
  }
}

/// One layer of a mark in a square frame of `size`, the view box fitted and centered in it.
private struct MarkLayerView: View {
  let layer: DrawnLayer
  let box: CGRect
  let size: CGFloat
  let mono: Bool

  private var scale: CGFloat { size / max(box.width, box.height) }

  var body: some View {
    let shape = VectorShape(path: layer.path, viewBox: box)
    let style = FillStyle(eoFill: layer.evenOdd)
    Group {
      if let clip = layer.clip {
        if layer.blur > 0 {
          painted(shape, style)
            .blur(radius: layer.blur * scale)
            .mask(VectorShape(path: clip, viewBox: box).fill(.black))
        } else {
          painted(shape, style)
            .mask(VectorShape(path: clip, viewBox: box).fill(.black))
        }
      } else if layer.blur > 0 {
        painted(shape, style).blur(radius: layer.blur * scale)
      } else {
        painted(shape, style)
      }
    }
    .opacity(layer.opacity)
  }

  @ViewBuilder
  private func painted(_ shape: VectorShape, _ style: FillStyle) -> some View {
    switch layer.fill {
    case .ink:
      if mono { shape.fill(.foreground, style: style) } else { shape.fill(Palette.ink, style: style) }
    case .color(let color):
      shape.fill(color, style: style)
    case .linear(let gradient, let from, let to):
      shape.fill(LinearGradient(gradient: gradient, startPoint: unit(from), endPoint: unit(to)), style: style)
    case .radial(let gradient, let center, let radius):
      shape.fill(
        RadialGradient(gradient: gradient, center: unit(center), startRadius: 0, endRadius: radius * scale),
        style: style)
    case .ellipse(let gradient, let transform, let center, let radius):
      ellipse(gradient, transform: transform, center: center, radius: radius)
        .mask(shape.fill(.black, style: style))
    }
  }

  /// A point of the view box as a share of the frame.
  private func unit(_ point: CGPoint) -> UnitPoint {
    let side = max(box.width, box.height)
    return UnitPoint(x: 0.5 + (point.x - box.midX) / side, y: 0.5 + (point.y - box.midY) / side)
  }

  /// A round gradient in its own space, on a square there wide enough to cover the frame once it
  /// is carried into it.
  private func ellipse(_ gradient: Gradient, transform: CGAffineTransform, center: CGPoint, radius: CGFloat)
    -> some View
  {
    let toFrame = transform.concatenating(
      CGAffineTransform(translationX: -box.midX, y: -box.midY)
        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
        .concatenating(CGAffineTransform(translationX: size / 2, y: size / 2)))
    let back = toFrame.inverted()
    let reach =
      [CGPoint.zero, CGPoint(x: size, y: 0), CGPoint(x: 0, y: size), CGPoint(x: size, y: size)]
      .map { corner in
        let point = corner.applying(back)
        return hypot(point.x - center.x, point.y - center.y)
      }
      .max() ?? radius
    return Rectangle()
      .fill(RadialGradient(gradient: gradient, center: .center, startRadius: 0, endRadius: radius))
      .frame(width: 2 * reach, height: 2 * reach)
      .transformEffect(CGAffineTransform(translationX: center.x - reach, y: center.y - reach).concatenating(toFrame))
      .frame(width: size, height: size, alignment: .topLeading)
  }
}

extension Image {
  /// An agent's mark in its own colors, for menus and labels the system draws.
  init(agent agentId: String, size: CGFloat = 20) {
    self.init(uiImage: AgentImageCache.image(agentId, size: size) ?? UIImage())
  }
}

private enum AgentImageCache {
  static var images: [String: UIImage] = [:]

  /// 将彩色多图层矢量标志预光栅化为 Light/Dark 双外观位图并按 `(harness, size)` 缓存；
  /// 若图形上下文暂时不可用则返回 nil 且不写入缓存，防止空图毒化后续渲染。
  static func image(_ agentId: String, size: CGFloat) -> UIImage? {
    let harness = AgentMark.harness(agentId)
    let key = "\(harness)@\(size)"
    if let image = images[key] { return image }
    let scale = max(UITraitCollection.current.displayScale, 2)
    let asset = UIImageAsset()
    var registered = false
    for (style, scheme) in [(UIUserInterfaceStyle.light, ColorScheme.light), (.dark, .dark)] {
      let renderer = ImageRenderer(
        content: AgentMarkVector(harness: harness, size: size, mono: false).environment(\.colorScheme, scheme)
      )
      renderer.scale = scale
      guard let image = renderer.uiImage, image.size.width > 0, image.size.height > 0,
        hasVisiblePixels(image)
      else { continue }
      asset.register(image.withRenderingMode(.alwaysOriginal), with: UITraitCollection(userInterfaceStyle: style))
      registered = true
    }
    guard registered else { return nil }
    let image = asset.image(with: UITraitCollection.current)
    images[key] = image
    return image
  }

  /// Ensures a rasterized icon bitmap contains at least one non-transparent pixel before caching,
  /// preventing blank offscreen renders from poisoning the cache.
  private static func hasVisiblePixels(_ image: UIImage) -> Bool {
    guard let cgImage = image.cgImage, cgImage.width > 0, cgImage.height > 0 else { return false }
    let width = cgImage.width
    let height = cgImage.height
    var bytes = [UInt8](repeating: 0, count: width * height)
    guard
      let context = CGContext(
        data: &bytes,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
      )
    else { return true }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    return bytes.contains { $0 > 0 }
  }
}
