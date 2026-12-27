import KettuKit
import SwiftUI

/// A model in one line: where it comes from, when there is something to tell, and its name.
struct ModelTitle: Equatable {
  /// Nil for a model of the agent's own account.
  var origin: ModelOrigin?
  var name: String

  /// The whole of it, for places of plain text and for VoiceOver.
  var words: String { [origin?.words, name].compactMap(\.self).joined(separator: " \u{00B7} ") }
}

/// A model with the effort it ran at.
struct RanModel: Equatable {
  var title: ModelTitle
  var effort: String?

  /// The whole of it, for places of plain text and for VoiceOver.
  var words: String { [title.words, effort].compactMap(\.self).joined(separator: " ") }
}

/// The models an agent lists itself, with where each comes from.
struct ListedModels {
  let choices: [ConfigOption.Choice]
  let account: AgentAccount?
  let own: OwnModels
  let origins: [String: ModelOrigin]

  /// The last read of each agent's list: a running turn redraws what names a model on every batch,
  /// and an agent can list hundreds.
  fileprivate static var known: [String: ListedModels] = [:]
}

extension HostModel {
  func listedModels(of agentId: String, _ choices: [ConfigOption.Choice]? = nil) -> ListedModels {
    let choices =
      choices ?? agentOptions.first { $0.agentId == agentId }?.config.first { $0.category == .model && !$0.isBoolean }?
      .choices ?? []
    let account = agents.first { $0.id == agentId }?.account
    let key = "\(id)/\(agentId)"
    if let last = ListedModels.known[key], last.choices == choices, last.account == account { return last }
    let own = OwnModels(choices, account: account, official: String(localized: "Official"))
    let listed = ListedModels(
      choices: choices, account: account, own: own, origins: ModelOrigins.resolve(own.items))
    ListedModels.known[key] = listed
    return listed
  }

  /// The model a provider serves the agent.
  func modelTitle(_ view: SessionProviderView, agentId: String) -> ModelTitle {
    let record = provider(id: view.providerId)
    var providers = boundProviders(for: agentId).map(\.provider)
    if let record, !providers.contains(where: { $0.id == record.id }) { providers.append(record) }
    // Of the others only the name matters, for a label that tells namesakes apart.
    let items = providers.flatMap { provider in
      provider.originItems(
        provider.id == view.providerId
          ? provider.offeredModels(needed: [view.model]) : Array(provider.models.prefix(1)))
    }
    let id = AgentProviderRouting.encodeProviderModelChoice(providerId: view.providerId, modelId: view.model)
    return ModelTitle(
      origin: ModelOrigins.resolve(items)[id] ?? ModelOrigin(source: view.providerId),
      name: AgentProviderRouting.displayModelName(
        modelId: view.model, modelName: record?.models.first { $0.id == view.model }?.name))
  }

  /// A model by the value the computer keeps for it: one of a provider, or of `choices`, the
  /// agent's own unless given.
  func modelTitle(_ value: String, agentId: String, choices: [ConfigOption.Choice]? = nil) -> ModelTitle {
    if let served = AgentProviderRouting.decodeProviderModelChoice(value) {
      return modelTitle(SessionProviderView(providerId: served.providerId, model: served.modelId), agentId: agentId)
    }
    let listed = listedModels(of: agentId, choices)
    let own = listed.own
    guard let model = own.models.first(where: { $0.id == value }) else { return ModelTitle(name: value) }
    let named = own.viaGateway || own.several && !model.isDefault
    return ModelTitle(origin: named ? listed.origins[value] : nil, name: model.fullName)
  }

  /// A model a session is about to change to, its account named too.
  func switchTitle(_ selection: ModelMenuProviderSelection, agentId: String) -> ModelTitle {
    if let provider = selection.provider {
      return modelTitle(SessionProviderView(providerId: provider.id, model: selection.modelId), agentId: agentId)
    }
    let listed = listedModels(of: agentId)
    return ModelTitle(
      origin: listed.origins[selection.modelId] ?? ModelOrigin(source: String(localized: "Official")),
      name: listed.own.models.first { $0.id == selection.modelId }?.fullName ?? selection.modelName)
  }

  /// What options run: the model of the provider in use, else the one chosen in them.
  func modelTitle(_ options: [ConfigOption], provider: SessionProviderView?, agentId: String) -> ModelTitle? {
    if let provider { return modelTitle(provider, agentId: agentId) }
    guard let option = options.first(where: { $0.category == .model && !$0.isBoolean }), let value = option.stringValue,
      !value.isEmpty
    else { return nil }
    return modelTitle(value, agentId: agentId, choices: option.choices)
  }

  /// What names a session's models, from its thread here or as read for its sub-agents; nil until then.
  func modelMenus(of id: String) -> ModelMenus? {
    if let own = loadedThread(id)?.session, !own.config.isEmpty {
      return ModelMenus(config: own.config, provider: own.provider)
    }
    return subSessionDetails.menus[id]
  }

