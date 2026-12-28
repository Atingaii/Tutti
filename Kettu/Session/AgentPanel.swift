import KettuKit
import SwiftUI

/// Who does the work, in one drawer: the roles and the computer's agents down the left, and beside
/// them the one looked at with its account, its models and how hard it thinks. Looking at another
/// agent changes nothing; picking one of its models does, and puts the drawer away. New session, a
/// session and a Bot's chat all open the same one.
struct AgentPanel: View {
  let host: HostModel
  /// The agent in use and the options it runs with.
  let agentId: String
  let options: [ConfigOption]
  /// A turn runs, so what only changes between turns is held.
  var running = false
  var activeProvider: SessionProviderView?
  /// The provider the session itself recorded; `activeProvider` when nil.
  var baseProvider: SessionProviderView?
  var hasTurns = false
  let set: (String, ConfigValue) -> Void
  /// Picks a model of the agent in use from a provider or its own account; nil where only the
  /// agent's own models can be picked.
  var pickProvider: ((ModelMenuProviderSelection) -> Void)?
  /// Takes another agent with the values chosen for it here, and its model's provider.
  var choose: ((String, [String: ConfigValue], ModelMenuProviderSelection?) -> Void)?
  /// What picking another agent does, where it is more than starting with it.
  var takeoverNote: Text?
  /// Opens on another agent, for when the one in use cannot go on.
  var startsOnOthers = false
  /// Roles to start as; none where a session is not being started.
  var roles: [KettuRole] = []
  var activeRole: String?
  var pickRole: ((KettuRole) -> Void)?
  /// Opens a page of the computer's settings; over the page in front when nil.
  var openPage: ((HostPage) -> Void)?

  @State private var place: Place?
  @State private var showsMore = false
  @State private var wideEffort = false
  @State private var query = ""
  /// What the foot says about what was last touched.
  @State private var hint: String?
  /// What was chosen for agents only looked at, by agent.
  @State private var picks: [String: [String: ConfigValue]] = [:]
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  @ScaledMetric(relativeTo: .callout) private var height: CGFloat = 494
  @AppStorage(PlanLimitDisplayMode.storageKey) private var limitMode = PlanLimitDisplayMode.used

  private enum Place: Hashable {
    case roles
    case agent(String)
  }

  private var agents: [AgentStatus] { host.agents.menuAgents.filter { $0.disabled != true } }

  private var viewed: Place {
    if let place { return place }
    if startsOnOthers, let other = agents.first(where: { $0.id != agentId && !host.requiresOfficialSignIn($0) }) {
      return .agent(other.id)
    }
    return .agent(agentId)
  }

  private func sources(_ id: String) -> ModelSources {
    guard id != agentId else {
      return ModelSources(
        agentId: id, host: host, options: options, running: running, activeProvider: activeProvider,
        baseProvider: baseProvider, hasTurns: hasTurns, picksProviders: pickProvider != nil)
    }
    let provider = pickProvider == nil ? nil : host.defaultProviderView(for: id)
    let own = host.startOptions(of: id, picks: picks[id] ?? [:], provider: provider)
    return ModelSources(
      agentId: id, host: host, options: own.filter { $0.category != .mode },
      activeProvider: provider,
      picksProviders: pickProvider != nil)
  }

  var body: some View {
    HStack(spacing: 0) {
      rail
      Rectangle().fill(Palette.line).frame(width: 0.5).ignoresSafeArea(edges: .bottom)
      VStack(spacing: 0) {
        switch viewed {
        case .roles: rolesList
        case .agent(let id): page(id)
        }
      }
      .padding(.top, 15)
      .frame(maxWidth: .infinity)
    }
    .drawerHeight(.half(height), fill: Palette.panel)
    .sensoryFeedback(.selection, trigger: place)
    .task { await host.refreshAgentOptions() }
  }

  // MARK: The rail

