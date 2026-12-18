import CoreGraphics
import Foundation
import KettuKit

/// 折纸动物头像的 5 种动画状态（与桌面端 `bot-figure.tsx` 的 `FigureState` 一一对应）。
enum BotOrigamiState: Equatable, Sendable {
  case idle
  case working
  case needs
  case paused
  case done
}

/// 单个层或部件的仿射变换参数（位移以 tile 百分比存储，绘制时按 `100 / fit` 换算为绘图坐标）。
struct BotOrigamiTransform: Equatable, Sendable {
  var txPct: CGFloat = 0
  var tyPct: CGFloat = 0
  var rotDeg: CGFloat = 0
  var sx: CGFloat = 1
  var sy: CGFloat = 1
  var opacity: CGFloat = 1

  static let identity = BotOrigamiTransform()

  var isIdentity: Bool {
    txPct == 0 && tyPct == 0 && rotDeg == 0 && sx == 1 && sy == 1 && opacity == 1
  }

  /// 将两个变换按顺序组合（静态姿态 + 循环动效）。
  func combined(with other: BotOrigamiTransform) -> BotOrigamiTransform {
    BotOrigamiTransform(
      txPct: txPct + other.txPct,
      tyPct: tyPct + other.tyPct,
      rotDeg: rotDeg + other.rotDeg,
      sx: sx * other.sx,
      sy: sy * other.sy,
      opacity: opacity * other.opacity
    )
  }
}

/// 单个时刻整只折纸动物的完整变换快照。
struct BotOrigamiFrame: Sendable {
  /// 整体静态姿态（绕 `figure.pose` 支点）。
  var bodyPose: BotOrigamiTransform = .identity
  /// 整体循环微动（绕 `figure.loop` 支点）。
  var bodyLoop: BotOrigamiTransform = .identity
  /// 工作状态背景热晕透明度（0 表示不绘制）。
  var glowOpacity: CGFloat = 0
  /// 视线水平偏移（百分比）。
  var eyeLookXPct: CGFloat = 0
  /// 眼睛缩放（用于专注窄眼、警觉大眼与眨眼）。
  var eyeScaleX: CGFloat = 1
  var eyeScaleY: CGFloat = 1
  /// 睡眠态左上角漂浮 `z z` 标记的参数（仅 paused 且非小尺寸显示）。
  var sleepMarks: [(xPct: CGFloat, yPct: CGFloat, opacity: CGFloat, scale: CGFloat)] = []
}

/// 12 只折纸动物的状态姿态与关键帧数学求值器（1:1 复刻桌面端 `bot-figure.css`）。
enum BotOrigamiMotion {
  /// 庆祝动效总时长（秒），覆盖最长的 `spoutBig`（0.9s）。
  static let doneDuration: TimeInterval = 0.95

