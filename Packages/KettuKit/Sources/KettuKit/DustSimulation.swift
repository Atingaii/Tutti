import Foundation

/// 粒子采样与渲染使用的直通 RGBA 颜色值（每通道 0...255）。
public struct DustRGBA: Equatable, Sendable {
  public var r: UInt8
  public var g: UInt8
  public var b: UInt8
  public var a: UInt8

  public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
    self.r = r
    self.g = g
    self.b = b
    self.a = a
  }
}

/// 单个待消散行片（例如会话主行或展开的子会话区）的像素输入。
/// 像素格式为小端序预乘 BGRA32（即 CoreGraphics 的 `premultipliedFirst + byteOrder32Little`）。
public struct DustPieceSource: Sendable {
  /// 该行片可见区域在粒子画布坐标系中的左上角坐标（单位：pt）。
  public let originX: Double
  public let originY: Double
  /// 该行片可见区域的逻辑尺寸（单位：pt）。
  public let widthPt: Double
  public let heightPt: Double
  /// 像素缓冲区的实际宽高与行字节跨度。
  public let pixelWidth: Int
  public let pixelHeight: Int
  public let bytesPerRow: Int
  /// 小端预乘 BGRA 字节序列（每像素 4 字节：[B, G, R, A]）。
  public let bgraBytes: [UInt8]
  /// 行所在的参考页面底色，用于执行 Color-to-Alpha 去背。
  public let background: DustRGBA

  public init(
    originX: Double,
    originY: Double,
    widthPt: Double,
    heightPt: Double,
    pixelWidth: Int,
    pixelHeight: Int,
    bytesPerRow: Int,
    bgraBytes: [UInt8],
    background: DustRGBA
  ) {
    self.originX = originX
    self.originY = originY
    self.widthPt = widthPt
    self.heightPt = heightPt
    self.pixelWidth = pixelWidth
    self.pixelHeight = pixelHeight
    self.bytesPerRow = bytesPerRow
    self.bgraBytes = bgraBytes
    self.background = background
  }
}

/// 确定性快速伪随机数生成器（SplitMix64），便于粒子初始化及单元测试复现。
public struct DustRNG: Sendable {
  private var state: UInt64

  public init(seed: UInt64) {
    self.state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
  }

  public mutating func nextUInt64() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }

  /// 返回 `[0, 1)` 区间内均匀分布的浮点数。
  public mutating func nextUnit() -> Double {
    Double(nextUInt64() >> 11) * (1.0 / Double(1 << 53))
  }
}

/// 复刻桌面端 `lib/dust.ts` 的“灰飞烟灭”粒子消散物理与光栅引擎。
/// 将被删行采样为非背景前景粒子，按从左向右（略带自上而下）的清扫波依次脱离原位，
/// 向右上方飘散渐隐，并以小端预乘 BGRA32 直接渲染到像素缓冲中。
public struct DustSimulation: Sendable {
  /// 相邻分片（例如父行与展开子行）之间的错峰时间（毫秒）。
  public static let staggerMs: Double = 40
  /// 单行从左向右扫过的基准清扫时长（毫秒）。
  public static let sweepMs: Double = 320
  /// 单个粒子脱离时刻的随机抖动上限（毫秒），形成自然毛边剥落感。
  public static let jitterMs: Double = 110
  /// 粒子脱离后的基准生命周期（毫秒，实际在 0.7x...1.2x 之间随机）。
  public static let lifeMs: Double = 620
  /// 画布在原行四周预留的飘散空间（单位：pt）。
  public static let roomAbove: Double = 64
  public static let roomBelow: Double = 14
  public static let roomLeft: Double = 4
  public static let roomRight: Double = 80
  /// 单次消散的粒子数软上限，超出时自动提高采样步长以保证 120Hz 流畅度。
  public static let maxParticles: Int = 24_000

  /// 单个粒子对应的像素采样步长（单位：画布像素）。
  public let step: Int
  /// 渲染缩放倍率（画布像素 / 逻辑 pt）。
  public let renderScale: Double
  /// 参与本次消散的分片总数。
  public let pieceCount: Int
  /// 清扫波扫过单个分片所需的最晚脱离时间（毫秒）。
  public let pieceSweepMs: Double
  /// 整场消散动画的预计总时长（毫秒）。
  public let totalDurationMs: Double
  /// 当前粒子总数。
  public let count: Int

  /// 各分片存活标记；删除失败回滚时可停止指定分片绘制。
  public private(set) var alive: [Bool]