  private var rail: some View {
    VStack(spacing: 0) {
      ScrollViewReader { reader in
        ScrollView {
          VStack(spacing: 3) {
            if pickRole != nil {
              slot(.roles, label: String(localized: "Templates")) {
                Image(icon: .userStar).font(Typography.icon(20)).foregroundStyle(Palette.ink2)
              }
              Rectangle().fill(Palette.line).frame(width: 26, height: 0.5).padding(.vertical, 3)
            }
            ForEach(agents) { item in
              slot(.agent(item.id), label: host.agentName(item.id)) { mark(item) }.id(item.id)
            }
          }
          .padding(.top, 16)
          .padding(.bottom, 10)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { reader.scrollTo(agentId) }
      }
      Button {
        open(.agents)
      } label: {
        Image(icon: .settings).font(Typography.icon(20)).foregroundStyle(Palette.ink2)
          .frame(width: 54, height: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Agent settings")
    }
    .frame(width: 54)
  }

  private func slot<Mark: View>(_ to: Place, label: String, @ViewBuilder mark: () -> Mark) -> some View {
    let using = to == .agent(agentId)
    return Button {
      withAnimation(.snappy(duration: 0.24)) {
        place = to
        showsMore = false
        wideEffort = false
        query = ""
        hint = nil
      }
    } label: {
      RailSlot(looked: viewed == to, using: using, mark: mark)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(verbatim: label))
    .accessibilityValue(using ? Text("In use") : Text(verbatim: ""))
    .accessibilityAddTraits(viewed == to ? .isSelected : [])
  }

  /// The agent's mark, with its account's color where several share the mark, and an orange dot
  /// while it cannot start.
  private func mark(_ item: AgentStatus) -> some View {
    let harness = AgentMark.harness(item.id)
    let shared = agents.count { AgentMark.harness($0.id) == harness } > 1
    let warns =
      host.requiresOfficialSignIn(item)
      || (host.isOfficialDisabled(for: item.id) && !host.hasUsableBoundProvider(for: item.id))
    return AgentMark(item.id, size: 21)
      .railDot(shared ? item.color.map(AgentDot.color) : nil, at: .bottomTrailing, x: 3, y: 2)
      .railDot(warns ? Palette.attDot : nil, at: .topTrailing, x: 4, y: -3)
  }

  // MARK: An agent

  @ViewBuilder private func page(_ id: String) -> some View {
    let sources = sources(id)
    let all = sources.all
    let item = agents.first { $0.id == id }
    let signedOut = item.map(host.requiresOfficialSignIn) ?? false
    let short = sources.short(all)
    let total = all.reduce(0) { $0 + $1.entries.count }
    if showsMore {
      more(id, sources: sources, all: all, total: total, short: short)
    } else {
      head(id, item: item, columns: !signedOut && short.contains { $0.rating != nil })
      if signedOut {
        notice(id, title: Text("\(host.agentName(id)) isn’t signed in"), line: Text("Sign in to list its models here."))
        {
          Button("Sign in") { open(.agent(id)) }
        }
      } else if sources.officialDisabled, all.isEmpty {
        notice(
          id, title: Text("No model sources enabled"),
          line: Text("Turn its account on again, or give it a provider.")
        ) {
          Button("Agent settings") { open(.agent(id)) }
        }
      } else if all.isEmpty, id != agentId {
        notice(id, title: Text(verbatim: host.agentName(id)), line: Text("Its models show here once it has run.")) {
          Button("Use \(host.agentName(id))") {
            choose?(id, picks[id] ?? [:], nil)
            putAway()
          }
          .disabled(running || choose == nil)
        }
      } else if all.isEmpty, sources.effort == nil, sources.options.switches.isEmpty {
        notice(id, title: Text(verbatim: host.agentName(id)), line: Text("It picks its own model.")) { EmptyView() }
      } else {
        card(id, sources: sources, short: short, more: total - short.count)
      }
    }
    foot(footWords(id, item: item, signedOut: signedOut, held: heldReason(short)))
  }

  private func head(_ id: String, item: AgentStatus?, columns: Bool) -> some View {
    let name = host.agentName(id)
    let provider = id == agentId ? activeProvider.flatMap { host.modelTitle($0, agentId: id).origin?.source } : nil
    let plan = provider ?? item?.account?.planTier
    let who = provider == nil ? item?.account?.email ?? item?.account?.label : nil
    let tag = item.flatMap { AgentStatus.tag($0, host: host, displayMode: limitMode) }
    return HStack(alignment: .bottom, spacing: 0) {
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          if let color = item?.color { Circle().fill(AgentDot.color(color)).frame(width: 7, height: 7) }
          Text(verbatim: name).fontWeight(.semibold).foregroundStyle(Palette.ink)
          if let plan, !plan.isEmpty { Text(verbatim: "· \(plan)").foregroundStyle(Palette.ink3) }
          if let tag {
            Text(tag.text).font(Typography.scaled(12, .medium, relativeTo: .caption))
              .foregroundStyle(tag.bad ? Palette.danger : Palette.att)
          } else if id != agentId, let item, let near = limit(item) {
            Text(verbatim: "\(near.limit.label) \(near.formattedPercent(in: limitMode))")
              .font(Typography.scaled(12, .medium, relativeTo: .caption)).foregroundStyle(Palette.ink3)
          }
        }
        .font(Typography.scaled(15, relativeTo: .subheadline))
        if let who, !who.isEmpty {
          Text(verbatim: who).font(Typography.scaled(12, relativeTo: .caption)).foregroundStyle(Palette.ink3)
        }
      }
      .lineLimit(1)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 4)
      if columns { self.columns }
    }
    .frame(minHeight: 40, alignment: who?.isEmpty == false ? .bottom : .center)
    .padding(.horizontal, 13)
    .padding(.bottom, 4)
  }