  /// 计算当前时刻的整只动物框架级变换（不含各具名子部件）。
  static func evaluateFrame(
    animal: BotAvatarPreset,
    state: BotOrigamiState,
    elapsed: TimeInterval,
    animate: Bool,
    showSleepMarks: Bool
  ) -> BotOrigamiFrame {
    var frame = BotOrigamiFrame()
    let animal = animal.resolvedAnimal

    // 1. 静态整体姿态
    if state == .paused {
      frame.bodyPose.opacity = 0.58
      switch animal {
      case .whale:
        frame.bodyPose.tyPct = 6
        frame.bodyPose.rotDeg = 4
      case .penguin:
        frame.bodyPose.tyPct = 2
      case .lamb:
        frame.bodyPose.tyPct = 8
      default:
        break
      }
    }

    // 2. 眼睛静态变形
    switch state {
    case .working:
      frame.eyeScaleY = 0.7
    case .needs:
      frame.eyeScaleX = 1.3
      frame.eyeScaleY = 1.3
    default:
      break
    }

    // 3. 睡眠 z 标记（静止态也保留柔和静态 z，动态时漂浮淡入淡出）
    if state == .paused && showSleepMarks {
      if animate {
        let z1 = evalSleepZ(elapsed: elapsed, delay: 0, baseX: 10, baseY: 16, scale: 1.0)
        let z2 = evalSleepZ(elapsed: elapsed, delay: 1.5, baseX: 18, baseY: 9, scale: 0.76)
        frame.sleepMarks = [z1, z2]
      } else {
        frame.sleepMarks = [
          (xPct: 11, yPct: 16, opacity: 0.72, scale: 1.0),
          (xPct: 19, yPct: 10, opacity: 0.52, scale: 0.76),
        ]
      }
    }

    guard animate else {
      if state == .working { frame.glowOpacity = 0.22 }
      return frame
    }

    // 4. 共享循环动效与动物专属整体循环
    switch state {
    case .idle:
      frame.bodyLoop = animBreathe(phase(elapsed, duration: 3.6))
      let blinkY = animBlink(phase(elapsed, duration: 4.4))
      frame.eyeScaleY *= blinkY

    case .working:
      frame.glowOpacity = animHeat(phase(elapsed, duration: 1.6))
      frame.eyeLookXPct = animDart(phase(elapsed, duration: 2.2))
      switch animal {
      case .whale, .turtle:
        frame.bodyLoop = animSwim(phase(elapsed, duration: 1.0))
      case .snail:
        frame.bodyLoop = animSwim(phase(elapsed, duration: 0.8))
      case .penguin:
        frame.bodyLoop = animWaddle(phase(elapsed, duration: 0.6))
      case .rabbit, .lamb:
        frame.bodyLoop = animBob(phase(elapsed, duration: 0.5))
      case .bat:
        frame.bodyLoop = animBob(phase(elapsed, duration: 0.4))
      default:
        break
      }

    case .needs:
      frame.bodyLoop = animHop(phase(elapsed, duration: 1.6))

    case .paused:
      break

    case .done:
      frame.bodyLoop = animHop1(once(elapsed, duration: 0.7))
    }

    return frame
  }

  /// 计算指定具名部件的静态姿态 + 动态循环叠加变换。
  static func evaluatePart(
    animal: BotAvatarPreset,
    partName: String,
    state: BotOrigamiState,
    elapsed: TimeInterval,
    animate: Bool,
    unread: Bool
  ) -> BotOrigamiTransform {
    let animal = animal.resolvedAnimal
    let pose = partPose(animal: animal, part: partName, state: state, unread: unread)
    guard animate else { return pose }
    let loop = partLoop(animal: animal, part: partName, state: state, elapsed: elapsed)
    return pose.combined(with: loop)
  }

  // MARK: - 部件静态姿态（对齐 bot-figure.css 全部静态规则）

