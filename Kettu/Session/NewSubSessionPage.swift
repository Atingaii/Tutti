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
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false
  @State private var prompt = ""
  @State private var agentId: String?
  @State private var values: [String: ConfigValue] = [:]
  @State private var draftProvider: SessionProviderArg? = nil
  @State private var starting = false
  @State private var failure: String?
  @State private var focused = false
  /// The mode or model menu open right at its button.
  @State private var card: ComposerCard?
  @State private var area: CGRect = .zero
  @State private var controlTop: CGFloat = 0
  @State private var safeTop: CGFloat?
  @State private var keyboard = KeyboardInsetObserver()
  @State private var drafts: DraftAttachments?
  @State private var choosingPhotos = false
  @State private var takingPhoto = false
  @State private var choosingFiles = false
  @State private var details = SubSessionDetails()

  private var parent: SessionSummary? { host.summary(parentId) }
  private var agents: [AgentStatus] { host.agents.menuAgents }
  /// The agent picked, else the parent's, else the menu's first.
  private var agent: String? {
    if let agentId, agents.contains(where: { $0.id == agentId }) { return agentId }
    if let parent, agents.contains(where: { $0.id == parent.agentId }) { return parent.agentId }
    return agents.first?.id
  }
  private var options: [ConfigOption] {
    host.agentOptions.first { $0.agentId == agent }?.startConfig(picks: values) ?? []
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
    .measureMenuSafeTop($safeTop)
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
    .onChange(of: agent) {
      values = [:]
      draftProvider = nil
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

  private func kind(_ summary: SessionSummary) -> Text? {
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
          returnToSend: returnToSend, canSubmit: canStart, onSubmit: start
        )
        .padding(.horizontal, 8)
        controls
          .onGeometryChange(for: CGFloat?.self) {
            let frame = $0.frame(in: .named(ComposerCard.space))
            return GeometrySafety.isValidRect(frame) ? frame.minY : nil
          } action: { top in
            guard let top, GeometrySafety.valueChangedMeaningfully(from: controlTop, to: top) else { return }
            controlTop = top
          }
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
    .coordinateSpace(.named(ComposerCard.space))
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: { frame in
      if GeometrySafety.rectChangedMeaningfully(from: area, to: frame) {
        area = frame
      }
    }
    .overlay(alignment: .bottom) { cardLayer }
    .keyboardAway(while: card == .model, focused: $focused)
  }

  private var controls: some View {
    HStack(spacing: 6) {
      AttachMenu(
        attachments: drafts, commands: [], addCommand: { _ in }, choosePhotos: { choosingPhotos = true },
        takePhoto: { takingPhoto = true }, chooseFiles: { choosingFiles = true })
      if let mode {
        Button {
          toggle(.mode)
        } label: {
          ViewThatFits(in: .horizontal) {
            ModeChipLabel(mode: mode)
            ModeChipLabel(mode: mode, compact: true)
          }
        }
        .buttonStyle(ComposerChipStyle(filled: true, open: card == .mode))
        .layoutPriority(1)
        .accessibilityLabel(Text("Mode, \(mode.valueName)"))
      }
      Spacer(minLength: 0)
      if let agent {
        let activeProv = effectiveProviderArg(for: agent)?.view
        let provName = activeProv.map { host.provider(id: $0.providerId)?.name ?? $0.providerId }
        let provModel = activeProv.map { view in
          AgentProviderRouting.displayModelName(
            modelId: view.model,
            modelName: host.provider(id: view.providerId)?.models.first { $0.id == view.model }?.name
          )
        }
        let hideOfficial = activeProv == nil && host.isOfficialDisabled(for: agent)
        Button {
          toggle(.model)
        } label: {
          ModelChipLabel(
            agentId: agent,
            options: options,
            fallback: host.agentName(agent),
            online: connected,
            providerName: provName,
            modelOverride: provModel,
            hideOfficialModel: hideOfficial
          )
        }
        .buttonStyle(ComposerChipStyle(open: card == .model))
        .layoutPriority(2)
        .accessibilityLabel(
          ComposerOptions.modelLabel(
            options,
            fallback: host.agentName(agent),
            providerName: provName,
            modelOverride: provModel,
            hideOfficialModel: hideOfficial
          ))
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

  private func toggle(_ next: ComposerCard) {
    withAnimation(cardAnimation(opening: card != next)) { card = card == next ? nil : next }
  }

  private func closeCard() {
    withAnimation(cardAnimation(opening: false)) { card = nil }
  }

  private func cardAnimation(opening: Bool) -> Animation {
    if reduceMotion { return .easeOut(duration: 0.15) }
    return opening ? .spring(response: 0.3, dampingFraction: 0.82) : .easeOut(duration: 0.15)
  }

  /// The open menu over the page, right above its button, over a layer that closes it on a tap.
  private var cardLayer: some View {
    let bounds = GeometrySafety.overlayVerticalBounds(area: area, controlTop: controlTop)
    let above = bounds.above
    let bottom = bounds.bottom
    let room = FloatingMenuLayout.maxHeightAbove(
      anchorY: bounds.anchorY,
      containerTop: safeTop
    )
    return ZStack(alignment: card == .mode ? .bottomLeading : .bottomTrailing) {
      if card == .model {
        ModelMenuScrim()
          .frame(height: above)
          .frame(maxHeight: .infinity, alignment: .top)
          .transition(.opacity)
      }
      if card != nil {
        Color.clear
          .contentShape(Rectangle())
          .onTapGesture(perform: closeCard)
          .accessibilityHidden(true)
      }
      if card == .model, let agent {
        let activeProv = effectiveProviderArg(for: agent)?.view
        ModelMenu(
          agentId: agent,
          host: host,
          options: options,
          running: false,
          set: { values[$0] = $1 },
          activeProvider: activeProv,
          baseProvider: activeProv,
          hasTurns: false,
          onPickProvider: { selection in
            if let provider = selection.provider {
              draftProvider = .provider(
                SessionProviderView(
                  providerId: provider.id, model: selection.modelId, protocol: selection.protocol))
            } else if !host.isOfficialDisabled(for: agent) {
              draftProvider = .official
              if let modelOpt = options.first(where: { $0.category == .model }) {
                values[modelOpt.id] = .string(selection.modelId)
              }
            }
          },
          switchTo: { picked in
            agentId = picked
            draftProvider = nil
            closeCard()
          },
          agentTitle: "Agent",
          agentNote: nil,
          close: closeCard,
          maxHeight: room
        )
        .frame(maxWidth: ModelMenuScrim.cardWidth)
        .padding(.horizontal, 12)
        .padding(.bottom, bottom)
        .transition(cardTransition(anchor: .bottomTrailing))
      } else if card == .mode, let mode {
        ModeMenu(option: mode, maxHeight: room) { value in
          values[mode.id] = .string(value)
          closeCard()
        }
        .padding(.leading, 44)
        .padding(.trailing, 12)
        .padding(.bottom, bottom)
        .transition(cardTransition(anchor: .bottomLeading))
      }
    }
    .frame(height: bounds.totalHeight, alignment: .bottom)
    .frame(maxWidth: .infinity)
  }

  private func cardTransition(anchor: UnitPoint) -> AnyTransition {
    reduceMotion ? .opacity : .scale(scale: 0.9, anchor: anchor).combined(with: .opacity)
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
    Task {
      defer { starting = false }
      do {
        let providerArg = effectiveProviderArg(for: agent)
        let summary = try await host.client.createSession(
          agentId: agent, projectPath: parent.projectPath, options: start, prompt: content, parentId: parent.id,
          provider: providerArg)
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