  private var columns: some View {
    HStack(spacing: 0) {
      Text("Speed").frame(width: Pips.pitch)
      Text("Quality").frame(width: Pips.pitch)
      Text("Cost").frame(width: Pips.pitch)
    }
    .font(.system(size: 10))
    .foregroundStyle(Palette.ink3)
    .lineLimit(1)
    .minimumScaleFactor(0.8)
    .padding(.trailing, -4)
    .accessibilityHidden(true)
  }

  private func card(_ id: String, sources: ModelSources, short: [ModelSources.Entry], more: Int) -> some View {
    GeometryReader { proxy in
      ScrollView {
        VStack(spacing: 0) {
          ForEach(short) { row($0, of: id, sources: sources) }
          if more > 0 {
            Button {
              withAnimation(.snappy(duration: 0.26)) { showsMore = true }
            } label: {
              HStack(spacing: 6) {
                Text("More models").foregroundStyle(Palette.ink2)
                Spacer()
                Text(more, format: .number).monospacedDigit().foregroundStyle(Palette.ink3)
                Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
              }
              .font(Typography.scaled(15, relativeTo: .subheadline))
              .padding(.horizontal, 13)
              .frame(minHeight: 41)
              .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
          }
          Spacer(minLength: 0)
          settings(id, sources: sources)
        }
        .frame(minHeight: proxy.size.height)
      }
      .scrollBounceBehavior(.basedOnSize)
      .scrollIndicators(.hidden)
    }
  }

  /// `underHeading` in More models, where the heading names the source.
  private func row(
    _ entry: ModelSources.Entry, of id: String, sources: ModelSources, underHeading: Bool = false
  ) -> some View {
    let chosen = id == agentId && entry.id == sources.chosenId
    let held = entry.disabled || (id != agentId && (running || choose == nil))
    return Button {
      pick(entry, of: id, sources: sources)
    } label: {
      HStack(spacing: 0) {
        AgentMark(entry.mark, size: 17).padding(.trailing, 8)
        VStack(alignment: .leading, spacing: 0) {
          HStack(spacing: 6) {
            Text(verbatim: underHeading ? entry.wholeTitle : entry.title).font(
              Typography.scaled(16, .medium, relativeTo: .callout)
            )
            .foregroundStyle(Palette.ink)
            if chosen { Image(icon: .check).font(Typography.icon(14, .bold)).foregroundStyle(Palette.control) }
          }
          if !underHeading, let line = entry.line {
            Text(verbatim: line).font(Typography.scaled(12, relativeTo: .caption)).foregroundStyle(Palette.ink3)
              .allowsTightening(true)
              .minimumScaleFactor(0.85)
          }
        }
        .lineLimit(1)
        Spacer(minLength: 4)
        if underHeading {
          ends(entry)
        } else if let rating = entry.rating {
          Pips(rating: rating, lit: chosen)
        }
      }
      .padding(.horizontal, 13)
      .frame(minHeight: underHeading || entry.line == nil ? 44 : 46)
      .opacity(held ? 0.45 : 1)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .disabled(held)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: entry.words))
    .accessibilityValue(
      underHeading
        ? Text(verbatim: "")
        : entry.rating.map { Text("Speed \($0.speed) of 5, quality \($0.quality) of 5, cost \($0.cost) of 5") }
          ?? Text(verbatim: "")
    )
    .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
  }