  // 采用结构体数组（SoA）存储粒子属性以提升每帧遍历缓存命中率。
  private let piece: [UInt8]
  private let startX: [Float]
  private let startY: [Float]
  private let vx: [Float]
  private let vy: [Float]
  private let lift: [Float]
  private let phase: [Float]
  private let delay: [Float]
  private let life: [Float]
  private let red: [UInt8]
  private let green: [UInt8]
  private let blue: [UInt8]
  private let baseAlpha: [UInt8]
  /// 约 35% 粒子在高清屏飘散后略大 1 像素，增强灰烬层次感。
  private let big: [UInt8]
  /// 静止帧使用的预乘 BGRA32 颜色缓存，避免未脱离像素每帧重复预乘。
  private let stillPixel: [UInt32]

  /// 是否已无任何可绘制粒子或所有分片均已停止。
  public var isEmpty: Bool { count == 0 || !alive.contains(true) }

  /// 计算清扫波扫过第 `pieceIndex` 个分片并可开始收拢列表行高的延迟（毫秒）。
  public func sweepPassedMs(for pieceIndex: Int) -> Double {
    Double(max(0, pieceIndex)) * Self.staggerMs + pieceSweepMs
  }

  /// 停止指定分片的粒子渲染（用于删除失败回滚）。
  public mutating func stop(piece index: Int) {
    guard index >= 0 && index < alive.count else { return }
    alive[index] = false
  }

  /// 停止所有分片的粒子渲染。
  public mutating func stopAll() {
    for i in alive.indices { alive[i] = false }
  }

  /// 从一组捕获的行片像素构建粒子场；若全部为背景色则返回 `nil`。
  public init?(
    pieces: [DustPieceSource],
    renderScale: Double,
    baseStep: Int = 1,
    seed: UInt64 = UInt64.random(in: 1...UInt64.max)
  ) {
    guard !pieces.isEmpty, renderScale > 0 else { return nil }
    let totalPixels = pieces.reduce(0) { $0 + max(0, $1.pixelWidth) * max(0, $1.pixelHeight) }
    guard totalPixels > 0 else { return nil }

    // 针对普通行保持 baseStep（默认 1，2x 下为 0.5pt），超大展开子树自动增步防掉帧。
    var chosenStep = max(1, baseStep)
    if totalPixels > 280_000 && chosenStep < 2 {
      chosenStep = 2
    }

    var samples = Self.extractSamples(pieces: pieces, step: chosenStep)
    while samples.count > Self.maxParticles && chosenStep < 4 {
      chosenStep += 1
      samples = Self.extractSamples(pieces: pieces, step: chosenStep)
    }
    guard !samples.isEmpty else { return nil }

    let total = samples.count
    var rng = DustRNG(seed: seed)

    var pieceArr = [UInt8]()
    var startXArr = [Float]()
    var startYArr = [Float]()
    var vxArr = [Float]()
    var vyArr = [Float]()
    var liftArr = [Float]()
    var phaseArr = [Float]()
    var delayArr = [Float]()
    var lifeArr = [Float]()
    var rArr = [UInt8]()
    var gArr = [UInt8]()
    var bArr = [UInt8]()
    var aArr = [UInt8]()
    var bigArr = [UInt8]()
    var stillArr = [UInt32]()

    pieceArr.reserveCapacity(total)
    startXArr.reserveCapacity(total)
    startYArr.reserveCapacity(total)
    vxArr.reserveCapacity(total)
    vyArr.reserveCapacity(total)
    liftArr.reserveCapacity(total)
    phaseArr.reserveCapacity(total)
    delayArr.reserveCapacity(total)
    lifeArr.reserveCapacity(total)
    rArr.reserveCapacity(total)
    gArr.reserveCapacity(total)
    bArr.reserveCapacity(total)
    aArr.reserveCapacity(total)
    bigArr.reserveCapacity(total)
    stillArr.reserveCapacity(total)

    var maxPieceSweep: Double = 0
    for sample in samples {
      pieceArr.append(sample.piece)
      startXArr.append(Float(sample.x))
      startYArr.append(Float(sample.y))
      vxArr.append(Float(22.0 + rng.nextUnit() * 78.0))
      vyArr.append(Float(-(8.0 + rng.nextUnit() * 40.0)))
      liftArr.append(Float(-(20.0 + rng.nextUnit() * 70.0)))
      phaseArr.append(Float(rng.nextUnit() * Double.pi * 2.0))

      let pieceSweep =
        (sample.fx * 0.88 + (1.0 - sample.fy) * 0.12) * Self.sweepMs + rng.nextUnit() * Self.jitterMs
      if pieceSweep > maxPieceSweep { maxPieceSweep = pieceSweep }
      delayArr.append(Float(Double(sample.piece) * Self.staggerMs + pieceSweep))
      lifeArr.append(Float(Self.lifeMs * (0.7 + rng.nextUnit() * 0.5)))

      rArr.append(sample.color.r)
      gArr.append(sample.color.g)
      bArr.append(sample.color.b)
      aArr.append(sample.color.a)
      bigArr.append(rng.nextUnit() < 0.35 ? 1 : 0)
      stillArr.append(
        Self.premultiplyBGRA(r: sample.color.r, g: sample.color.g, b: sample.color.b, a: UInt32(sample.color.a))
      )
    }

    self.step = chosenStep
    self.renderScale = renderScale
    self.pieceCount = pieces.count
    self.pieceSweepMs = maxPieceSweep
    self.totalDurationMs = Double(max(0, pieces.count - 1)) * Self.staggerMs + maxPieceSweep + Self.lifeMs * 1.2
    self.count = total
    self.alive = Array(repeating: true, count: pieces.count)
    self.piece = pieceArr
    self.startX = startXArr
    self.startY = startYArr
    self.vx = vxArr
    self.vy = vyArr
    self.lift = liftArr
    self.phase = phaseArr
    self.delay = delayArr
    self.life = lifeArr
    self.red = rArr
    self.green = gArr
    self.blue = bArr
    self.baseAlpha = aArr
    self.big = bigArr
    self.stillPixel = stillArr
  }