  private static func partPose(
    animal: BotAvatarPreset,
    part: String,
    state: BotOrigamiState,
    unread: Bool
  ) -> BotOrigamiTransform {
    var t = BotOrigamiTransform.identity

    // 鲸鱼喷水柱默认隐藏，仅在 working / needs / done / unread 时可见
    if part == "spout" {
      let visible = state == .working || state == .needs || state == .done || (state == .idle && unread)
      t.opacity = visible ? 1 : 0
      if state == .needs {
        t.sx = 1.25
        t.sy = 1.25
      }
      return t
    }

    switch (animal, state, part) {
    // 鲸鱼
    case (.whale, .paused, "tail"):
      t.rotDeg = -24

    // 狐狸
    case (.fox, .needs, "head"):
      t.rotDeg = -8
    case (.fox, .needs, "earL"), (.fox, .needs, "earR"):
      t.sx = 1.12
      t.sy = 1.12
    case (.fox, .paused, "tail"):
      t.rotDeg = 26
    case (.fox, .paused, "head"):
      t.rotDeg = 6
      t.tyPct = 2
    case (.fox, .paused, "earL"), (.fox, .paused, "earR"):
      t.sy = 0.45

    // 大象
    case (.elephant, .needs, "trunk"):
      t.rotDeg = -38
    case (.elephant, .needs, "earL"), (.elephant, .needs, "earR"):
      t.sx = 1.08
    case (.elephant, .paused, "trunk"):
      t.rotDeg = 10
      t.sx = 0.92
      t.sy = 0.92
    case (.elephant, .paused, "earL"), (.elephant, .paused, "earR"):
      t.sx = 0.75

    // 企鹅
    case (.penguin, .needs, "flipL"):
      t.rotDeg = 45
    case (.penguin, .needs, "flipR"):
      t.rotDeg = -45
    case (.penguin, .paused, "flipL"):
      t.rotDeg = -12
      t.sx = 0.9
      t.sy = 0.9
    case (.penguin, .paused, "flipR"):
      t.rotDeg = 10
      t.sx = 0.9
      t.sy = 0.9

    // 兔子
    case (.rabbit, .needs, "earL"), (.rabbit, .needs, "earR"):
      t.sx = 1.08
      t.sy = 1.08
    case (.rabbit, .paused, "earL"):
      t.rotDeg = -18
      t.sy = 0.5
    case (.rabbit, .paused, "earR"):
      t.rotDeg = 18
      t.sy = 0.5

    // 熊
    case (.bear, .needs, "head"):
      t.rotDeg = -8
    case (.bear, .needs, "earL"), (.bear, .needs, "earR"):
      t.sx = 1.12
      t.sy = 1.12
    case (.bear, .paused, "head"):
      t.rotDeg = 9
      t.tyPct = 2

    // 猫头鹰
    case (.owl, .needs, "head"):
      t.rotDeg = -14
    case (.owl, .paused, "head"):
      t.tyPct = 3
      t.rotDeg = 4
    case (.owl, .paused, "wingL"), (.owl, .paused, "wingR"):
      t.sx = 0.9

    // 狮子
    case (.lion, .needs, "head"):
      t.rotDeg = -8
    case (.lion, .needs, "mane"):
      t.sx = 1.08
      t.sy = 1.08
    case (.lion, .paused, "mane"):
      t.sx = 0.94
      t.sy = 0.94
    case (.lion, .paused, "head"):
      t.rotDeg = 8
      t.tyPct = 2
    case (.lion, .paused, "tail"):
      t.rotDeg = -30

    // 乌龟
    case (.turtle, .needs, "head"):
      t.txPct = 3
      t.tyPct = -4
      t.rotDeg = -8
    case (.turtle, .paused, "head"):
      t.txPct = -10
      t.tyPct = 4
      t.sx = 0.7
      t.sy = 0.7
    case (.turtle, .paused, "flipFL"), (.turtle, .paused, "flipFR"), (.turtle, .paused, "flipBL"):
      t.sx = 0.55
      t.sy = 0.55

    // 蜗牛
    case (.snail, .needs, "neck"):
      t.sy = 1.12
      t.rotDeg = -6
    case (.snail, .paused, "neck"):
      t.txPct = -14
      t.sx = 0.55
      t.sy = 0.55

    // 蝙蝠
    case (.bat, .needs, "wingL"):
      t.rotDeg = 14
    case (.bat, .needs, "wingR"):
      t.rotDeg = -14
    case (.bat, .needs, "earL"), (.bat, .needs, "earR"):
      t.sx = 1.18
      t.sy = 1.18
    case (.bat, .paused, "wingL"), (.bat, .paused, "wingR"):
      t.sx = 0.38
    case (.bat, .paused, "earL"), (.bat, .paused, "earR"):
      t.sy = 0.6

    // 绵羊
    case (.lamb, .needs, "earL"):
      t.rotDeg = 14
    case (.lamb, .needs, "earR"):
      t.rotDeg = -14
    case (.lamb, .paused, "legL"), (.lamb, .paused, "legM"), (.lamb, .paused, "legR"):
      t.sy = 0.35
    case (.lamb, .paused, "earL"):
      t.rotDeg = -20
    case (.lamb, .paused, "earR"):
      t.rotDeg = 20

    default:
      break
    }
    return t
  }

  // MARK: - 部件动态循环（对齐 bot-figure.css 全部动画规则）