  /// The upstream at a row's end, and why the model cannot be used.
  @ViewBuilder private func ends(_ entry: ModelSources.Entry) -> some View {
    let upstream = entry.upstream.map { Text(verbatim: $0).foregroundStyle(Palette.ink3) }
    let reason = entry.reason.map { Text(verbatim: $0).foregroundStyle(Palette.warning) }
    Group {
      if let upstream, let reason {
        Text("\(upstream)\(Text(verbatim: " \u{00B7} ").foregroundStyle(Palette.ink3))\(reason)")
      } else if let words = upstream ?? reason {
        words
      }
    }
    .font(Typography.scaled(12, relativeTo: .caption))
    .lineLimit(1)
    .truncationMode(.middle)
    .padding(.leading, 6)
  }

  private func pick(_ entry: ModelSources.Entry, of id: String, sources: ModelSources) {
    let selection = ModelMenuProviderSelection(
      provider: entry.provider, protocol: entry.protocol, modelId: entry.officialChoice?.value ?? entry.rawModelId,
      modelName: entry.title)
    if id == agentId {
      if let pickProvider, AgentProviderRouting.supportsModelProviders(id) {
        pickProvider(selection)
      } else if let choice = entry.officialChoice, let option = sources.modelOption {
        set(option.id, .string(choice.value))
      }
    } else {
      var values = picks[id] ?? [:]
      if let choice = entry.officialChoice, let option = sources.modelOption {
        values[option.id] = .string(choice.value)
      }
      choose?(id, values, entry.provider == nil ? nil : selection)
    }
    putAway()
  }

  // MARK: How it runs

  @ViewBuilder private func settings(_ id: String, sources: ModelSources) -> some View {
    let effort = sources.effort
    let dial = effort?.effortDial
    let selects = sources.ownControls ? sources.options.modelConfigSelects : []
    let switches = sources.ownControls ? sources.options.switches : []
    if dial?.stops.isEmpty == false || !selects.isEmpty || !switches.isEmpty {
      VStack(spacing: 0) {
        if let effort, let dial, !dial.stops.isEmpty { effortRow(effort, dial: dial, of: id) }
        ForEach(selects) { selectRow($0, of: id) }
        ForEach(switches) { switchRow($0, of: id) }
      }
      .padding(.vertical, 1.5)
      .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    }
  }

  private func held(_ option: ConfigOption, of id: String) -> Bool {
    running && (option.idleOnly == true || id != agentId)
  }

  private func change(_ option: ConfigOption, _ value: ConfigValue, of id: String) {
    if id == agentId { set(option.id, value) } else { picks[id, default: [:]][option.id] = value }
  }

