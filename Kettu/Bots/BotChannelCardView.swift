import KettuKit
import SwiftUI

/// 紧凑渠道插件分组卡（对齐高保真设计稿帧 02 / 04 / 11）：
/// - 单张原生 18pt 圆角分组卡，每行 58pt；
/// - 含真实 34pt 插件图标、单行连接状态与策略摘要；
/// - 缺必填配置时显示轻巧 `Setup ›`，否则展示原生 `SoftSwitch`；
/// - 点击整行弹出独立 `BotChannelConfigSheet` 进行深度配置。
struct BotChannelsGroupCard: View {
  struct Item: Identifiable {
    let host: HostModel
    let channel: BotChannelView
    var id: String { "\(host.id)/\(channel.channelKey)" }
  }

  let items: [Item]
  /// 传入具体 Bot 时开关控制该 Bot 对此渠道的绑定状态；为 nil 时控制宿主机全局渠道开关。
  var bot: BotView? = nil
  /// 多主机混排时在副标题中附带电脑名称。
  var showHostName: Bool = false
  /// 空态引导卡片中隐藏开关，统一以 `Setup ›` 引导配置。
  var setupOnly: Bool = false
  let onSelect: (HostModel, BotChannelView) -> Void

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
        BotChannelCompactRow(
          host: item.host,
          channel: item.channel,
          bot: bot,
          showHostName: showHostName,
          setupOnly: setupOnly,
          onTap: { onSelect(item.host, item.channel) }
        )
        .overlay(alignment: .top) {
          if index > 0 {
            Rectangle()
              .fill(Palette.lineSubtle)
              .frame(height: 0.5)
              .padding(.leading, 59)
          }
        }
      }
    }
    .hairlineCard(radius: 18)
  }
}

/// 紧凑 58pt 单行渠道插件条目，可单独复用或组合进 `BotChannelsGroupCard`。
struct BotChannelCompactRow: View {
  let host: HostModel
  let channel: BotChannelView
  var bot: BotView? = nil
  var showHostName: Bool = false
  var setupOnly: Bool = false
  let onTap: () -> Void

  @State private var busy = false

  private var liveChannel: BotChannelView {
    host.botChannels.first(where: { $0.channelKey == channel.channelKey }) ?? channel
  }

  private var liveBot: BotView? {
    bot.flatMap { host.bot($0.id) ?? $0 }
  }

  private var binding: BotChannelBinding {
    guard let liveBot else { return BotChannelBinding() }
    return liveBot.binding(for: liveChannel.channelKey) ?? BotChannelBinding()
  }

  private var defaultTagText: String? {
    let ch = liveChannel
    guard let defaultId = ch.config.defaultBotId else { return nil }
    if let liveBot {
      return defaultId == liveBot.id ? String(localized: "Default") : nil
    }
    guard let matched = host.bot(defaultId) else { return nil }
    let short = matched.name.split(separator: " ").first.map(String.init) ?? matched.name
    return String(localized: "Default: \(short)")
  }

  var body: some View {
    let ch = liveChannel
    let locale = WorkflowLocale.code
    let needsSetup = setupOnly || !ch.missingRequiredSettings.isEmpty

    HStack(spacing: 11) {
      Button(action: onTap) {
        HStack(spacing: 11) {
          BotPluginIconTile(channel: ch, size: 34, cornerRadius: 9)

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(verbatim: ch.shownTitle(locale: locale))
                .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              if let tag = defaultTagText {
                BotMiniTag(verbatim: tag)
              }
            }

            HStack(spacing: 5) {
              if !setupOnly {
                Circle()
                  .fill(statusDotColor(ch))
                  .frame(width: 6.5, height: 6.5)
                Text(verbatim: statusText(ch))
                  .foregroundStyle(statusTextColor(ch))
                  .fixedSize()
                if let detail = detailText(ch, locale: locale), !detail.isEmpty {
                  Text(verbatim: "·")
                    .foregroundStyle(Palette.ink3)
                    .fixedSize()
                  Text(verbatim: detail)
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
                }
              } else {
                Text(verbatim: ch.shownDescription(locale: locale) ?? BotDisplay.channelStateLabel(ch.state))
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(1)
              }
            }
            .font(Typography.scaled(12.5, relativeTo: .footnote))
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
      }
      .buttonStyle(.plain)

      if needsSetup {
        Button(action: onTap) {
          HStack(spacing: 2) {
            Text("Setup")
            Image(icon: .chevronRight).font(Typography.icon(11, .semibold))
          }
          .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.primaryInk)
          .padding(.horizontal, 10)
          .frame(height: 28)
          .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
      } else {
        Toggle(
          "Channel enabled",
          isOn: Binding(
            get: { liveBot != nil ? binding.enabled : ch.config.enabled },
            set: { next in toggleChannel(enabled: next) }
          )
        )
        .labelsHidden()
        .toggleStyle(.soft)
        .disabled(!host.state.isConnected || busy)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(minHeight: 58)
  }

  private func statusDotColor(_ ch: BotChannelView) -> Color {
    if !ch.missingRequiredSettings.isEmpty { return Palette.warning }
    switch ch.state {
    case .connected: return Palette.online
    case .connecting, .reconnecting: return Palette.warning
    case .error: return Palette.dangerStrong
    case .off: return Palette.disabled
    }
  }

  private func statusText(_ ch: BotChannelView) -> String {
    if !ch.missingRequiredSettings.isEmpty {
      return String(localized: "Needs setup")
    }
    return BotDisplay.channelStateLabel(ch.state)
  }

  private func statusTextColor(_ ch: BotChannelView) -> Color {
    if !ch.missingRequiredSettings.isEmpty { return Palette.warning }
    switch ch.state {
    case .connected: return Palette.success
    case .connecting, .reconnecting: return Palette.warning
    case .error: return Palette.danger
    case .off: return Palette.ink3
    }
  }

  private func detailText(_ ch: BotChannelView, locale: String) -> String? {
    if !ch.missingRequiredSettings.isEmpty {
      if ch.capabilities.scopes == true, let scopes = binding.scope, !scopes.isEmpty {
        let countText = BotDisplay.pluralized(scopes.count, singular: "scope", plural: "scopes")
        return String(localized: "\(countText) allowed")
      }
      return String(localized: "Configure on \(host.displayName)")
    }
    if liveBot != nil {
      if let mode = binding.replyMode, !mode.isEmpty {
        return BotDisplay.replyModeLabel(mode)
      }
      if let scopes = binding.scope, !scopes.isEmpty {
        return BotDisplay.pluralized(scopes.count, singular: "scope", plural: "scopes")
      }
    }
    var parts: [String] = []
    if showHostName { parts.append(host.displayName) }
    if let detail = ch.detail, !detail.isEmpty {
      parts.append(detail)
    } else if !ch.config.ownerIds.isEmpty {
      parts.append(String(localized: "Paired owner DM"))
    } else if let desc = ch.shownDescription(locale: locale) {
      parts.append(desc)
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private func toggleChannel(enabled: Bool) {
    busy = true
    let key = liveChannel.channelKey
    Task {
      defer { busy = false }
      if let liveBot {
        _ = try? await host.bindBotChannel(
          botId: liveBot.id,
          channelKey: key,
          binding: BotChannelBindingPatch(enabled: enabled)
        )
      } else {
        _ = try? await host.configureBotChannel(key, config: BotChannelConfigPatch(enabled: enabled))
      }
    }
  }
}
