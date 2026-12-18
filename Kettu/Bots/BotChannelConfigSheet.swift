import KettuKit
import SwiftUI
import UIKit

/// 独立渠道插件配置 Sheet（对齐高保真设计稿帧 13 / 15，原生适配浅色与暗黑模式）：
/// - 头部：40pt 真实插件图标 + 名称 + 连接状态与配对数 + 关闭按钮；
/// - 开关与策略卡：Enable channel 软方开关、Default Bot 选择器、Reply mode、Allow group @mentions；
/// - Owner pairing（`/pair <code>` 等宽展示 + 过期倒计时 + Copy）；
/// - How to summon（`@handle <task>` + Copy）；
/// - Allowed scopes（当 `capabilities.scopes == true` 时支持增删标签芯片）；
/// - 底部操作区：`Test connection` 与 `New /pair code` 全量接入真实 RPC。
struct BotChannelConfigSheet: View {
  let host: HostModel
  let channel: BotChannelView
  /// 当从某 Bot 工作台进入时传入，便于直接修改该 Bot 的绑定、回复策略和允许范围。
  var bot: BotView? = nil

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var busy = false
  @State private var testing = false
  @State private var testFeedback: (ok: Bool, text: String)?
  @State private var pairingBusy = false
  @State private var copiedPair = false
  @State private var copiedSummon = false
  @State private var addingScope = false
  @State private var newScopeText = ""
  @State private var errorMessage: String?

  private var liveChannel: BotChannelView {
    host.botChannels.first(where: { $0.channelKey == channel.channelKey }) ?? channel
  }

  private var targetBot: BotView? {
    if let bot { return host.bot(bot.id) ?? bot }
    if let defaultId = liveChannel.config.defaultBotId, let matched = host.bot(defaultId) {
      return matched
    }
    return host.bots.first
  }

  private var binding: BotChannelBinding {
    guard let targetBot else { return BotChannelBinding() }
    return targetBot.binding(for: liveChannel.channelKey) ?? BotChannelBinding()
  }

  private var defaultBotLabel: String {
    guard let id = liveChannel.config.defaultBotId else { return String(localized: "None") }
    return host.bot(id)?.name ?? id
  }

