import KettuKit
import SwiftUI

/// New sub-session, pushed like New session: the session it goes under and the ones already under
/// it, then the composer. It runs on the parent's computer, in its project and on its branch, which
/// the tray names and which do not change; any of that computer's agents can take it. It is created
/// under the parent with the first message, which then opens it.
struct NewSubSessionPage: View {
  let host: HostModel
  let parentId: String
  @Environment(AppModel.self) private var app
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false
  @State private var prompt = ""
  @State private var agentId: String?
  @State private var values: [String: ConfigValue] = [:]
  @State private var draftProvider: SessionProviderArg? = nil
  @State private var starting = false
  @State private var failure: String?
  @State private var focused = false
  @State private var choosingModel = false
  @State private var keyboard = KeyboardInsetObserver()
  @State private var drafts: DraftAttachments?
  @State private var choosingPhotos = false
  @State private var takingPhoto = false
  @State private var choosingFiles = false

  private var details: SubSessionDetails { host.subSessionDetails }
  private var parent: SessionSummary? { host.summary(parentId) }
  private var agents: [AgentStatus] { host.agents.menuAgents }
  /// The agent picked, else the parent's, else the menu's first.
  private var agent: String? {
    if let agentId, agents.contains(where: { $0.id == agentId }) { return agentId }
    if let parent, agents.contains(where: { $0.id == parent.agentId }) { return parent.agentId }
    return agents.first?.id
  }
  private var options: [ConfigOption] {
    agent.map { host.startOptions(of: $0, picks: values, provider: effectiveProviderArg(for: $0)?.view) } ?? []
  }
  private var mode: ConfigOption? { options.first { $0.category == .mode } }
  private var connected: Bool { host.state.isConnected }

