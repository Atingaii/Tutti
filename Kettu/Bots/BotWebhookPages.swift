import KettuKit
import SwiftUI
import UIKit

// One webhook: its address, how it is checked, what the Bot does with a call, its secret and its
// calls; making a new one; and its secret, shown once.

/// What outside services call: each webhook with what the Bot does then, and the latest calls.
struct BotWebhooksPage: View {
  let host: HostModel
  let bot: BotView

  @State private var adding = false
  @State private var secret: BotWebhookSecretResult?

  private var online: Bool { host.state.isConnected }

  private var today: Double { Calendar.current.startOfDay(for: .now).timeIntervalSince1970 * 1000 }

  var body: some View {
    let hooks = bot.webhooks ?? []
    let calls = (bot.webhookDeliveries ?? []).sorted { $0.at > $1.at }.prefix(20)
    Form {
      Section {
        BotLead(text: Text("Each call opens a session in which \(bot.name) does what you wrote for it."))
      }
      Section {
        if hooks.isEmpty {
          Button {
            adding = true
          } label: {
            Label("New webhook", image: .plus).labelStyle(TintedLabelStyle())
          }
          .disabled(!online || bot.isPrivate)
        } else {
          ForEach(hooks) { hook in row(hook) }
        }
      } footer: {
        if bot.isPrivate {
          FormFootnoteMark { Text("\(bot.name) is private, so nothing comes in from outside.") }
        }
      }
      if !calls.isEmpty {
        Section("Recent calls") {
          ForEach(calls) { call in BotWebhookCallRow(call: call, hooks: hooks) }
        }
      }
    }
    .botPage(Text("Webhooks"), bot: bot, on: host)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          adding = true
        } label: {
          Image(icon: .plus)
        }
        .disabled(!online || bot.isPrivate)
        .accessibilityLabel("New webhook")
      }
    }
    .drawer(isPresented: $adding) { BotNewWebhookDrawer(host: host, bot: bot) { secret = $0 } }
    .drawer(item: $secret) { BotWebhookSecretDrawer(result: $0) }
  }

  private func row(_ hook: BotWebhook) -> some View {
    let count = (bot.webhookDeliveries ?? []).count { $0.webhookId == hook.id && $0.at >= today }
    return NavigationLink {
      BotWebhookDetailPage(host: host, botId: bot.id, webhookId: hook.id)
    } label: {
      LabeledContent {
        if !hook.enabled {
          Text("Off")
        } else if count > 0 {
          Text("\(count) today").fixedSize()
        }
      } label: {
        TwoLineLabel(
          title: Text(verbatim: hook.name), note: Text(verbatim: hook.instruction), icon: .webhook)
      }
    }
    .opacity(bot.isPrivate ? 0.5 : 1)
  }
}

/// One call: what came of it and when.
private struct BotWebhookCallRow: View {
  let call: BotWebhookDelivery
  var hooks: [BotWebhook] = []

  var body: some View {
    LabeledContent {
      Text(verbatim: BotV2Labels.shortRowTime(call.at)).fixedSize()
    } label: {
      TwoLineLabel(title: title, note: note, icon: call.status == .accepted ? .checkCircle : .xCircle)
    }
    .accessibilityElement(children: .combine)
  }

  private var title: Text {
    guard call.status == .accepted else { return Text("Refused") }
    switch call.outcome {
    case .joined: return Text("Joined an open session")
    case .repeat: return Text("Same call again")
    default: return Text("Accepted")
    }
  }

  private var note: Text? {
    var parts: [String] = []
    if hooks.count > 1, let name = hooks.first(where: { $0.id == call.webhookId })?.name { parts.append(name) }
    if call.status != .accepted {
      parts.append(BotV2Labels.webhookCauseText(call.cause, fallback: call.reason ?? refusal))
    }
    if call.callback == .failed { parts.append(String(localized: "Its answer could not be sent back")) }
    return parts.isEmpty ? nil : Text(verbatim: parts.joined(separator: " · "))
  }

  private var refusal: String? {
    switch call.status {
    case .invalidSignature: String(localized: "Signature did not match")
    case .rateLimited: String(localized: "Too many calls")
    default: nil
    }
  }
}

/// One webhook, to change or delete.
struct BotWebhookDetailPage: View {
  let host: HostModel
  let botId: String
  let webhookId: String

  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var instruction = ""
  @State private var maxLevel: BotGrantLevel = .read
  @State private var authMode: BotWebhookAuthMode = .signature
  @State private var authHeader = ""
  @State private var callbackUrl = ""
  @State private var selectedProjectPath = ""
  @State private var saving = false
  @State private var rotating = false
  @State private var confirmRotate = false
  @State private var confirmDelete = false
  @State private var secretShown: BotWebhookSecretResult?
  @State private var copiedUrl = false
  @State private var failure: String?

