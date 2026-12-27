import KettuKit
import SwiftUI
import UIKit

/// Share to Kettu: what was shared, a note, and where it goes: a Bot, a new session in a project,
/// or a recent session. Offline computers are left out and named at the end.
struct ShareView: View {
  @Bindable var model: ShareModel
  let close: (_ saved: Bool) -> Void
  @State private var showsAll = false

  /// How many projects show before the rest are asked for.
  private static let shownPlaces = 3

  var body: some View {
    VStack(spacing: 0) {
      header
      if model.choices.hosts.isEmpty {
        ContentUnavailableView {
          Text(model.offline.isEmpty ? "No computer yet" : "No computer is online")
        } description: {
          Text(
            model.offline.isEmpty
              ? "Open Tutti and add a computer first, then share to one of its sessions."
              : "Tutti can add this once one of your computers is online.")
        }
      } else {
        form
      }
    }
    .background(Palette.app)
    .tint(Palette.control)
    .alert(
      "Couldn't add this", isPresented: Binding(get: { model.failure != nil }, set: { _ in model.failure = nil })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(model.failure ?? "")
    }
  }

  private var header: some View {
    ZStack {
      Text("Add to Tutti").font(.system(size: 17, weight: .semibold)).foregroundStyle(Palette.ink)
        .accessibilityAddTraits(.isHeader)
      HStack {
        Button("Cancel") { close(false) }.font(.system(size: 17))
        Spacer(minLength: 0)
        if model.saving {
          ProgressView()
        } else {
          Button("Add", action: save).font(.system(size: 17, weight: .semibold)).disabled(!model.canSave)
        }
      }
      .foregroundStyle(Palette.primaryInk)
      .buttonStyle(ShareBarButton())
    }
    .frame(minHeight: 44)
    .padding(.horizontal, 20)
    .padding(.top, 14)
  }

  private var form: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        SharedPreview(model: model)
          .padding(10)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
          .padding(.top, 8)
        if model.tooLarge.count == 1, let name = model.tooLarge.first {
          ShareWarningNote(text: Text("Skipped 1 item because it is larger than 20 MB (\(name))."))
        } else if model.tooLarge.count > 1 {
          ShareWarningNote(text: Text("Skipped \(model.tooLarge.count) items because they are larger than 20 MB."))
        }
        if model.skippedForLimit > 0 {
          ShareWarningNote(
            text: Text(
              "Skipped \(model.skippedForLimit) items because one message holds up to \(AttachmentLimits.count) attachments."
            ))
        }
        TextField("Add a note…", text: $model.note, axis: .vertical)
          .font(.system(size: 17))
          .foregroundStyle(Palette.ink)
          .lineLimit(1...6)
          .padding(.vertical, 14)
          .padding(.horizontal, 2)
          .frame(minHeight: 50, alignment: .leading)
        if let bots = model.choices.bots, !bots.isEmpty {
          ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 19) {
              ForEach(bots) { bot in
                BotChoiceTile(bot: bot, face: model.faces.faces[bot.id], chosen: model.target == .bot(bot)) {
                  model.target = .bot(bot)
                }
              }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
          }
          .scrollIndicators(.hidden)
          .padding(.horizontal, -20)
          Rectangle().fill(Palette.line).frame(height: 0.5).padding(.top, 8)
        }
        if !model.places.isEmpty {
          ShareHead(text: Text("New session in"))
          ForEach(model.places.prefix(showsAll ? model.places.count : Self.shownPlaces)) { place in
            PlaceRow(model: model, place: place)
          }
          if !showsAll, model.places.count > Self.shownPlaces {
            Button {
              showsAll = true
            } label: {
              Text("All projects").font(.system(size: 16)).foregroundStyle(Palette.primaryInk)
                .padding(.leading, 34)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
          }
        }
        if !model.choices.sessions.isEmpty {
          ShareHead(text: Text("Or add to"))
          ForEach(model.choices.sessions) { session in
            ShareRow(
              title: session.title ?? String(localized: "New session"),
              detail: session.waiting
                ? "\(session.projectName) · \(String(localized: "Waiting for you"))" : session.projectName,
              chosen: model.target == .session(session)
            ) {
              model.target = .session(session)
            } lead: {
              AgentMark(session.agentId, size: 21)
            }
          }
        }
        ShareNote(text: footer)
      }
      .padding(.horizontal, 20)
      .padding(.bottom, 24)
    }
    .scrollDismissesKeyboard(.immediately)
    .buttonStyle(.plain)
  }

  /// Where the share lands, then the computers left out.
  private var footer: Text {
    let lands = Text("It waits in the draft there. You send it from Tutti.")
    let names = model.offline.map(\.info.displayName)
    guard let first = names.first else { return lands }
    let left =
      names.count == 1
      ? Text("\(first) is offline, so it isn't listed.")
      : Text("\(names.formatted(.list(type: .and))) are offline, so they aren't listed.")
    return Text("\(lands) \(left)")
  }

  private func save() {
    Task {
      if await model.save() { close(true) }
    }
  }
}