  var body: some View {
    let ch = liveChannel
    let locale = WorkflowLocale.code

    VStack(spacing: 0) {
      header(ch: ch, locale: locale)

      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if !ch.missingRequiredSettings.isEmpty {
            missingSettingsNotice(ch)
              .padding(.horizontal, 16)
              .padding(.bottom, 12)
          }

          settingsCard(ch)
            .padding(.horizontal, 16)

          if ch.capabilities.pairing == true {
            pairingSection(ch)
          }

          if let summon = formattedSummonText(ch), !summon.isEmpty {
            summonSection(summon)
          }

          if ch.capabilities.scopes == true, let targetBot {
            scopesSection(bot: targetBot)
          }

          if let testFeedback {
            HStack(spacing: 6) {
              Image(icon: testFeedback.ok ? .checkCircle : .xCircle)
                .font(Typography.icon(14))
                .foregroundStyle(testFeedback.ok ? Palette.ok : Palette.dangerStrong)
              Text(verbatim: testFeedback.text)
                .font(Typography.facts)
                .foregroundStyle(testFeedback.ok ? Palette.success : Palette.danger)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
          }

          if let errorMessage {
            Text(verbatim: errorMessage)
              .font(Typography.facts)
              .foregroundStyle(Palette.danger)
              .padding(.horizontal, 20)
              .padding(.top, 10)
          }

          HStack(spacing: 8) {
            Button(action: runTest) {
              if testing {
                ProgressView().controlSize(.small)
              } else {
                Label("Test connection", image: .bolt)
              }
            }
            .buttonStyle(.secondary(.regular, fill: true))
            .disabled(!host.state.isConnected || testing)

            if ch.capabilities.pairing == true {
              Button(action: startPairing) {
                if pairingBusy {
                  ProgressView().controlSize(.small)
                } else {
                  Label("New /pair code", image: .key)
                }
              }
              .buttonStyle(.quiet(.regular, fill: true))
              .disabled(!host.state.isConnected || pairingBusy)
            }
          }
          .padding(.horizontal, 16)
          .padding(.top, 16)
        }
        .padding(.bottom, 28)
      }
      .scrollIndicators(.hidden)
    }
    .kettuSheet(desk: true)
    .presentationDetents([.medium, .large])
  }

  private func header(ch: BotChannelView, locale: String) -> some View {
    HStack(spacing: 11) {
      BotPluginIconTile(channel: ch, size: 40, cornerRadius: 11)

      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: ch.shownTitle(locale: locale))
          .font(Typography.navTitle)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        HStack(spacing: 5) {
          Circle()
            .fill(stateDotColor(ch))
            .frame(width: 6.5, height: 6.5)
          Text(verbatim: stateWord(ch))
            .foregroundStyle(stateTextColor(ch))
          Text(verbatim: "·")
            .foregroundStyle(Palette.ink3)
          Text(verbatim: host.displayName)
            .foregroundStyle(Palette.ink3)
          if ch.capabilities.pairing == true && !ch.config.ownerIds.isEmpty {
            Text(verbatim: "·")
              .foregroundStyle(Palette.ink3)
            Text("^[\(ch.config.ownerIds.count) owner](inflect: true) paired")
              .foregroundStyle(Palette.ink3)
          }
        }
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      SheetCloseButton()
    }
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .padding(.top, 16)
    .padding(.bottom, 12)
  }

  private func missingSettingsNotice(_ ch: BotChannelView) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 9) {
        Image(icon: .alert)
          .font(Typography.icon(15))
          .foregroundStyle(Palette.warning)
          .padding(.top, 1)
        VStack(alignment: .leading, spacing: 2) {
          Text("Needs setup on \(host.displayName)")
            .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
          Text(
            "Configure \(ch.missingRequiredSettings.joined(separator: ", ")) in this plugin's settings."
          )
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      Button {
        dismiss()
        app.open(.plugin(hostId: host.id, pluginId: ch.pluginId))
      } label: {
        Label("Open plugin settings", image: .settings)
      }
      .buttonStyle(.secondary(.small))
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .hairlineCard(radius: 16)
  }

  private func settingsCard(_ ch: BotChannelView) -> some View {
    VStack(spacing: 0) {
      // 1. 宿主机全局开关
      kvRow(first: true) {
        Text("Enable channel")
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        Toggle(
          "Enable channel",
          isOn: Binding(
            get: { ch.config.enabled },
            set: { configure(BotChannelConfigPatch(enabled: $0)) }
          )
        )
        .labelsHidden()
        .toggleStyle(.soft)
        .disabled(!host.state.isConnected || busy)
      }

      // 1b. 从某 Bot 进入时提供针对该 Bot 的绑定开关
      if let bot, let liveBot = host.bot(bot.id) ?? Optional(bot) {
        kvRow(first: false) {
          Text("Active for \(liveBot.name)")
            .foregroundStyle(Palette.ink)
          Spacer(minLength: 8)
          Toggle(
            "Active for Bot",
            isOn: Binding(
              get: { binding.enabled },
              set: { bind(botId: liveBot.id, patch: BotChannelBindingPatch(enabled: $0)) }
            )
          )
          .labelsHidden()
          .toggleStyle(.soft)
          .disabled(!host.state.isConnected || busy)
        }
      }

      // 2. Default Bot 选择器
      if !host.bots.isEmpty {
        kvRow(first: false) {
          Text("Default Bot")
            .foregroundStyle(Palette.ink)
          Spacer(minLength: 8)
          Menu {
            Button {
              configure(BotChannelConfigPatch(defaultBotId: .some(nil)))
            } label: {
              HStack {
                Text("None")
                if ch.config.defaultBotId == nil { Image(icon: .check) }
              }
            }
            ForEach(host.bots) { item in
              Button {
                configure(BotChannelConfigPatch(defaultBotId: .some(item.id)))
              } label: {
                HStack {
                  Text(verbatim: item.name)
                  if ch.config.defaultBotId == item.id { Image(icon: .check) }
                }
              }
            }
          } label: {
            HStack(spacing: 4) {
              Text(verbatim: defaultBotLabel)
                .foregroundStyle(Palette.ink)
              Image(icon: .chevronRight)
                .font(Typography.icon(12))
                .foregroundStyle(Palette.faint)
            }
            .font(Typography.scaled(14, relativeTo: .subheadline))
          }
          .disabled(!host.state.isConnected || busy)
        }
      }

      // 3. Reply mode 选择器（仅当插件声明支持且存在目标 Bot）
      if let replyModes = ch.capabilities.replyModes, !replyModes.isEmpty, let targetBot {
        let selectedMode = binding.replyMode ?? replyModes.first ?? ""
        kvRow(first: false) {
          Text("Reply mode")
            .foregroundStyle(Palette.ink)
          Spacer(minLength: 8)
          Menu {
            ForEach(replyModes, id: \.self) { mode in
              Button {
                bind(botId: targetBot.id, patch: BotChannelBindingPatch(replyMode: mode))
              } label: {
                HStack {
                  Text(verbatim: BotDisplay.replyModeLabel(mode))
                  if selectedMode == mode { Image(icon: .check) }
                }
              }
            }
          } label: {
            HStack(spacing: 4) {
              Text(verbatim: BotDisplay.replyModeLabel(selectedMode))
                .foregroundStyle(Palette.ink)
              Image(icon: .chevronRight)
                .font(Typography.icon(12))
                .foregroundStyle(Palette.faint)
            }
            .font(Typography.scaled(14, relativeTo: .subheadline))
          }
          .disabled(!host.state.isConnected || busy)
        }
      }

      // 4. Allow group @mentions 开关
      if ch.capabilities.group != false {
        kvRow(first: false) {
          Text("Allow group @mentions")
            .foregroundStyle(Palette.ink)
          Spacer(minLength: 8)
          Toggle(
            "Allow group @mentions",
            isOn: Binding(
              get: { ch.config.allowGroupMention },
              set: { configure(BotChannelConfigPatch(allowGroupMention: $0)) }
            )
          )
          .labelsHidden()
          .toggleStyle(.soft)
          .disabled(!host.state.isConnected || busy)
        }
      }
    }
    .hairlineCard(radius: 18)
  }

  private func pairingSection(_ ch: BotChannelView) -> some View {
    let pairing = ch.pairingCode
    let expiresDate = pairing.map { Date(timeIntervalSince1970: $0.expiresAt / 1000) }
    return VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("Owner pairing")
          .font(Typography.scaled(12.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
        Spacer()
        if let expiresDate, expiresDate > .now {
          HStack(spacing: 3) {
            Text("Expires in")
            Text(expiresDate, style: .timer)
          }
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.faint)
          .monospacedDigit()
        }
      }
      .padding(.horizontal, 20)
      .padding(.top, 16)
      .padding(.bottom, 6)

      HStack(spacing: 10) {
        if let pairing {
          let cmd = "/pair \(pairing.code)"
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: cmd)
              .font(Typography.mono(15, relativeTo: .callout, weight: .semibold))
              .foregroundStyle(Palette.ink)
            Text("Send in a direct message to pair your account")
              .font(Typography.scaled(11.5, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          Button {
            UIPasteboard.general.string = cmd
            copiedPair = true
            Task {
              try? await Task.sleep(for: .seconds(1.5))
              copiedPair = false
            }
          } label: {
            Label(copiedPair ? "Copied" : "Copy", image: copiedPair ? .check : .copy)
          }
          .buttonStyle(.primary(.small))
        } else {
          VStack(alignment: .leading, spacing: 2) {
            Text("No active pairing code")
              .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
            Text("Generate a 6-digit /pair code to link your owner account")
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          Button(action: startPairing) {
            Text("Generate")
          }
          .buttonStyle(.primary(.small))
          .disabled(!host.state.isConnected || pairingBusy)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .hairlineCard(radius: 16)
      .padding(.horizontal, 16)
    }
  }

  private func summonSection(_ command: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("How to summon")
        .font(Typography.scaled(12.5, .semibold, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 6)

      HStack(spacing: 10) {
        Text(verbatim: command)
          .font(Typography.mono(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
          .lineLimit(2)
          .frame(maxWidth: .infinity, alignment: .leading)

        Button {
          UIPasteboard.general.string = command
          copiedSummon = true
          Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiedSummon = false
          }
        } label: {
          Label(copiedSummon ? "Copied" : "Copy", image: copiedSummon ? .check : .copy)
        }
        .buttonStyle(.quiet(.small))
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .hairlineCard(radius: 16)
      .padding(.horizontal, 16)
    }
  }

  private func scopesSection(bot: BotView) -> some View {
    let scopes = binding.scope ?? []
    return VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("Allowed scopes")
          .font(Typography.scaled(12.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
        Spacer()
        Text("Optional filter")
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 20)
      .padding(.top, 16)
      .padding(.bottom, 6)

      VStack(alignment: .leading, spacing: 10) {
        BotChipFlow(spacing: 6) {
          ForEach(scopes, id: \.self) { scope in
            HStack(spacing: 5) {
              Text(verbatim: scope)
                .font(Typography.mono(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Button {
                let updated = scopes.filter { $0 != scope }
                bind(botId: bot.id, patch: BotChannelBindingPatch(scope: updated))
              } label: {
                Image(icon: .close)
                  .font(Typography.icon(10))
                  .foregroundStyle(Palette.ink3)
              }
              .buttonStyle(.plain)
              .disabled(!host.state.isConnected || busy)
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          }

          Button {
            withAnimation(.easeOut(duration: 0.16)) { addingScope.toggle() }
          } label: {
            HStack(spacing: 4) {
              Image(icon: .plus).font(Typography.icon(11))
              Text("Add scope")
            }
            .font(Typography.scaled(12, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .overlay(
              RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 1))
          }
          .buttonStyle(.plain)
          .disabled(!host.state.isConnected || busy)
        }

        if addingScope {
          HStack(spacing: 8) {
            TextField("e.g. KettuAI/ios", text: $newScopeText)
              .font(Typography.mono(13, relativeTo: .footnote))
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .padding(.horizontal, 10)
              .padding(.vertical, 7)
              .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
              .onSubmit { commitScope(botId: bot.id, current: scopes) }

            Button("Add") {
              commitScope(botId: bot.id, current: scopes)
            }
            .buttonStyle(.primary(.small))
            .disabled(newScopeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
          }
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .hairlineCard(radius: 18)
      .padding(.horizontal, 16)
    }
  }

  private func kvRow<Content: View>(first: Bool, @ViewBuilder content: () -> Content) -> some View {
    HStack(spacing: 12) {
      content()
    }
    .font(Typography.scaled(14.5, relativeTo: .callout))
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .frame(minHeight: 48)
    .overlay(alignment: .top) {
      if !first {
        Rectangle()
          .fill(Palette.lineSubtle)
          .frame(height: 0.5)
          .padding(.leading, 14)
      }
    }
  }

  private func formattedSummonText(_ ch: BotChannelView) -> String? {
    guard !ch.howToAsk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    let handle = targetBot?.handle ?? "dev"
    return ch.formattedHowToAsk(handle: handle)
  }

  private func stateDotColor(_ ch: BotChannelView) -> Color {
    if !ch.missingRequiredSettings.isEmpty { return Palette.warning }
    switch ch.state {
    case .connected: return Palette.online
    case .connecting, .reconnecting: return Palette.warning
    case .error: return Palette.dangerStrong
    case .off: return Palette.disabled
    }
  }

  private func stateWord(_ ch: BotChannelView) -> String {
    if !ch.missingRequiredSettings.isEmpty { return String(localized: "Needs setup") }
    return BotDisplay.channelStateLabel(ch.state)
  }

  private func stateTextColor(_ ch: BotChannelView) -> Color {
    if !ch.missingRequiredSettings.isEmpty { return Palette.warning }
    switch ch.state {
    case .connected: return Palette.success
    case .connecting, .reconnecting: return Palette.warning
    case .error: return Palette.danger
    case .off: return Palette.ink3
    }
  }

  private func commitScope(botId: String, current: [String]) {
    let trimmed = newScopeText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    newScopeText = ""
    addingScope = false
    guard !current.contains(trimmed) else { return }
    bind(botId: botId, patch: BotChannelBindingPatch(scope: current + [trimmed]))
  }

  private func configure(_ patch: BotChannelConfigPatch) {
    busy = true
    errorMessage = nil
    Task {
      do {
        _ = try await host.configureBotChannel(liveChannel.channelKey, config: patch)
      } catch {
        errorMessage = host.words(for: error)
      }
      busy = false
    }
  }

  private func bind(botId: String, patch: BotChannelBindingPatch) {
    busy = true
    errorMessage = nil
    Task {
      do {
        _ = try await host.bindBotChannel(botId: botId, channelKey: liveChannel.channelKey, binding: patch)
      } catch {
        errorMessage = host.words(for: error)
      }
      busy = false
    }
  }

  private func runTest() {
    testing = true
    errorMessage = nil
    Task {
      do {
        let result = try await host.testBotChannel(liveChannel.channelKey)
        if result.ok {
          let label = result.label?.isEmpty == false ? result.label! : String(localized: "Connection verified")
          testFeedback = (true, label)
        } else {
          testFeedback = (false, result.error ?? String(localized: "Connection test failed"))
        }
      } catch {
        testFeedback = (false, host.words(for: error) ?? String(localized: "Connection test failed"))
      }
      testing = false
    }
  }

  private func startPairing() {
    pairingBusy = true
    errorMessage = nil
    Task {
      do {
        _ = try await host.startBotChannelPairing(liveChannel.channelKey)
      } catch {
        errorMessage = host.words(for: error)
      }
      pairingBusy = false
    }
  }
}

/// 轻量化自动换行布局，用于允许范围标签芯片的紧凑排布。
struct BotChipFlow: Layout {
  var spacing: CGFloat = 6

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let proposedWidth = GeometrySafety.proposalWidth(proposal.width)
    let maxWidth = proposedWidth ?? .infinity
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rowHeight: CGFloat = 0
    var widest: CGFloat = 0
    for view in subviews {
      let raw = view.sizeThatFits(.unspecified)
      let width = GeometrySafety.nonNegativeFinite(raw.width)
      let height = GeometrySafety.nonNegativeFinite(raw.height)
      if x > 0 && x + width > maxWidth {
        x = 0
        y += rowHeight + gap
        rowHeight = 0
      }
      rowHeight = max(rowHeight, height)
      x += width + gap
      widest = max(widest, x - gap)
    }
    return CGSize(width: proposedWidth ?? widest, height: y + rowHeight)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    var x = bounds.minX
    var y = bounds.minY
    var rowHeight: CGFloat = 0
    for view in subviews {
      let raw = view.sizeThatFits(.unspecified)
      let size = CGSize(
        width: GeometrySafety.nonNegativeFinite(raw.width),
        height: GeometrySafety.nonNegativeFinite(raw.height)
      )
      if x > bounds.minX && x + size.width > bounds.maxX {
        x = bounds.minX
        y += rowHeight + gap
        rowHeight = 0
      }
      view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
      rowHeight = max(rowHeight, size.height)
      x += size.width + gap
    }
  }
}