  private static func partLoop(
    animal: BotAvatarPreset,
    part: String,
    state: BotOrigamiState,
    elapsed: TimeInterval
  ) -> BotOrigamiTransform {
    switch (animal, state, part) {
    // 鲸鱼
    case (.whale, .idle, "tail"):
      return animSway(phase(elapsed, duration: 3.6))
    case (.whale, .working, "tail"):
      return animWag(phase(elapsed, duration: 0.5))
    case (.whale, .working, "spout"):
      return animSpout(phase(elapsed, duration: 1.0))
    case (.whale, .needs, "spout"):
      return animSpout(phase(elapsed, duration: 0.6))
    case (.whale, .done, "spout"):
      return animSpoutBig(once(elapsed, duration: 0.9))

    // 狐狸
    case (.fox, .idle, "tail"):
      return animSway(phase(elapsed, duration: 3.6))
    case (.fox, .working, "tail"):
      return animWag(phase(elapsed, duration: 0.5))
    case (.fox, .working, "head"):
      return animNod(phase(elapsed, duration: 1.0))
    case (.fox, .working, "earL"):
      return animFlick(phase(elapsed, duration: 1.0), sign: -1)
    case (.fox, .working, "earR"):
      return animFlick(phase(elapsed, duration: 1.0, delay: 0.5), sign: 1)
    case (.fox, .done, "tail"):
      return animWag(repeatCount(elapsed, duration: 0.35, count: 2))

    // 大象
    case (.elephant, .idle, "trunk"):
      return animSway(phase(elapsed, duration: 3.6))
    case (.elephant, .working, "trunk"):
      return animTrunk(phase(elapsed, duration: 0.8))
    case (.elephant, .working, "earL"):
      return animFlapX(phase(elapsed, duration: 0.8))
    case (.elephant, .working, "earR"):
      return animFlapX(phase(elapsed, duration: 0.8, delay: 0.4))
    case (.elephant, .done, "trunk"):
      return animToot(once(elapsed, duration: 0.7))

    // 企鹅
    case (.penguin, .idle, "flipL"), (.penguin, .idle, "flipR"):
      return animSway(phase(elapsed, duration: 3.6))
    case (.penguin, .working, "flipL"):
      return animFlip(phase(elapsed, duration: 0.3), sign: 1)
    case (.penguin, .working, "flipR"):
      return animFlip(phase(elapsed, duration: 0.3), sign: -1)
    case (.penguin, .done, "flipL"):
      return animFlip(repeatCount(elapsed, duration: 0.35, count: 2), sign: 1)
    case (.penguin, .done, "flipR"):
      return animFlip(repeatCount(elapsed, duration: 0.35, count: 2), sign: -1)

    // 兔子
    case (.rabbit, .idle, "earR"):
      return animTwitch(phase(elapsed, duration: 5.0))
    case (.rabbit, .working, "earL"):
      return animFlick(phase(elapsed, duration: 0.5), sign: -1)
    case (.rabbit, .working, "earR"):
      return animFlick(phase(elapsed, duration: 0.5, delay: 0.25), sign: 1)
    case (.rabbit, .done, "earL"):
      return animFlick(repeatCount(elapsed, duration: 0.35, count: 2), sign: -1)
    case (.rabbit, .done, "earR"):
      return animFlick(repeatCount(elapsed, duration: 0.35, count: 2), sign: 1)

    // 熊
    case (.bear, .idle, "earR"):
      return animTwitch(phase(elapsed, duration: 5.0))
    case (.bear, .working, "head"):
      return animNod(phase(elapsed, duration: 1.2))
    case (.bear, .working, "legL"):
      return animKick(phase(elapsed, duration: 0.6), sign: -1)
    case (.bear, .working, "legR"):
      return animKick(phase(elapsed, duration: 0.6, delay: 0.3), sign: 1)
    case (.bear, .done, "legL"):
      return animKick(repeatCount(elapsed, duration: 0.35, count: 2), sign: -1)
    case (.bear, .done, "legR"):
      return animKick(repeatCount(elapsed, duration: 0.35, count: 2), sign: 1)

    // 猫头鹰
    case (.owl, .idle, "head"):
      return animSwivel(phase(elapsed, duration: 5.0))
    case (.owl, .working, "wingL"):
      return animFlip(phase(elapsed, duration: 0.5), sign: 1)
    case (.owl, .working, "wingR"):
      return animFlip(phase(elapsed, duration: 0.5), sign: -1)
    case (.owl, .done, "wingL"):
      return animFlip(repeatCount(elapsed, duration: 0.35, count: 2), sign: 1)
    case (.owl, .done, "wingR"):
      return animFlip(repeatCount(elapsed, duration: 0.35, count: 2), sign: -1)

    // 狮子
    case (.lion, .idle, "tail"):
      return animSway(phase(elapsed, duration: 3.6))
    case (.lion, .working, "mane"):
      return animMane(phase(elapsed, duration: 0.8))
    case (.lion, .working, "head"):
      return animNod(phase(elapsed, duration: 0.8))
    case (.lion, .working, "tail"):
      return animWag(phase(elapsed, duration: 0.4))
    case (.lion, .done, "mane"):
      return animManeBig(once(elapsed, duration: 0.7))

    // 乌龟
    case (.turtle, .idle, "flipFL"), (.turtle, .idle, "flipFR"):
      return animSway(phase(elapsed, duration: 3.0))
    case (.turtle, .working, "flipFL"), (.turtle, .working, "flipBL"):
      return animPaddle(phase(elapsed, duration: 0.5))
    case (.turtle, .working, "flipFR"):
      return animPaddle(phase(elapsed, duration: 0.5, delay: 0.25))
    case (.turtle, .done, "head"):
      return animPeek(once(elapsed, duration: 0.7))

    // 蜗牛
    case (.snail, .idle, "neck"):
      return animSway(phase(elapsed, duration: 3.6))
    case (.snail, .working, "neck"):
      return animStretch(phase(elapsed, duration: 0.8))
    case (.snail, .working, "shell"):
      return animSway(phase(elapsed, duration: 0.8))
    case (.snail, .done, "neck"):
      return animStretch(repeatCount(elapsed, duration: 0.35, count: 2))

    // 蝙蝠
    case (.bat, .idle, "wingL"), (.bat, .idle, "wingR"):
      return animBreatheY(phase(elapsed, duration: 3.6))
    case (.bat, .working, "wingL"):
      return animBat(phase(elapsed, duration: 0.4), sign: 1)
    case (.bat, .working, "wingR"):
      return animBat(phase(elapsed, duration: 0.4), sign: -1)
    case (.bat, .done, "wingL"):
      return animBat(repeatCount(elapsed, duration: 0.35, count: 2), sign: 1)
    case (.bat, .done, "wingR"):
      return animBat(repeatCount(elapsed, duration: 0.35, count: 2), sign: -1)

    // 绵羊
    case (.lamb, .idle, "earR"):
      return animTwitch(phase(elapsed, duration: 5.0))
    case (.lamb, .working, "wool"):
      return animPuff(phase(elapsed, duration: 0.5))
    case (.lamb, .working, "legL"), (.lamb, .working, "legR"):
      return animStep(phase(elapsed, duration: 0.5))
    case (.lamb, .working, "legM"):
      return animStep(phase(elapsed, duration: 0.5, delay: 0.25))
    case (.lamb, .done, "wool"):
      return animPuff(repeatCount(elapsed, duration: 0.35, count: 2))
    case (.lamb, .done, "earL"):
      return animFlick(repeatCount(elapsed, duration: 0.35, count: 2), sign: -1)
    case (.lamb, .done, "earR"):
      return animFlick(repeatCount(elapsed, duration: 0.35, count: 2), sign: 1)

    default:
      return .identity
    }
  }