  /// 将经过 `elapsedMs` 毫秒后的粒子状态渲染到小端预乘 BGRA32 像素缓冲中。
  /// 返回值表示当前帧是否仍有未完全消散的存活粒子。
  @discardableResult
  public func render(
    at elapsedMs: Double,
    into pixels: UnsafeMutablePointer<UInt32>,
    width: Int,
    height: Int
  ) -> Bool {
    guard width > 0, height > 0 else { return false }
    let pixelCount = width * height
    pixels.initialize(repeating: 0, count: pixelCount)
    guard !isEmpty else { return false }

    let t = Float(elapsedMs)
    let scale = Float(renderScale)
    let baseSize = step
    let bigSize = renderScale >= 2.0 ? step + 1 : step
    let mid = baseSize / 2
    var anyActive = false

    for i in 0..<count {
      let pieceIndex = Int(piece[i])
      if !alive[pieceIndex] { continue }

      let lived = t - delay[i]
      if lived <= 0 {
        anyActive = true
        let px = Int((startX[i] * scale).rounded())
        let py = Int((startY[i] * scale).rounded())
        Self.put(
          x: px, y: py, size: baseSize, mid: mid, color: stillPixel[i],
          into: pixels, width: width, height: height
        )
        continue
      }

      let duration = life[i]
      let k = lived / duration
      if k >= 1.0 { continue }

      anyActive = true
      let s = lived * 0.001
      let driftX = startX[i] + vx[i] * s + sinf(phase[i] + s * 9.0) * 3.0 * k
      let driftY = startY[i] + vy[i] * s + lift[i] * s * s
      let px = Int((driftX * scale).rounded())
      let py = Int((driftY * scale).rounded())

      let fade = powf(1.0 - k, 1.8)
      let alpha = UInt32((Float(baseAlpha[i]) * fade).rounded())
      if alpha == 0 { continue }

      let color = Self.premultiplyBGRA(r: red[i], g: green[i], b: blue[i], a: alpha)
      let size = big[i] != 0 ? bigSize : baseSize
      Self.put(
        x: px, y: py, size: size, mid: mid, color: color,
        into: pixels, width: width, height: height
      )
    }

    return anyActive
  }

  /// 对预乘源像素与参考背景执行 Color-to-Alpha 去背（与桌面端 `dust.ts` 的 `unblend` 数学等价）。
  /// 若像素与背景视觉一致则返回 `nil`；否则返回直通前景 RGBA，使其重绘到该背景上时视觉完全一致。
  public static func unblendPremultipliedBGRA(
    pb: UInt8,
    pg: UInt8,
    pr: UInt8,
    pa: UInt8,
    background: DustRGBA
  ) -> DustRGBA? {
    // 完全或近似透明的源像素与背景混合后等于背景本身，直接跳过。
    if pa < 4 { return nil }

    let srcA = Double(pa) / 255.0
    let ba = Double(background.a) / 255.0
    let underR = (Double(background.r) / 255.0) * ba
    let underG = (Double(background.g) / 255.0) * ba
    let underB = (Double(background.b) / 255.0) * ba

    let invSrcA = 1.0 - srcA
    let outA = srcA + ba * invSrcA
    let outR = Double(pr) / 255.0 + invSrcA * underR
    let outG = Double(pg) / 255.0 + invSrcA * underG
    let outB = Double(pb) / 255.0 + invSrcA * underB

    var alpha = ba < 1.0 ? (outA - ba) / (1.0 - ba) : 0.0
    if underR > 0 { alpha = max(alpha, 1.0 - outR / underR) }
    if underR < 1 { alpha = max(alpha, (outR - underR) / (1.0 - underR)) }
    if underG > 0 { alpha = max(alpha, 1.0 - outG / underG) }
    if underG < 1 { alpha = max(alpha, (outG - underG) / (1.0 - underG)) }
    if underB > 0 { alpha = max(alpha, 1.0 - outB / underB) }
    if underB < 1 { alpha = max(alpha, (outB - underB) / (1.0 - underB)) }

    alpha = min(1.0, alpha)
    if alpha < 0.02 { return nil }

    let invAlpha = 1.0 - alpha
    let r = clampByte((outR - invAlpha * underR) / alpha)
    let g = clampByte((outG - invAlpha * underG) / alpha)
    let b = clampByte((outB - invAlpha * underB) / alpha)
    let a = clampByte(alpha)
    return DustRGBA(r: r, g: g, b: b, a: a)
  }