  private var bot: BotView? { host.bot(botId) }
  private var webhook: BotWebhook? { bot?.webhooks?.first { $0.id == webhookId } }
  private var deliveries: [BotWebhookDelivery] {
    (bot?.webhookDeliveries ?? []).filter { $0.webhookId == webhookId }
  }
  private var online: Bool { host.state.isConnected }
  private var authHeaderValid: Bool {
    authMode != .token || isValidBotWebhookAuthHeaderInput(authHeader)
  }

  var body: some View {
    Group {
      if let bot, let webhook {
        let fullUrl = bot.webhookBaseUrl.map {
          "\($0.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/\(webhook.id)"
        }
        let grantedProjects = bot.grantedProjects
        Form {
          Section {
            Toggle(
              "Enabled",
              isOn: Binding(
                get: { webhook.enabled },
                set: { newVal in
                  Task {
                    do {
                      _ = try await host.updateBotWebhook(
                        botId: bot.id, webhookId: webhook.id, changes: BotWebhookInput(enabled: newVal))
                    } catch { failure = host.words(for: error) }
                  }
                }
              )
            )
            .disabled(!online)

            if let fullUrl {
              VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                  Text("Endpoint URL")
                    .font(Typography.scaled(12, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3)
                  Spacer()
                  BotWebhookAuthModePill(mode: webhook.authMode)
                  if webhook.authMode == .token, let hdr = webhook.authHeader, !hdr.isEmpty {
                    BotMiniTag(verbatim: hdr)
                  }
                }
                Text(verbatim: fullUrl)
                  .font(Typography.mono(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink)
                  .textSelection(.enabled)
                Button {
                  UIPasteboard.general.string = fullUrl
                  copiedUrl = true
                } label: {
                  Label(copiedUrl ? "Copied URL" : "Copy URL", image: copiedUrl ? .check : .copy)
                    .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
                }
                .buttonStyle(.secondary(.regular))
              }
              .padding(.vertical, 3)
            } else {
              HStack {
                Text("Sign in to a Tutti account on \(host.displayName) to get a reachable webhook URL.")
                  .font(Typography.scaled(13, relativeTo: .footnote))
                  .foregroundStyle(Palette.warning)
                Spacer(minLength: 6)
                BotWebhookAuthModePill(mode: webhook.authMode)
              }
            }
          }

          Section {
            webhookAuthRow($authMode)
              .disabled(!online)

            Text(verbatim: BotV2Labels.webhookAuthModeDescription(authMode))
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)

            if authMode == .token {
              VStack(alignment: .leading, spacing: 4) {
                TextField("Custom header (optional, e.g. X-Codeup-Token)", text: $authHeader)
                  .font(Typography.mono(13.5, relativeTo: .footnote))
                  .textInputAutocapitalization(.never)
                  .autocorrectionDisabled()
                if !authHeaderValid {
                  Text("Header name may only contain letters, digits, and hyphens (max 64 characters).")
                    .font(Typography.scaled(12, relativeTo: .caption))
                    .foregroundStyle(Palette.danger)
                } else {
                  Text("Leave empty to accept built-in token headers, Authorization: Bearer, or ?token= / ?secret=.")
                    .font(Typography.scaled(11.5, relativeTo: .caption2))
                    .foregroundStyle(Palette.ink3)
                }
              }
              .padding(.vertical, 2)
            } else if authMode == .none {
              HStack(alignment: .top, spacing: 8) {
                Image(icon: .alert)
                  .font(Typography.icon(15, .medium))
                  .foregroundStyle(Palette.warning)
                  .padding(.top, 1)
                Text(
                  "Anyone with this URL can trigger this Bot without a secret. Keep the maximum permission level as low as possible."
                )
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.warning)
                .fixedSize(horizontal: false, vertical: true)
              }
              .padding(.vertical, 3)
            }
          } header: {
            Text("Authentication")
          }

          Section("Configuration") {
            TextField("Name", text: $name)
            VStack(alignment: .leading, spacing: 4) {
              Text("Instruction")
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
              TextField("What to do when called", text: $instruction, axis: .vertical)
                .lineLimit(3...6)
            }
            webhookLevelRow($maxLevel)
            webhookPlaceRow($selectedProjectPath, projects: grantedProjects.map { ($0.path, $0.name) })
            TextField("Callback URL (optional)", text: $callbackUrl)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .keyboardType(.URL)

            Button(saving ? "Saving…" : "Save changes") {
              save(bot: bot, webhook: webhook, grantedProjects: grantedProjects)
            }
            .disabled(
              saving || !online || !authHeaderValid
                || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
          }

          Section {
            LabeledContent("Secret rotated", value: BotV2Labels.relativeTime(host.clock.local(webhook.secretAt)))
            Button {
              confirmRotate = true
            } label: {
              HStack {
                if rotating {
                  DotMatrix(phase: .chase, size: 14, tint: Palette.primaryInk)
                } else {
                  Image(icon: .rotate)
                }
                Text(rotateButtonTitle(for: webhook.authMode))
              }
            }
            .disabled(!online || rotating)
          } header: {
            Text(secretSectionTitle(for: webhook.authMode))
          } footer: {
            FormFootnoteMark {
              Text(secretSectionFooter(for: webhook.authMode, hostName: host.displayName))
            }
          }

          if !deliveries.isEmpty {
            Section("Recent calls") {
              ForEach(deliveries) { call in BotWebhookCallRow(call: call) }
            }
          }

          Section {
            DestructiveRow(title: Text("Delete webhook…")) { confirmDelete = true }
              .disabled(!online)
          }
        }
        .botPage(Text(verbatim: webhook.name), bot: bot, on: host)
        .onAppear {
          name = webhook.name
          instruction = webhook.instruction
          maxLevel = webhook.maxLevel
          authMode = webhook.authMode
          authHeader = webhook.authHeader ?? ""
          callbackUrl = webhook.callbackUrl ?? ""
          selectedProjectPath = webhook.project?.path ?? ""
        }
        .alert("Rotate signing secret?", isPresented: $confirmRotate) {
          Button("Rotate", role: .destructive) { rotateSecret(bot: bot) }
          Button("Cancel", role: .cancel) {}
        } message: {
          Text("The old secret stops working immediately.")
        }
        .alert("Delete webhook?", isPresented: $confirmDelete) {
          Button("Delete", role: .destructive) { deleteWebhook(bot: bot) }
          Button("Cancel", role: .cancel) {}
        } message: {
          Text("Incoming requests to this URL will be rejected immediately.")
        }
        .drawer(item: $secretShown) { BotWebhookSecretDrawer(result: $0) }
        .failureAlert($failure)
      } else {
        ContentUnavailableView("Webhook not found", image: .link)
      }
    }
  }

  private func secretSectionTitle(for mode: BotWebhookAuthMode) -> String {
    switch mode {
    case .signature: String(localized: "Signing secret")
    case .token: String(localized: "Webhook token")
    case .none: String(localized: "Callback secret")
    }
  }

  private func rotateButtonTitle(for mode: BotWebhookAuthMode) -> String {
    switch mode {
    case .signature: String(localized: "Rotate signing secret")
    case .token: String(localized: "Rotate webhook token")
    case .none: String(localized: "Rotate callback secret")
    }
  }

  private func secretSectionFooter(for mode: BotWebhookAuthMode, hostName: String) -> String {
    switch mode {
    case .none:
      String(
        localized:
          "No-auth mode does not require a secret for incoming calls; the secret is only used to sign callback responses."
      )
    case .signature, .token:
      String(
        localized:
          "Secrets are stored only in \(hostName)’s key store and shown once on creation or rotation.")
    }
  }

  private func save(bot: BotView, webhook: BotWebhook, grantedProjects: [BotChannelProject]) {
    guard authHeaderValid else { return }
    saving = true
    let cb = callbackUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let proj: BotChannelProject? =
      selectedProjectPath.isEmpty
      ? nil
      : grantedProjects.first { $0.path == selectedProjectPath }
    let nextAuthHeader: String?? =
      if authMode == .token {
        .some(cleanBotWebhookAuthHeader(authHeader))
      } else if webhook.authHeader != nil {
        .some(nil)
      } else {
        nil
      }
    let input = BotWebhookInput(
      name: name.trimmingCharacters(in: .whitespacesAndNewlines),
      instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
      maxLevel: maxLevel,
      callbackUrl: .some(cb.isEmpty ? nil : cb),
      authMode: authMode,
      authHeader: nextAuthHeader,
      project: .some(proj)
    )
    Task {
      defer { saving = false }
      do {
        _ = try await host.updateBotWebhook(botId: bot.id, webhookId: webhookId, changes: input)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func rotateSecret(bot: BotView) {
    rotating = true
    Task {
      defer { rotating = false }
      do {
        secretShown = try await host.rotateBotWebhook(botId: bot.id, webhookId: webhookId)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func deleteWebhook(bot: BotView) {
    Task {
      do {
        _ = try await host.removeBotWebhook(botId: bot.id, webhookId: webhookId)
        dismiss()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

/// Making a webhook; its secret shows once it is made.
struct BotNewWebhookDrawer: View {
  let host: HostModel
  let bot: BotView
  let onCreated: (BotWebhookSecretResult) -> Void

  @Environment(\.putAway) private var putAway
  @State private var name = ""
  @State private var instruction = ""
  @State private var maxLevel: BotGrantLevel = .read
  @State private var authMode: BotWebhookAuthMode = .signature
  @State private var authHeader = ""
  @State private var callbackUrl = ""
  @State private var selectedProjectPath = ""
  @State private var creating = false
  @State private var failure: String?

  private var authHeaderValid: Bool {
    authMode != .token || isValidBotWebhookAuthHeaderInput(authHeader)
  }

  private var grantedProjects: [BotChannelProject] { bot.grantedProjects }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("New webhook")) {
        Button(creating ? "Creating…" : "Create", action: create)
          .buttonStyle(.primary)
          .disabled(
            creating || !host.state.isConnected || !authHeaderValid
              || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      Form {
        Section {
          TextField("Name (e.g. Sentry alerts)", text: $name)
          TextField("Instruction for each incoming payload", text: $instruction, axis: .vertical)
            .lineLimit(3...6)
        }
        Section("Authentication") {
          webhookAuthRow($authMode)
          Text(verbatim: BotV2Labels.webhookAuthModeDescription(authMode))
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)

          if authMode == .token {
            VStack(alignment: .leading, spacing: 4) {
              TextField("Custom header (optional, e.g. X-Codeup-Token)", text: $authHeader)
                .font(Typography.mono(13.5, relativeTo: .footnote))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
              if !authHeaderValid {
                Text("Header name may only contain letters, digits, and hyphens (max 64 characters).")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.danger)
              } else {
                Text("Leave empty to accept built-in token headers, Authorization: Bearer, or ?token= / ?secret=.")
                  .font(Typography.scaled(11.5, relativeTo: .caption2))
                  .foregroundStyle(Palette.ink3)
              }
            }
            .padding(.vertical, 2)
          } else if authMode == .none {
            HStack(alignment: .top, spacing: 8) {
              Image(icon: .alert)
                .font(Typography.icon(15, .medium))
                .foregroundStyle(Palette.warning)
                .padding(.top, 1)
              Text(
                "Anyone with this URL can trigger this Bot without a secret. Keep the maximum permission level as low as possible."
              )
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.warning)
              .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 3)
          }
        }
        Section("Scope & safety") {
          webhookLevelRow($maxLevel)
          webhookPlaceRow($selectedProjectPath, projects: grantedProjects.map { ($0.path, $0.name) })
          TextField("Callback URL (optional)", text: $callbackUrl)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
        }
      }
      .deskForm()
      .failureAlert($failure)
    }
    .drawerHeight(.half(600, tall: 820))
  }

  private func create() {
    guard authHeaderValid else { return }
    creating = true
    let cb = callbackUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let proj = grantedProjects.first { $0.path == selectedProjectPath }
    let cleanedHeader = authMode == .token ? cleanBotWebhookAuthHeader(authHeader) : nil
    let input = BotWebhookInput(
      name: name.trimmingCharacters(in: .whitespacesAndNewlines),
      instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
      maxLevel: maxLevel,
      callbackUrl: cb.isEmpty ? nil : .some(cb),
      enabled: true,
      authMode: authMode,
      authHeader: cleanedHeader.map { .some($0) },
      project: proj.map { .some($0) }
    )
    Task {
      defer { creating = false }
      do {
        let result = try await host.createBotWebhook(botId: bot.id, webhook: input)
        putAway()
        onCreated(result)
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

/// A webhook's secret, shown once.
struct BotWebhookSecretDrawer: View {
  let result: BotWebhookSecretResult

  @Environment(\.putAway) private var putAway
  @State private var copiedSecret = false
  @State private var copiedUrl = false
  @State private var copiedTokenUrl = false

  private var webhook: BotWebhook? {
    if let wid = result.webhookId {
      return result.bot.webhooks?.first { $0.id == wid }
    }
    return result.bot.webhooks?.last
  }

  private var authMode: BotWebhookAuthMode {
    webhook?.authMode ?? .signature
  }

  private var authHeader: String? {
    webhook?.authHeader
  }

  private var tokenUrl: String {
    let encoded = result.secret.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? result.secret
    return result.url.contains("?") ? "\(result.url)&token=\(encoded)" : "\(result.url)?token=\(encoded)"
  }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text(verbatim: sheetTitle)) {
        Button("Saved it", action: putAway).buttonStyle(.primary)
      }
      Form {
        Section {
          HStack(spacing: 10) {
            Image(icon: authMode == .none ? .link : .key)
              .font(Typography.icon(18))
              .foregroundStyle(authMode == .none ? Palette.warning : Palette.att)
            Text(verbatim: noticeText)
              .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(authMode == .none ? Palette.warning : Palette.att)
          }
        }

        Section("Endpoint URL") {
          Text(verbatim: result.url)
            .font(Typography.mono(12.5, relativeTo: .caption))
            .textSelection(.enabled)
          Button {
            UIPasteboard.general.string = result.url
            copiedUrl = true
          } label: {
            Label(copiedUrl ? "Copied URL" : "Copy URL", image: copiedUrl ? .check : .copy)
          }
        }

        if authMode == .token {
          Section("URL with token") {
            Text(verbatim: tokenUrl)
              .font(Typography.mono(12.5, relativeTo: .caption))
              .textSelection(.enabled)
            Button {
              SensitiveClipboard.copy(tokenUrl)
              copiedTokenUrl = true
            } label: {
              Label(
                copiedTokenUrl ? "Copied · clears in 60s" : "Copy URL with token",
                image: copiedTokenUrl ? .check : .copy)
            }
          }
        }

        Section(secretHeading) {
          Text(verbatim: result.secret)
            .font(Typography.mono(13.5, relativeTo: .footnote, weight: .semibold))
            .foregroundStyle(Palette.primaryInk)
            .textSelection(.enabled)
          Button {
            SensitiveClipboard.copy(result.secret)
            copiedSecret = true
          } label: {
            Label(copiedSecret ? "Copied · clears in 60s" : "Copy secret", image: copiedSecret ? .check : .copy)
          }
        }
      }
      .deskForm()
    }
    .drawerHeight(.half(560, tall: 760))
  }

  private var sheetTitle: String {
    switch authMode {
    case .signature: String(localized: "Webhook secret")
    case .token: String(localized: "Save your webhook token")
    case .none: String(localized: "Webhook URL ready")
    }
  }

  private var secretHeading: String {
    switch authMode {
    case .signature: String(localized: "Signing secret (HMAC-SHA256)")
    case .token: String(localized: "Webhook token")
    case .none: String(localized: "Callback secret")
    }
  }

  private var noticeText: String {
    switch authMode {
    case .signature:
      String(localized: "Save this signing secret now. It will never be shown again.")
    case .token:
      if let authHeader, !authHeader.isEmpty {
        String(
          localized:
            "This token is shown only once. Send it in the \(authHeader) header, Authorization: Bearer, or ?token=.")
      } else {
        String(
          localized:
            "This token is shown only once. Send it in a supported token header, Authorization: Bearer, or ?token=.")
      }
    case .none:
      String(
        localized:
          "No-auth mode accepts requests to this URL without verification. Save the secret below only if you verify callback responses."
      )
    }
  }
}

// MARK: - The choices of a webhook

@MainActor private func webhookAuthRow(_ mode: Binding<BotWebhookAuthMode>) -> BotChoiceRow {
  BotChoiceRow(title: Text("Authentication"), value: BotV2Labels.webhookAuthModeTitle(mode.wrappedValue)) {
    BotWebhookAuthMode.allCases.map { one in
      .row(BotV2Labels.webhookAuthModeTitle(one), on: mode.wrappedValue == one) { mode.wrappedValue = one }
    }
  }
}

/// Full access is only shown where it is set already; a call from outside is not given it here.
@MainActor private func webhookLevelRow(_ level: Binding<BotGrantLevel>) -> BotChoiceRow {
  BotChoiceRow(title: Text("Max level"), value: BotV2Labels.grantLevelTitle(level.wrappedValue)) {
    BotGrantLevel.allCases.filter { $0 != .full || level.wrappedValue == .full }.map { one in
      .row(BotV2Labels.grantLevelTitle(one), on: level.wrappedValue == one) { level.wrappedValue = one }
    }
  }
}

@MainActor private func webhookPlaceRow(
  _ path: Binding<String>, projects: [(path: String, name: String)]
) -> BotChoiceRow {
  let own = String(localized: "Bot workspace (default)")
  return BotChoiceRow(
    title: Text("Run in"), value: projects.first { $0.path == path.wrappedValue }?.name ?? own
  ) {
    [.row(own, icon: .home, on: path.wrappedValue.isEmpty) { path.wrappedValue = "" }]
      + projects.map { project in
        .row(project.name, icon: .folder, on: path.wrappedValue == project.path) { path.wrappedValue = project.path }
      }
  }
}