  // MARK: - 关键帧曲线函数（与 @keyframes kbf-* 一一对应）

  private static func phase(_ elapsed: TimeInterval, duration: TimeInterval, delay: TimeInterval = 0) -> Double {
    guard duration > 0 else { return 0 }
    let shifted = (elapsed - delay).truncatingRemainder(dividingBy: duration)
    let positive = shifted < 0 ? shifted + duration : shifted
    return positive / duration
  }

  private static func once(_ elapsed: TimeInterval, duration: TimeInterval) -> Double {
    guard duration > 0 else { return 1 }
    return min(1, max(0, elapsed / duration))
  }

  private static func repeatCount(_ elapsed: TimeInterval, duration: TimeInterval, count: Int) -> Double {
    let total = duration * Double(count)
    guard elapsed < total else { return 1 }
    return phase(elapsed, duration: duration)
  }

  private enum Ease {
    case inOut
    case out

    func apply(_ u: Double) -> Double {
      switch self {
      case .inOut:
        return 0.5 - 0.5 * cos(.pi * u)
      case .out:
        let inv = 1 - u
        return 1 - inv * inv
      }
    }
  }

  private static func easeOut(_ u: Double) -> Double {
    Ease.out.apply(u)
  }

  private static func wave(_ p: Double) -> Double {
    // 0 -> 1 (0.5) -> 0 (1.0) 的平滑余弦脉冲
    0.5 - 0.5 * cos(2 * .pi * p)
  }