  // MARK: - 内部采样与像素写入

  private struct Sample {
    let piece: UInt8
    let fx: Double
    let fy: Double
    let x: Double
    let y: Double
    let color: DustRGBA
  }

  private static func extractSamples(pieces: [DustPieceSource], step: Int) -> [Sample] {
    let mid = step / 2
    var out: [Sample] = []

    for (pieceIndex, source) in pieces.enumerated() {
      guard pieceIndex < Int(UInt8.max),
        source.pixelWidth > 0,
        source.pixelHeight > 0,
        source.widthPt > 0,
        source.heightPt > 0
      else { continue }

      let scaleX = Double(source.pixelWidth) / source.widthPt
      let scaleY = Double(source.pixelHeight) / source.heightPt
      let spanX = Double(max(1, source.pixelWidth))
      let spanY = Double(max(1, source.pixelHeight))
      let bytes = source.bgraBytes
      let rowStride = source.bytesPerRow
      guard bytes.count >= source.pixelHeight * rowStride else { continue }

      var y = 0
      while y + mid < source.pixelHeight {
        let rowOffset = (y + mid) * rowStride
        let fy = Double(y) / spanY
        let ptY = source.originY + (Double(y + mid) + 0.5) / scaleY

        var x = 0
        while x + mid < source.pixelWidth {
          let offset = rowOffset + (x + mid) * 4
          if offset + 3 < bytes.count {
            if let color = unblendPremultipliedBGRA(
              pb: bytes[offset],
              pg: bytes[offset + 1],
              pr: bytes[offset + 2],
              pa: bytes[offset + 3],
              background: source.background
            ) {
              out.append(
                Sample(
                  piece: UInt8(pieceIndex),
                  fx: Double(x) / spanX,
                  fy: fy,
                  x: source.originX + (Double(x + mid) + 0.5) / scaleX,
                  y: ptY,
                  color: color
                )
              )
            }
          }
          x += step
        }
        y += step
      }
    }

    return out
  }

  @inline(__always)
  private static func clampByte(_ unit: Double) -> UInt8 {
    UInt8((min(1.0, max(0.0, unit)) * 255.0).rounded())
  }

  /// 将直通 RGB 与目标 alpha 打包为小端预乘 BGRA32（`0xAARRGGBB`）。
  @inline(__always)
  public static func premultiplyBGRA(r: UInt8, g: UInt8, b: UInt8, a: UInt32) -> UInt32 {
    let pr = (UInt32(r) * a + 127) / 255
    let pg = (UInt32(g) * a + 127) / 255
    let pb = (UInt32(b) * a + 127) / 255
    return (a << 24) | (pr << 16) | (pg << 8) | pb
  }

  /// 将预乘前景像素叠加到已有目标像素之上（快速整数 Porter-Duff source-over）。
  @inline(__always)
  private static func blendOver(src: UInt32, dst: UInt32) -> UInt32 {
    if dst == 0 { return src }
    let sa = src >> 24
    if sa >= 255 { return src }
    let inv = 255 - sa
    let da = dst >> 24
    let dr = (dst >> 16) & 0xFF
    let dg = (dst >> 8) & 0xFF
    let db = dst & 0xFF
    let outA = min(255, sa + (da * inv + 127) / 255)
    let outR = min(255, ((src >> 16) & 0xFF) + (dr * inv + 127) / 255)
    let outG = min(255, ((src >> 8) & 0xFF) + (dg * inv + 127) / 255)
    let outB = min(255, (src & 0xFF) + (db * inv + 127) / 255)
    return (outA << 24) | (outR << 16) | (outG << 8) | outB
  }

  @inline(__always)
  private static func put(
    x: Int,
    y: Int,
    size: Int,
    mid: Int,
    color: UInt32,
    into pixels: UnsafeMutablePointer<UInt32>,
    width: Int,
    height: Int
  ) {
    let startY = y - mid
    let endY = startY + size
    let startX = x - mid
    let endX = startX + size
    for py in startY..<endY {
      if py < 0 || py >= height { continue }
      let row = py * width
      for px in startX..<endX {
        if px < 0 || px >= width { continue }
        let idx = row + px
        pixels[idx] = blendOver(src: color, dst: pixels[idx])
      }
    }
  }
}