  /// What a sub-agent ran, by the models of the session it works for.
  func ranModel(_ info: SubagentInfo?, in menus: ModelMenus, agentId: String) -> RanModel? {
    ranModel(SubagentModel(info, in: menus.config) { serves($0, menus.provider) }, in: menus, agentId: agentId)
  }

  /// What a Swarm member runs, by the models of its Coordinator; nil until those are read, so an id
  /// does not turn into a name.
  func ranModel(swarm id: String?, coordinator: String) -> RanModel? {
    guard let menus = modelMenus(of: coordinator) else { return nil }
    let ran = SubagentModel(swarm: id, in: menus.config) { serves($0, menus.provider) }
    return ranModel(ran, in: menus, agentId: summary(coordinator)?.agentId ?? "")
  }

  private func serves(_ model: String, _ view: SessionProviderView?) -> Bool {
    view.flatMap { provider(id: $0.providerId) }?.models.contains { $0.id == model } ?? false
  }

  private func ranModel(_ ran: SubagentModel, in menus: ModelMenus, agentId: String) -> RanModel? {
    guard let id = ran.model else { return nil }
    let choice = ran.choice(in: menus.config)
    let served = [choice?.value, choice?.modelId, id].compactMap(\.self).first { serves($0, menus.provider) }
    let title =
      if let provider = menus.provider, let served {
        modelTitle(SessionProviderView(providerId: provider.providerId, model: served), agentId: agentId)
      } else if let choice {
        modelTitle(choice.value, agentId: agentId, choices: menus.config.first { $0.category == .model }?.choices)
      } else {
        ModelTitle(name: id)
      }
    return RanModel(title: title, effort: ran.effortName(in: menus.config))
  }

  /// A menu's rows for the agent's own models: under their sources when they have several, each with
  /// its upstream at the end.
  func modelItems(
    of agentId: String, on chosen: String?, disabled: Bool = false, pick: @escaping @MainActor (String) -> Void
  ) -> [PopItem] {
    let listed = listedModels(of: agentId)
    let origins = listed.origins
    let sources = listed.own.models.reduce(into: [String]()) { ids, model in
      if !ids.contains(model.item.sourceId) { ids.append(model.item.sourceId) }
    }
    return sources.flatMap { source -> [PopItem] in
      let models = listed.own.models.filter { $0.item.sourceId == source }
      let rows = models.map { model in
        let upstream = origins[model.id]?.upstream ?? ""
        return PopItem.row(
          model.fullName, value: upstream.isEmpty ? nil : upstream, on: model.id == chosen, disabled: disabled
        ) { pick(model.id) }
      }
      guard sources.count > 1, let first = models.first else { return rows }
      return [.head(origins[first.id]?.source ?? "")] + rows
    }
  }
}

/// A model and its effort in one line, "Magpie · opencode Opus 5.6 Xhigh": where it comes from is
/// quiet and gives way first. At the accessibility sizes nothing is cut.
struct ModelName: View {
  let model: ModelTitle
  var effort: String?
  var ink = Palette.ink2
  var quiet = Palette.ink3
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    if let origin = model.origin, typeSize.isAccessibilitySize {
      Text("\(Text(verbatim: origin.words).foregroundStyle(quiet)) \(name(whole: true))")
    } else {
      OriginLead(origin: model.origin, quiet: quiet, name: name)
    }
  }

  private func name(whole: Bool) -> Text {
    let name = Text(verbatim: model.name).fontWeight(.medium).foregroundStyle(ink)
    guard whole, let effort else { return name }
    return Text("\(name) \(Text(verbatim: effort).foregroundStyle(quiet))")
  }
}

/// Where a model comes from before its name, in one line. When room is short the source is cut
/// first and then left out, next goes the effort, then the upstream is cut; the name goes last.
struct OriginLead<Name: View>: View {
  let origin: ModelOrigin?
  let quiet: Color
  /// The name with its effort, or alone.
  @ViewBuilder let name: (_ whole: Bool) -> Name

  /// The least a cut word keeps, which is three or four letters.
  private static var least: CGFloat { 34 }

  var body: some View {
    if let origin, !origin.words.isEmpty {
      let nearest = origin.upstream.isEmpty ? origin.source : origin.upstream
      ViewThatFits(in: .horizontal) {
        line(whole: true) { Text(verbatim: origin.words) }
        line(whole: true) {
          HStack(spacing: 0) {
            cut(origin.source)
            if !origin.upstream.isEmpty { Text(verbatim: " \u{00B7} \(origin.upstream)").fixedSize() }
          }
        }
        if !origin.upstream.isEmpty { line(whole: true) { Text(verbatim: origin.upstream) } }
        line(whole: false) { Text(verbatim: nearest) }
        line(whole: false) { cut(nearest) }
        name(true)
      }
      .lineLimit(1)
    } else {
      name(true)
    }
  }

  private func cut(_ word: String) -> some View {
    Text(verbatim: word)
      .frame(minWidth: Self.least, idealWidth: Self.least, maxWidth: .infinity, alignment: .leading)
  }

  private func line<Lead: View>(whole: Bool, @ViewBuilder _ lead: () -> Lead) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      lead().foregroundStyle(quiet)
      name(whole).fixedSize()
    }
  }
}