  private static func lerp(_ a: CGFloat, _ b: CGFloat, _ u: Double) -> CGFloat {
    a + (b - a) * CGFloat(u)
  }

  private static func sample(_ p: Double, stops: [(Double, CGFloat)], ease: Ease = .inOut) -> CGFloat {
    guard let first = stops.first else { return 0 }
    if p <= first.0 { return first.1 }
    for idx in 1..<stops.count {
      let prev = stops[idx - 1]
      let next = stops[idx]
      if p <= next.0 {
        let span = max(0.0001, next.0 - prev.0)
        return lerp(prev.1, next.1, ease.apply((p - prev.0) / span))
      }
    }
    return stops.last?.1 ?? 0
  }

  private static func animBreathe(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(tyPct: lerp(0, -1.2, wave(p)))
  }

  private static func animBreatheY(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(sy: lerp(1, 0.9, wave(p)))
  }

  private static func animBlink(_ p: Double) -> CGFloat {
    sample(p, stops: [(0, 1), (0.93, 1), (0.955, 0.12), (1, 1)])
  }

  private static func animHeat(_ p: Double) -> CGFloat {
    lerp(0.16, 0.36, wave(p))
  }

  private static func animDart(_ p: Double) -> CGFloat {
    lerp(-1.6, 1.6, wave(p))
  }

  private static func animBob(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(tyPct: lerp(0, -2.5, wave(p)))
  }

  private static func animStep(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(tyPct: lerp(0, -2.5, wave(p)))
  }

  private static func animHop(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(
      tyPct: sample(p, stops: [(0, 0), (0.12, -6), (0.24, 0), (0.32, -2.5), (0.4, 0), (1, 0)])
    )
  }

  private static func animHop1(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(
      tyPct: sample(p, stops: [(0, 0), (0.3, -7), (0.6, 0), (0.78, -2), (1, 0)], ease: .out)
    )
  }

  private static func animSwim(_ p: Double) -> BotOrigamiTransform {
    let w = wave(p)
    return BotOrigamiTransform(txPct: lerp(-1.5, 1.5, w), tyPct: lerp(0, -1.2, w))
  }

  private static func animWaddle(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(rotDeg: lerp(-5, 5, wave(p)))
  }

  private static func animSway(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(rotDeg: lerp(-4, 4, wave(p)))
  }

  private static func animWag(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(rotDeg: lerp(-14, 10, wave(p)))
  }

  private static func animSpout(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(sy: lerp(0.55, 1.1, wave(p)))
  }

  private static func animSpoutBig(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(
      sy: sample(p, stops: [(0, 0.2), (0.4, 1.4), (1, 0.9)], ease: .out)
    )
  }

  private static func animNod(_ p: Double) -> BotOrigamiTransform {
    let w = wave(p)
    return BotOrigamiTransform(tyPct: lerp(0, 2.6, w), rotDeg: lerp(0, 3, w))
  }

