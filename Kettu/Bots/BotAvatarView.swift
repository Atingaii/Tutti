import KettuKit
import SwiftUI
import UIKit

/// Squircle Bot avatar rendering origami presets, monograms, uploaded images, or installed pack
/// assets (`bots.readAvatar`, PNG/WebP/JPEG/SVG), along with status dot and private lock badges.
struct BotAvatarView: View {
  let avatar: BotAvatar
  var size: CGFloat = 44
  var status: BotStatus? = nil
  var unread: Bool = false
  var isPrivate: Bool = false
  var offline: Bool = false
  var host: HostModel? = nil
  var botId: String? = nil
  var fallbackName: String = ""
  /// 状态圆点外圈切割色，应与所在容器背景色保持一致。
  var ground: Color = Palette.app
  /// 空闲但在线活跃 Bot 是否显示右下角绿色就绪圆点。
  var showReadyDot: Bool = false
  /// 是否由头像内部绘制右下角状态圆点（当外层卡片自行叠加状态徽标时可置为 false）。
  var showStatusDot: Bool = true
  /// 安静模式（如头像选择宫格中仅静态展示，不循环播放动画）。
  var quiet: Bool = false

  /// The latest picture of `loadedBot`, which stays until the one asked for has been read.
  @State private var loadedImage: UIImage?
  @State private var loadedBot: String?

  private var cornerRadius: CGFloat { size * 0.265 }

  /// The Bot whose service's mark stands in for the picture it has not been given.
  private var marked: BotView? {
    guard let botId, let bot = host?.bot(botId), bot.external?.provider.showsMark(for: avatar) == true else {
      return nil
    }
    return bot
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    ZStack {
      content
        .frame(width: size, height: size)
        .clipShape(shape)
        .saturation(offline ? 0 : 1)
        .opacity(offline ? 0.62 : 1)
        .overlay {
          shape.strokeBorder(Palette.line, lineWidth: 0.5)
        }
    }
    .overlay(alignment: .bottomTrailing) {
      if showStatusDot {
        statusOverlay
      }
    }
    .overlay(alignment: .topTrailing) {
      if isPrivate && size >= 28 {
        privateLockBadge
      }
    }
    .task(id: imageLoadKey) {
      await loadCustomImageIfNeeded()
    }
    .accessibilityHidden(true)
  }

  private var targetAssetFile: String? {
    let effectiveStatus = (offline || quiet) ? nil : status
    let effectiveUnread = (offline || quiet) ? false : unread
    return avatar.assetFile(for: effectiveStatus, unread: effectiveUnread)
  }

  private var primaryAssetFile: String? {
    avatar.primaryAssetFile
  }

  /// The Bot across computers, as a row may be given another one.
  private var shownBot: String? {
    guard let host, let botId else { return nil }
    return "\(host.id)/\(botId)"
  }

  private var imageLoadKey: String? {
    guard let host, let botId, let shownBot, let file = targetAssetFile ?? primaryAssetFile else { return nil }
    let connected = host.state.isConnected ? "1" : "0"
    return "\(shownBot)/\(host.botAvatarVersion(botId))/\(connected)/\(file)"
  }

  private var displayedAssetImage: UIImage? {
    if let target = targetAssetFile, let cached = cachedImage(target) { return cached }
    if loadedBot == shownBot, let loadedImage { return loadedImage }
    return primaryAssetFile.flatMap(cachedImage)
  }

  private func cachedImage(_ file: String) -> UIImage? {
    guard let host, let botId else { return nil }
    return host.cachedBotAvatarImage(botId, file: file)
  }

  @ViewBuilder private var content: some View {
    switch avatar {
    case .preset(let preset, let palette):
      ZStack {
        palette.tileBackground
        BotOrigamiFigureView(
          preset: preset,
          palette: palette,
          size: size,
          status: offline ? nil : status,
          unread: unread,
          quiet: quiet || offline
        )
      }
    case .monogram(let text, let palette):
      if let marked, let account = marked.external {
        ExternalFace(
          provider: account.provider, color: account.color, size: size,
          away: marked.paused || marked.externalTrouble != nil)
      } else {
        monogramTile(text: text, palette: palette)
      }
    case .image(_, let crop):
      if let image = displayedAssetImage {
        let scale = max(1.0, min(4.0, crop?.scale ?? 1.0))
        let offsetX = (crop?.x ?? 0) * size
        let offsetY = (crop?.y ?? 0) * size
        Image(uiImage: image)
          .resizable()
          .interpolation(.high)
          .scaledToFill()
          .scaleEffect(scale)
          .offset(x: offsetX, y: offsetY)
      } else {
        monogramTile(text: fallbackInitials, palette: .slate)
      }
    case .pack(let pack):
      if let image = displayedAssetImage {
        ZStack {
          pack.tilePalette.tileBackground
          Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
        }
      } else {
        monogramTile(text: fallbackInitials, palette: pack.tilePalette)
      }
    }
  }

  private func monogramTile(text: String, palette: BotAvatarPalette) -> some View {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let display = trimmed.isEmpty ? fallbackInitials : String(trimmed.prefix(2)).uppercased()
    return ZStack {
      palette.tileBackground
      Text(verbatim: display)
        .font(.system(size: size * (display.count > 1 ? 0.36 : 0.44), weight: .bold, design: .rounded))
        .foregroundStyle(palette.ink)
        .minimumScaleFactor(0.7)
        .lineLimit(1)
    }
  }