  @ViewBuilder private func effortRow(_ option: ConfigOption, dial: EffortDial, of id: String) -> some View {
    let held = held(option, of: id)
    let name = dial.stops.first { $0.value == dial.shown }?.name ?? ""
    if wideEffort {
      Segmented(
        selection: Binding(
          get: { dial.shown ?? "" },
          set: { value in
            hint = String(localized: "Higher thinks longer, uses more of your plan")
            if value != option.stringValue { change(option, .string(value), of: id) }
            Task {
              try? await Task.sleep(for: .seconds(0.24))
              withAnimation(.snappy(duration: 0.26)) { wideEffort = false }
            }
          }),
        options: dial.stops.map(\.value), small: true
      ) { value in
        Text(verbatim: dial.stops.first { $0.value == value }?.name ?? value)
      }
      .accessibilityLabel(Text(verbatim: option.name))
      .padding(.horizontal, 12)
      .frame(minHeight: 41)
    } else {
      Button {
        guard !held else {
          hint = String(localized: "Changes between turns")
          return
        }
        withAnimation(.snappy(duration: 0.26)) { wideEffort = true }
      } label: {
        line(.bulb, Text(verbatim: option.name)) {
          valuePill(name, icon: .chevronLeft).opacity(held ? 0.45 : 1)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(verbatim: "\(option.name), \(name)"))
      .accessibilityHint(Text("Shows the levels"))
    }
  }

  private func valuePill(_ name: String, icon: ImageResource) -> some View {
    HStack(spacing: 6) {
      Image(icon: icon).font(Typography.icon(11)).foregroundStyle(Palette.ink3)
      Text(verbatim: name).font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
    }
    .padding(.leading, 9)
    .padding(.trailing, 11)
    .frame(minHeight: 30)
    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    .frame(minHeight: 41)
    .contentShape(Rectangle())
  }

  /// A choice of the agent's own beside effort, such as how fast it is served.
  private func selectRow(_ option: ConfigOption, of id: String) -> some View {
    let held = held(option, of: id)
    return line(.sliders, Text(verbatim: option.name)) {
      PopButton {
        (option.choices ?? []).map { choice in
          .row(choice.name, on: choice.value == option.stringValue) {
            hint = choice.description ?? option.description
            change(option, .string(choice.value), of: id)
          }
        }
      } label: {
        valuePill(option.activeChoice?.name ?? option.stringValue ?? "", icon: .unfoldMore)
      }
      .buttonStyle(.plain)
      .disabled(held)
      .opacity(held ? 0.45 : 1)
    }
  }

  private func switchRow(_ option: ConfigOption, of id: String) -> some View {
    let held = held(option, of: id)
    let ultra = ComposerOptions.ultracode([option]) != nil
    let on = option.isBooleanOn
    let name = Text(verbatim: option.name)
    return line(ultra ? .workflow : option.isFast ? .bolt : .sliders, name, shimmers: ultra && on) {
      Toggle(
        isOn: Binding(
          get: { on },
          set: {
            hint = option.description
            change(option, .bool($0), of: id)
          })
      ) { name }
      .labelsHidden()
      .toggleStyle(.soft)
      .controlSize(.small)
      .disabled(held)
    }
    // A held switch still says why.
    .onTapGesture { if held { hint = String(localized: "Changes between turns") } }
  }

  private func line<End: View>(
    _ icon: ImageResource, _ name: Text, shimmers: Bool = false, @ViewBuilder end: () -> End
  ) -> some View {
    HStack(spacing: 9) {
      Image(icon: icon).font(Typography.icon(17)).foregroundStyle(Palette.ink2).frame(width: 18)
        .accessibilityHidden(true)
      Group {
        if shimmers { ShimmerText(text: name) } else { name.foregroundStyle(Palette.ink) }
      }
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .lineLimit(1)
      Spacer(minLength: 0)
      end()
    }
    .padding(.horizontal, 13)
    .frame(minHeight: 41)
  }

  // MARK: More models

  @ViewBuilder private func more(
    _ id: String, sources: ModelSources, all: [ModelSources.Source], total: Int, short: [ModelSources.Entry]
  ) -> some View {
    let groups = groups(all, without: Set(short.map(\.id)))
    let count = groups.reduce(0) { $0 + $1.entries.count }
    HStack(alignment: .center, spacing: 0) {
      Button {
        withAnimation(.snappy(duration: 0.26)) {
          showsMore = false
          query = ""
        }
      } label: {
        HStack(spacing: 6) {
          Image(icon: .chevronLeft).font(Typography.icon(15))
          Text("More models").fontWeight(.semibold)
          Text(count, format: .number).monospacedDigit().foregroundStyle(Palette.ink3)
        }
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint(Text("Back"))
      Spacer(minLength: 0)
    }
    .padding(.leading, 11)
    .padding(.trailing, 13)
    if total > 14 {
      SearchField(prompt: Text("Search models"), text: $query).padding(.horizontal, 12).padding(.bottom, 4)
    }
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        if groups.isEmpty {
          Text("No models match").font(Typography.facts).foregroundStyle(Palette.ink3)
            .frame(maxWidth: .infinity).padding(.vertical, 24)
        }
        ForEach(groups) { group in
          if all.count > 1 {
            HStack(spacing: 8) {
              Text(verbatim: group.title)
              Spacer(minLength: 8)
              if let detail = group.detail {
                Text(verbatim: detail).foregroundStyle(group.warn ? Palette.warning : Palette.ink3)
              }
            }
            .font(Typography.scaled(12, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .padding(.horizontal, 13)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
          }
          ForEach(group.entries) { row($0, of: id, sources: sources, underHeading: true) }
        }
      }
    }
    .scrollIndicators(.hidden)
  }

  /// What the short list leaves out, or what the search finds, under each source.
  private func groups(_ all: [ModelSources.Source], without short: Set<String>) -> [ModelSources.Source] {
    let wanted = query.trimmingCharacters(in: .whitespaces)
    return all.compactMap { source -> ModelSources.Source? in
      let entries = source.entries.filter { entry in
        wanted.isEmpty ? !short.contains(entry.id) : entry.searchText.localizedCaseInsensitiveContains(wanted)
      }
      guard !entries.isEmpty else { return nil }
      return .init(id: source.id, title: source.title, detail: source.detail, warn: source.warn, entries: entries)
    }
  }

  // MARK: Nothing to pick

  private func notice<Action: View>(
    _ id: String, title: Text, line: Text, @ViewBuilder action: () -> Action
  ) -> some View {
    VStack(spacing: 0) {
      AgentMark(id, size: 34).padding(.bottom, 12)
      title.font(Typography.scaled(15, .semibold, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
      line.font(Typography.facts).foregroundStyle(Palette.ink3).padding(.top, 3)
      action()
        .buttonStyle(.primary(.regular, pill: true))
        .padding(.top, 16)
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, 20)
    .padding(.bottom, 20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // MARK: Roles

  @ViewBuilder private var rolesList: some View {
    HStack(spacing: 6) {
      Text("Role templates").fontWeight(.semibold).foregroundStyle(Palette.ink)
      Text(roles.count, format: .number).foregroundStyle(Palette.ink3)
      Spacer(minLength: 0)
      Button("Manage templates…") { open(.roles) }
        .buttonStyle(.plain)
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.control)
        .frame(minHeight: 40)
        .contentShape(Rectangle())
    }
    .font(Typography.scaled(15, relativeTo: .subheadline))
    .frame(minHeight: 40)
    .padding(.horizontal, 13)
    .padding(.bottom, 4)
    if roles.isEmpty {
      VStack(spacing: 3) {
        Text("No templates yet").font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
        Text("Templates saved on \(host.displayName) appear here.").font(Typography.facts)
          .foregroundStyle(Palette.ink3).multilineTextAlignment(.center)
      }
      .padding(20)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      ScrollView {
        VStack(spacing: 0) { ForEach(roles) { roleRow($0) } }
      }
      .scrollBounceBehavior(.basedOnSize)
    }
    foot(Text("Choose a template for this session"))
  }

  private func roleRow(_ role: KettuRole) -> some View {
    let current = role.ref == activeRole
    return Button {
      pickRole?(role)
      putAway()
    } label: {
      HStack(spacing: 10) {
        Image(icon: .user).font(Typography.icon(18)).foregroundStyle(Palette.ink2).frame(width: 19)
        VStack(alignment: .leading, spacing: 0) {
          Text(verbatim: role.title).font(Typography.scaled(16, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Group {
            if let line = suggestion(role) { Text(verbatim: line) } else { Text("Follows the session’s model") }
          }
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
        }
        .lineLimit(1)
        Spacer(minLength: 8)
        Group {
          switch role.origin {
          case .plugin(_, _, let title): Text(verbatim: title)
          case .user: Text("Custom")
          }
        }
        .font(Typography.scaled(12, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
        if current { Image(icon: .check).font(Typography.icon(14, .bold)).foregroundStyle(Palette.control) }
      }
      .padding(.horizontal, 13)
      .frame(minHeight: 46)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .accessibilityAddTraits(current ? .isSelected : [])
  }

  /// "Claude Code · Opus · High": the agent, model and effort a role suggests.
  private func suggestion(_ role: KettuRole) -> String? {
    let agent = role.suggests.agent.map { id in
      host.agents.contains { $0.id == id } ? host.agentName(id) : host.harnessName(id)
    }
    let model = role.suggests.model.map { id in
      role.suggests.agent.map { host.modelTitle(id, agentId: $0).words } ?? id
    }
    let line = [agent, model, role.suggests.effort?.capitalized].compactMap(\.self).joined(
      separator: " · ")
    return line.isEmpty ? nil : line
  }

  // MARK: The foot

  private func foot(_ text: Text) -> some View {
    text
      .font(Typography.facts)
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      .minimumScaleFactor(0.85)
      .padding(.horizontal, 13)
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
      .contentTransition(.opacity)
      .animation(.easeOut(duration: 0.2), value: hint)
  }

  /// Why models in `short` cannot be picked; a stopped provider wins over a running turn because
  /// waiting does not bring it back.
  private func heldReason(_ short: [ModelSources.Entry]) -> String? {
    let blocked = short.filter(\.disabled)
    if let note = blocked.first(where: { $0.provider != nil })?.note, !note.isEmpty { return note }
    guard !blocked.isEmpty else { return nil }
    return running ? String(localized: "Changes between turns") : blocked.first?.note
  }

  private func footWords(_ id: String, item: AgentStatus?, signedOut: Bool, held: String?) -> Text {
    let name = host.agentName(id)
    if signedOut { return Text("Sign in to use \(name)") }
    if id != agentId {
      return running
        ? Text("Switch between turns") : takeoverNote ?? Text("Pick a model to start with \(name)")
    }
    if let hint { return Text(verbatim: hint) }
    if let held { return Text(verbatim: held) }
    if activeProvider == nil, let item, let near = limit(item) {
      let resets = near.limit.resetsAt.map(UsageFormat.resetShort)
      if near.reached {
        return resets.map { Text("\(near.limit.label) limit used up, resets \($0)") }
          ?? Text("\(near.limit.label) limit used up")
      }
      let share = near.shownPercent(in: limitMode)
      let words =
        limitMode == .used
        ? Text("\(near.limit.label) limit \(share)% used") : Text("\(near.limit.label) limit \(share)% left")
      return resets.map { Text("\(words), resets \($0)") } ?? words
    }
    return Text("Agents on \(host.displayName)")
  }

  private func limit(_ item: AgentStatus) -> CardWindow? {
    host.planLimits(of: item).tightest(now: Date.now.timeIntervalSince1970 * 1000)
  }

  private func open(_ page: HostPage) {
    putAway()
    if let openPage { openPage(page) } else { app.open(.manage(host.id, page)) }
  }
}

/// A model's speed, quality and cost, five small bars each.
private struct Pips: View {
  static let pitch: CGFloat = 37.5
  let rating: ModelRating
  let lit: Bool

  var body: some View {
    HStack(spacing: 8) {
      pips(rating.speed)
      pips(rating.quality)
      pips(rating.cost)
    }
    .accessibilityHidden(true)
  }

  private func pips(_ level: Int) -> some View {
    HStack(spacing: 1.5) {
      ForEach(0..<5, id: \.self) { step in
        RoundedRectangle(cornerRadius: 1)
          .fill(step < level ? (lit ? Palette.control : Color.primary.opacity(0.27)) : Color.primary.opacity(0.08))
          .frame(width: 4.7, height: 4)
      }
    }
  }
}