private struct ShareBarButton: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .frame(minWidth: 44, minHeight: 44)
      .contentShape(Rectangle())
      .opacity(isEnabled ? (configuration.isPressed ? 0.5 : 1) : 0.35)
  }
}

/// A Bot on its own color, ringed when it is the one.
private struct BotChoiceTile: View {
  let bot: ShareChoices.Bot
  let face: BotFace?
  let chosen: Bool
  let pick: () -> Void
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Button(action: pick) {
      VStack(spacing: 9) {
        ZStack {
          LinearGradient(colors: ground, startPoint: .top, endPoint: .bottom)
          if let picture {
            Image(uiImage: picture).resizable().interpolation(.high)
              .frame(width: face?.shape == .picture ? 60 : 50, height: face?.shape == .picture ? 60 : 50)
          } else {
            Image(icon: .bot).font(.system(size: 26)).foregroundStyle(Palette.ink2)
          }
        }
        .frame(width: 60, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay {
          if chosen {
            RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.control, lineWidth: 2.5)
              .padding(-5)
          }
        }
        Text(verbatim: bot.name)
          .font(.system(size: 13.5, weight: chosen ? .semibold : .medium))
          .foregroundStyle(chosen ? Palette.primaryInk : Palette.ink)
          .lineLimit(1)
      }
      .frame(width: 74)
      .contentShape(Rectangle())
    }
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  private var ground: [Color] {
    guard let face else { return [Palette.subtle, Palette.subtle] }
    let colors = face.isNight == true ? face.color.nightGround : face.color.ground(dark: scheme == .dark)
    return colors.map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
  }

  private var picture: UIImage? {
    guard let container = AppGroup.container, let file = face?.file(.idle, oneColor: false) else { return nil }
    return UIImage(contentsOfFile: BotFaces.folder(in: container).appending(path: file).path)?
      .preparingThumbnail(of: CGSize(width: 180, height: 180))
  }
}

/// A project to start in, and once it is the one, the agent to start with.
private struct PlaceRow: View {
  @Bindable var model: ShareModel
  let place: ShareModel.Place

  var body: some View {
    let chosen = model.target == place.target
    HStack(spacing: 8) {
      ShareRow(title: place.project.name, detail: place.host.info.displayName, chosen: chosen) {
        model.target = place.target
      } lead: {
        ProjectIconMark(
          icon: place.project.icon, size: 24, fallback: .folder(repo: place.project.isRepository),
          defaultIconTint: Palette.iconInk, dynamicType: false)
      }
      if chosen, let agents = place.host.agents, agents.count > 1, let picked = model.agentId(on: place.host) {
        Menu {
          Picker(
            "Agent",
            selection: Binding(get: { picked }, set: { model.agents[place.host.id] = $0 })
          ) {
            ForEach(agents) { Text(verbatim: $0.name).tag($0.id) }
          }
        } label: {
          HStack(spacing: 4) {
            AgentMark(picked, size: 17)
            Image(icon: .upDown).font(.system(size: 14)).foregroundStyle(Palette.ink3)
          }
          .padding(.horizontal, 10)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Agent"))
        .accessibilityValue(Text(verbatim: agents.first { $0.id == picked }?.name ?? picked))
      }
    }
  }
}

private struct ShareRow<Lead: View>: View {
  let title: String
  let detail: String
  let chosen: Bool
  let pick: () -> Void
  @ViewBuilder let lead: Lead