  var body: some View {
    let all = host.subSessionList(of: parentId)
    let under = all.filter { $0.origin != .subagent }
    let subagents = all.count - under.count
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if let parent {
          SectionTitle("Sub-session of").padding(.top, -10)
          parentRow(parent)
          Text(
            "Same computer, project and branch as its parent, with any agent on \(host.displayName). It is created when you send the first message."
          )
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.leading, 62)
          .padding(.trailing, 20)
          .padding(.top, 2)
        }
        if !under.isEmpty {
          SectionTitle(text: Text("Already under it"), count: under.count) {
            if subagents > 0 { Text("and ^[\(subagents) sub-agent](inflect: true)") }
          }
          ForEach(under) { summary in
            SubSessionRow(host: host, summary: summary, detail: details[summary.id], kind: kind(summary), result: false)
          }
        }
      }
      .padding(.bottom, 24)
    }
    // 底部使用自管键盘垫高底栏，采用滚动即收起键盘并在拖拽开始时兜底释放焦点。
    .scrollDismissesKeyboard(.immediately)
    .onScrollPhaseChange { oldPhase, phase in
      if oldPhase != .interacting && phase == .interacting {
        keyboard.dismissKeyboard()
      }
      if phase == .idle { keyboard.reconcileIfNeeded() }
    }
    .listGround()
    .safeAreaInset(edge: .bottom, spacing: 0) {
      KeyboardSafeBottomBar(observer: keyboard) {
        composer
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .background { KeyboardInsetAnchor(observer: keyboard).ignoresSafeArea() }
    .kettuNavigationTitle(Text("New sub-session"), subtitle: parent.map { Text("of \($0.shownTitle) (parent)") })
    .navigationBarTitleDisplayMode(.inline)
    .toolbarVisibility(.hidden, for: .tabBar)
    .alert(
      "Couldn't start the session", isPresented: Binding(get: { failure != nil }, set: { _ in failure = nil })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
    .attachmentPickers(drafts, photos: $choosingPhotos, camera: $takingPhoto, files: $choosingFiles)
    // 系统附件选择器关闭后立即对账键盘高度，避免输入框藏在输入法下方
    .onChange(of: choosingPhotos) { wasOpen, open in
      if wasOpen && !open { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: takingPhoto) { wasOpen, open in
      if wasOpen && !open { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: choosingFiles) { wasOpen, open in
      if wasOpen && !open { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onAppear {
      if drafts == nil { drafts = DraftAttachments(host: host) }
    }
    .task(id: SubSessionDetails.key(host, all)) { await details.refresh(host, all) }
  }

  // MARK: The parent and what is under it

  private func parentRow(_ parent: SessionSummary) -> some View {
    Row(
      title: Text(verbatim: parent.shownTitle),
      time: Text(verbatim: RelativeTime.clock(parent.updatedAt))
    ) {
      Bubble { parent.mark }
    } extra: {
      SessionFacts(host: host, summary: parent)
    }
    .accessibilityElement(children: .combine)
  }

  private func kind(_ summary: SessionSummary) -> [String] {
    host.subSessionKind(
      summary, detail: details[summary.id], parentEntries: host.session(parentId).thread?.entries, mode: false)
  }

  // MARK: The composer

  private var composer: some View {
    ComposerTray(dimmed: !connected) {
      VStack(alignment: .leading, spacing: 10) {
        if let drafts, !drafts.isEmpty {
          AttachmentTray(attachments: drafts).padding(.horizontal, 8)
        }
        PlainTextEditor(
          placeholder: "What should it do?", text: $prompt, lines: 2...6, isFocused: $focused, style: .callout,
          onPaste: { text in
            (text as NSString).length > 10_000 && (drafts?.attachPastedText(text) ?? false)
          },
          returnToSend: returnToSend, canSubmit: canStart, onSubmit: start
        )
        .padding(.horizontal, 8)
        controls
      }
    } row: {
      HostIcon(host.info, size: 14, relativeTo: .footnote)
        .overlay(alignment: .topTrailing) { ConnectionMark(signal: host.signal, size: 5).offset(x: 5, y: -3) }
        .padding(.trailing, 3)
      Text(host.displayName).lineLimit(1).truncationMode(.tail)
      Text(verbatim: "/").foregroundStyle(.quaternary).padding(.horizontal, 2)
      let isScratch = parent?.scratch == true
      if isScratch {
        DashedFolder(size: 15)
      } else {
        ProjectIconMark(
          icon: parent.flatMap { host.projectIcon($0.projectPath) },
          size: 15,
          fallback: .folder(),
          defaultIconTint: Palette.iconInk,
          dynamicType: false
        )
      }
      Text(isScratch ? String(localized: "No project") : (parent.map { host.projectName($0.projectPath) } ?? ""))
        .lineLimit(1).truncationMode(.tail)
      Spacer(minLength: 4).layoutPriority(-1)
      if let branch = parent?.branch {
        Image(icon: .branch)
        Text(verbatim: branch).lineLimit(1).truncationMode(.middle)
      }
    }
    .typing($focused)
    .keyboardAway(while: choosingModel, focused: $focused)
  }

  private var controls: some View {
    HStack(spacing: 6) {
      AttachMenu(
        attachments: drafts, commands: [], addCommand: { _ in }, choosePhotos: { choosingPhotos = true },
        takePhoto: { takingPhoto = true }, chooseFiles: { choosingFiles = true })
      if let mode {
        ModeButton(mode: mode) { ModeMenu.items(mode) { values[mode.id] = .string($0) } }
          .layoutPriority(1)
      }
      Spacer(minLength: 0)
      if let agent {
        let activeProv = effectiveProviderArg(for: agent)?.view
        let chip = ModelChipLabel(
          host: host, agentId: agent, options: options, provider: activeProv, online: connected,
          hideOfficialModel: activeProv == nil && host.isOfficialDisabled(for: agent))
        Button {
          choosingModel = true
        } label: {
          chip
        }
        .buttonStyle(ComposerChipStyle(open: choosingModel))
        .drawer(isPresented: $choosingModel) {
          AgentPanel(
            host: host, agentId: agent, options: options, activeProvider: activeProv,
            set: { values[$0] = $1 }, pickProvider: { pickProvider($0, for: agent) },
            choose: { picked, chosen, selection in
              agentId = picked
              values = chosen
              draftProvider = nil
              if let selection { pickProvider(selection, for: picked) }
            })
        }
        .layoutPriority(2)
        .accessibilityLabel(chip.words)
      }
      Button(action: start) {
        if starting {
          ProgressView().frame(width: 34, height: 34)
        } else {
          SendFace(face: canStart ? .send : .idle)
        }
      }
      .buttonStyle(.plain)
      .disabled(!canStart)
      .accessibilityLabel("Start sub-session")
    }
  }

  private func pickProvider(_ selection: ModelMenuProviderSelection, for agent: String) {
    if let provider = selection.provider {
      draftProvider = .provider(
        SessionProviderView(providerId: provider.id, model: selection.modelId, protocol: selection.protocol))
    } else if !host.isOfficialDisabled(for: agent) {
      draftProvider = .official
      if let option = options.first(where: { $0.category == .model }) {
        values[option.id] = .string(selection.modelId)
      }
    }
  }

  // MARK: Start

  private func effectiveProviderArg(for agent: String) -> SessionProviderArg? {
    if let draftProvider {
      if case .official = draftProvider, host.isOfficialDisabled(for: agent) {
        return host.defaultProviderView(for: agent).map(SessionProviderArg.provider)
      }
      return draftProvider
    }
    return host.defaultProviderView(for: agent).map(SessionProviderArg.provider)
  }

  private var canStart: Bool {
    let hasText = !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let attached = drafts.map { !$0.isEmpty } ?? false
    return !starting && connected && parent != nil && agent != nil && (hasText || attached)
      && (drafts?.isReady ?? true)
  }

  private func start() {
    guard let parent, let agent else { return }
    starting = true
    let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    let attachments = drafts
    let content: [UserContent] = (text.isEmpty ? [] : [.text(text)]) + (attachments?.content ?? [])
    let config = options
    let start = options.startValues(picks: values)
    let picked = SessionStart.Picks(options: values, provider: draftProvider)
    Task {
      defer { starting = false }
      do {
        let providerArg = effectiveProviderArg(for: agent)
        let summary = try await SendOnce.shared.startSession(
          SessionStart(
            agentId: agent, projectPath: parent.projectPath, prompt: content, options: start, parentId: parent.id,
            provider: providerArg, picks: picked),
          on: host.id, client: host.client)
        attachments?.sent()
        // The message shows at once, while the session's thread is read.
        host.session(summary.id).started(summary, config: config, prompt: content)
        app.openStarted(SessionRef(hostId: host.id, sessionId: summary.id))
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