  private static func animFlick(_ p: Double, sign: CGFloat) -> BotOrigamiTransform {
    BotOrigamiTransform(
      rotDeg: sample(p, stops: [(0, 0), (0.3, 18 * sign), (0.6, 0), (1, 0)])
    )
  }

  private static func animFlip(_ p: Double, sign: CGFloat) -> BotOrigamiTransform {
    BotOrigamiTransform(rotDeg: lerp(0, 18 * sign, wave(p)))
  }

  private static func animKick(_ p: Double, sign: CGFloat) -> BotOrigamiTransform {
    BotOrigamiTransform(rotDeg: lerp(0, 12 * sign, wave(p)))
  }

  private static func animTrunk(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(rotDeg: lerp(-10, 12, wave(p)))
  }

  private static func animToot(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(
      rotDeg: sample(p, stops: [(0, 0), (0.4, -40), (0.7, -30), (1, 0)], ease: .out)
    )
  }

  private static func animFlapX(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(sx: lerp(1, 0.8, wave(p)))
  }

  private static func animTwitch(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(
      rotDeg: sample(
        p,
        stops: [(0, 0), (0.84, 0), (0.87, -18), (0.90, 0), (0.93, -12), (0.96, 0), (1, 0)]
      )
    )
  }

  private static func animSwivel(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(
      rotDeg: sample(p, stops: [(0, 0), (0.70, 0), (0.78, 10), (0.90, 10), (1, 0)])
    )
  }

  private static func animMane(_ p: Double) -> BotOrigamiTransform {
    let s = lerp(1, 1.06, wave(p))
    return BotOrigamiTransform(sx: s, sy: s)
  }

  private static func animManeBig(_ p: Double) -> BotOrigamiTransform {
    let s = sample(p, stops: [(0, 1), (0.4, 1.14), (0.7, 0.98), (1, 1)], ease: .out)
    return BotOrigamiTransform(sx: s, sy: s)
  }

  private static func animPaddle(_ p: Double) -> BotOrigamiTransform {
    BotOrigamiTransform(rotDeg: lerp(-14, 14, wave(p)))
  }

  private static func animPeek(_ p: Double) -> BotOrigamiTransform {
    let tx = sample(p, stops: [(0, 0), (0.4, 3), (1, 0)], ease: .out)
    let ty = sample(p, stops: [(0, 0), (0.4, -4), (1, 0)], ease: .out)
    let rot = sample(p, stops: [(0, 0), (0.4, -8), (1, 0)], ease: .out)
    return BotOrigamiTransform(txPct: tx, tyPct: ty, rotDeg: rot)
  }

  private static func animStretch(_ p: Double) -> BotOrigamiTransform {
    let w = wave(p)
    return BotOrigamiTransform(rotDeg: lerp(0, -4, w), sy: lerp(1, 1.07, w))
  }

  private static func animBat(_ p: Double, sign: CGFloat) -> BotOrigamiTransform {
    BotOrigamiTransform(
      rotDeg: sample(p, stops: [(0, 0), (0.4, 24 * sign), (0.8, -8 * sign), (1, 0)])
    )
  }

  private static func animPuff(_ p: Double) -> BotOrigamiTransform {
    let s = lerp(1, 1.03, wave(p))
    return BotOrigamiTransform(sx: s, sy: s)
  }

  private static func evalSleepZ(
    elapsed: TimeInterval,
    delay: TimeInterval,
    baseX: CGFloat,
    baseY: CGFloat,
    scale: CGFloat
  ) -> (xPct: CGFloat, yPct: CGFloat, opacity: CGFloat, scale: CGFloat) {
    let p = phase(elapsed, duration: 3.0, delay: delay)
    let opacity = sample(p, stops: [(0, 0), (0.3, 0.85), (1, 0)], ease: .out)
    let dx = lerp(0, 4, easeOut(p))
    let dy = lerp(3, -8, easeOut(p))
    return (xPct: baseX + dx, yPct: baseY + dy, opacity: opacity, scale: scale)
  }
}