  var body: some View {
    Button(action: pick) {
      HStack(spacing: 11) {
        lead.frame(width: 24)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: title).font(.system(size: 16, weight: .medium)).foregroundStyle(Palette.ink)
          Text(verbatim: detail).font(.system(size: 13)).foregroundStyle(Palette.ink3)
        }
        .lineLimit(1)
        Spacer(minLength: 8)
        if chosen {
          Image(icon: .check).font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.control)
            .accessibilityHidden(true)
        }
      }
      .frame(minHeight: 50)
      .contentShape(Rectangle())
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
  }
}

private struct ShareHead: View {
  let text: Text

  var body: some View {
    text
      .font(.system(size: 13.5, weight: .semibold))
      .foregroundStyle(Palette.ink2)
      .padding(.top, 14)
      .padding(.bottom, 4)
      .accessibilityAddTraits(.isHeader)
  }
}

private struct ShareNote: View {
  let text: Text

  var body: some View {
    text
      .font(.footnote)
      .lineSpacing(2)
      .foregroundStyle(Palette.ink3)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 10)
  }
}

private struct ShareWarningNote: View {
  let text: Text

  var body: some View {
    text
      .font(.footnote)
      .lineSpacing(2)
      .foregroundStyle(Palette.warning)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 10)
  }
}

/// The first item shared, or how many there are.
private struct SharedPreview: View {
  let model: ShareModel

  var body: some View {
    HStack(spacing: 12) {
      tile
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
        if let subtitle {
          Text(subtitle).font(.system(size: 13)).foregroundStyle(Palette.ink3).lineLimit(1)
        }
      }
      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .combine)
  }

  private var tile: some View {
    ZStack {
      Color(light: 0xE9EEFB, dark: 0x26304A)
      if let thumbnail = model.thumbnail {
        Image(uiImage: thumbnail).resizable().scaledToFill()
      } else if model.loading {
        ProgressView().controlSize(.small)
      } else {
        Image(icon: icon).font(.system(size: 22)).foregroundStyle(Color(light: 0x3A66C8, dark: 0x9DB8F5))
      }
    }
    .frame(width: 44, height: 44)
    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    .accessibilityHidden(true)
  }

  private var icon: ImageResource {
    switch model.items.first {
    case .link: .globe
    case .text: .text
    case .image: .image
    case .file, nil: .file
    }
  }

  private var title: String {
    if model.loading { return String(localized: "Reading what you shared…") }
    switch model.items.count {
    case 0: return String(localized: "Nothing Tutti can add")
    case 1: return model.items[0].title
    default: return String(localized: "\(model.items.count) items")
    }
  }

  private var subtitle: String? {
    guard !model.loading, let first = model.items.first else { return nil }
    if model.items.count > 1 { return model.items.map(\.title).joined(separator: ", ") }
    switch first {
    case .link(let url, let title):
      return title == nil ? nil : [url.host(), url.path()].compactMap(\.self).joined().trimmingCharacters(in: ["/"])
    case .text: return String(localized: "Text")
    case .image: return String(localized: "Image")
    case .file(let url):
      let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
      return Int64(size).formatted(.byteCount(style: .file))
    }
  }
}

extension HostInfo {
  /// "Lin's Mac mini" for a teammate's host.
  var displayName: String {
    sharedBy.map { String(localized: "\($0)'s \(name)") } ?? name
  }
}