  private var fallbackInitials: String {
    let trimmed = fallbackName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first else { return "B" }
    return String(first).uppercased()
  }

  @ViewBuilder private var statusOverlay: some View {
    if offline {
      dot(color: Palette.disabled)
    } else if let status {
      switch status {
      case .needsYou:
        dot(color: Palette.attDot)
      case .running:
        dot(color: Palette.online)
      case .paused:
        dot(color: Palette.disabled)
      case .idle:
        if unread {
          dot(color: Palette.control)
        } else if showReadyDot {
          dot(color: Palette.online)
        }
      }
    } else if unread {
      dot(color: Palette.control)
    }
  }

  private func dot(color: Color) -> some View {
    let dotSize = max(8, min(11, size * 0.24))
    let offset = max(1.5, size * 0.045)
    return Circle()
      .fill(color)
      .frame(width: dotSize, height: dotSize)
      .padding(2)
      .background(ground, in: Circle())
      .offset(x: offset, y: offset)
  }

  private var privateLockBadge: some View {
    let badgeSize = max(14, min(18, size * 0.34))
    let offset = max(2, size * 0.06)
    return ZStack {
      Circle().fill(ground)
      Circle()
        .fill(Palette.ink3.opacity(0.16))
        .padding(1.5)
      Image(systemName: "lock.fill")
        .font(.system(size: badgeSize * 0.48, weight: .semibold))
        .foregroundStyle(Palette.ink2)
    }
    .frame(width: badgeSize, height: badgeSize)
    .offset(x: offset, y: -offset)
  }

  private func loadCustomImageIfNeeded() async {
    guard let host, let botId, let target = targetAssetFile ?? primaryAssetFile else {
      loadedImage = nil
      loadedBot = nil
      return
    }
    if loadedBot != shownBot {
      loadedBot = shownBot
      loadedImage = nil
    }
    var files = [target]
    // The resting picture stands in for a state whose own cannot be read.
    if let primary = primaryAssetFile, primary != target { files.append(primary) }
    for file in files {
      let read = await host.botAvatarImage(botId, file: file)
      guard !Task.isCancelled else { return }
      if let image = read ?? cachedImage(file) {
        loadedImage = image
        return
      }
    }
    // Out of reach, the picture it had is still the best guess.
    if host.state.isConnected { loadedImage = nil }
  }
}

extension BotAvatarPalette {
  /// 与桌面端 `tokens.css` 完全对齐的浅/深色卡片背景色。
  var tileBackground: Color {
    switch self {
    case .fox: Color(light: 0xFFF0E8, dark: 0x362219)
    case .slate: Color(light: 0xEFF1F5, dark: 0x252A32)
    case .sage: Color(light: 0xEAF4EE, dark: 0x1C2E24)
    case .indigo: Color(light: 0xEEF0FF, dark: 0x22253A)
    case .amber: Color(light: 0xFDF5E4, dark: 0x312819)
    case .rose: Color(light: 0xFDEEF2, dark: 0x361F27)
    case .cyan: Color(light: 0xE8F5F8, dark: 0x192D33)
    case .plum: Color(light: 0xF5EFFA, dark: 0x2C2136)
    }
  }

  /// 兼容旧代码的柔和渐变色板属性。
  var gradient: LinearGradient {
    LinearGradient(colors: [topColor, bottomColor], startPoint: .topLeading, endPoint: .bottomTrailing)
  }

  var topColor: Color { tileBackground }
  var bottomColor: Color { tileBackground }

  /// 字母单字与图标使用的前景色（与桌面端 `--bot-avatar-*-fg` 完全一致）。
  var ink: Color {
    switch self {
    case .fox: Color(light: 0xC2410C, dark: 0xFF9A6C)
    case .slate: Color(light: 0x3B4656, dark: 0xC2CBD6)
    case .sage: Color(light: 0x266945, dark: 0x7FD4A0)
    case .indigo: Color(light: 0x3E47B8, dark: 0x9CA8FF)
    case .amber: Color(light: 0x8C5C00, dark: 0xEBBD62)
    case .rose: Color(light: 0xAB2E52, dark: 0xF08CA9)
    case .cyan: Color(light: 0x146375, dark: 0x72CFE0)
    case .plum: Color(light: 0x6B3D96, dark: 0xCCA2F0)
    }
  }

  /// 折纸主纸色（用于调色板圆点预览，与桌面端 `--bot-avatar-*-paper` 完全一致）。
  var swatchColor: Color {
    switch self {
    case .fox: Color(red: 0xFA / 255, green: 0x56 / 255, blue: 0x15 / 255)
    case .slate: Color(red: 0x5D / 255, green: 0x6E / 255, blue: 0x84 / 255)
    case .sage: Color(red: 0x2E / 255, green: 0x9E / 255, blue: 0x64 / 255)
    case .indigo: Color(red: 0x4F / 255, green: 0x5B / 255, blue: 0xE6 / 255)
    case .amber: Color(red: 0xF2 / 255, green: 0xA5 / 255, blue: 0x16 / 255)
    case .rose: Color(red: 0xE8 / 255, green: 0x45 / 255, blue: 0x7A / 255)
    case .cyan: Color(red: 0x16 / 255, green: 0x9C / 255, blue: 0xB8 / 255)
    case .plum: Color(red: 0x94 / 255, green: 0x55 / 255, blue: 0xD0 / 255)
    }
  }
}
