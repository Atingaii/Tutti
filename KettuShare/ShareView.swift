import KettuKit
import SwiftUI

/// Share to Kettu: what was shared, a note, and where it goes: a new session on a computer, in a
/// project, with an agent, or a recent session. Offline computers are left out and named under
/// the list.
struct ShareView: View {
  @Bindable var model: ShareModel
  let close: (_ saved: Bool) -> Void

  var body: some View {
    NavigationStack {
      Group {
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
      .background(Palette.desk)
      .navigationTitle(Text(verbatim: "Tutti"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { close(false) }
            .foregroundStyle(Palette.ink)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(action: save) {
            if model.saving {
              ProgressView()
            } else {
              Text("Add to draft")
            }
          }
          .foregroundStyle(model.canSave ? Palette.primaryInk : Palette.faint)
          .disabled(!model.canSave)
        }
      }
      .alert(
        "Couldn't add this", isPresented: Binding(get: { model.failure != nil }, set: { _ in model.failure = nil })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(model.failure ?? "")
      }
    }
    .tint(Palette.control)
  }

  private var form: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        SharedPreview(model: model)
          .padding(.leading, 10)
          .padding(.trailing, 12)
          .padding(.vertical, 9)
          .raised(.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
          .padding(.horizontal, 16)
          .padding(.top, 4)
        ForEach(model.tooLarge, id: \.self) { name in
          ShareFooter(text: Text("\(name) is larger than 20 MB, so it stays out."))
        }
        TextField("Add a note…", text: $model.note, axis: .vertical)
          .font(.system(size: 16))
          .foregroundStyle(Palette.ink)
          .lineLimit(1...6)
          .padding(.horizontal, 12)
          .padding(.vertical, 13)
          .frame(minHeight: 48, alignment: .leading)
          .raised(.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .padding(.horizontal, 16)
          .padding(.top, 10)
        if model.canStartSession {
          ShareGroupHeader(text: Text("Start a new session"))
          NewSessionGroup(model: model)
        }
        if !model.choices.sessions.isEmpty {
          ShareGroupHeader(text: Text("Or add it to a recent session"))
          VStack(spacing: 0) {
            ForEach(Array(model.choices.sessions.enumerated()), id: \.element.id) { index, session in
              Button {
                model.session = session
              } label: {
                SessionChoiceRow(
                  session: session, host: model.choices.host(session.hostId), checked: model.session == session)
              }
              .shareSeparator(index > 0, leading: 46)
            }
          }
          .shareGroup()
        }
        ShareFooter(text: footer)
      }
      .padding(.bottom, 24)
    }
    .scrollDismissesKeyboard(.immediately)
    .buttonStyle(.plain)
  }

  /// The computers left out, then where the share lands.
  private var footer: Text {
    let lands = Text("Tutti puts this in the session's draft; you send it from there.")
    let names = model.offline.map(\.info.displayName)
    guard let first = names.first else { return lands }
    let left =
      names.count == 1
      ? Text("\(first) is offline, so it isn't listed.")
      : Text("\(names.formatted(.list(type: .and))) are offline, so they aren't listed.")
    return Text("\(left) \(lands)")
  }

  private func save() {
    Task {
      if await model.save() { close(true) }
    }
  }
}

/// New session, then where it starts, each picked from a menu as a Settings row is.
private struct NewSessionGroup: View {
  @Bindable var model: ShareModel

  var body: some View {
    VStack(spacing: 0) {
      Button {
        model.session = nil
      } label: {
        HStack(spacing: 12) {
          ShareRadio(on: model.session == nil)
          Text("New session").font(.system(size: 16)).foregroundStyle(Palette.ink)
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
      }
      .accessibilityAddTraits(model.session == nil ? .isSelected : [])
      if let host = model.host {
        PickRow(title: "Computer") {
          Picker("Computer", selection: $model.hostId) {
            ForEach(model.choices.hosts.filter { !$0.projects.isEmpty }) { host in
              Text(verbatim: host.info.displayName).tag(Optional(host.id))
            }
          }
        } value: {
          HostIcon(host.info, size: 13)
          Text(verbatim: host.info.displayName)
        }
        let selectedProject = host.projects.first { $0.path == model.projectPath }
        PickRow(title: "Project") {
          Picker("Project", selection: $model.projectPath) {
            ForEach(host.projects) { project in
              switch project.icon {
              case nil:
                Text(verbatim: project.name).tag(Optional(project.path))
              case .icon(let builtIn, _):
                Label {
                  Text(verbatim: project.name)
                } icon: {
                  Image(icon: builtIn.imageResource)
                }
                .tag(Optional(project.path))
              case .emoji(let emoji):
                Text(verbatim: "\(emoji) \(project.name)").tag(Optional(project.path))
              }
            }
          }
        } value: {
          ProjectIconMark(
            icon: selectedProject?.icon,
            size: 15,
            fallback: .line(Palette.folder),
            defaultIconTint: Palette.iconInk,
            dynamicType: false
          )
          Text(verbatim: selectedProject?.name ?? "")
        }
        if let agents = host.agents, !agents.isEmpty {
          PickRow(title: "Agent") {
            Picker("Agent", selection: $model.agentId) {
              ForEach(agents) { agent in
                Text(verbatim: agent.name).tag(Optional(agent.id))
              }
            }
          } value: {
            if let agent = agents.first(where: { $0.id == model.agentId }) {
              AgentMark(agent.id, size: 14)
              Text(verbatim: agent.name)
            }
          }
        }
      }
    }
    .shareGroup()
  }
}

/// A row under New session: its name, and the value that opens a menu of the others.
private struct PickRow<Choices: View, Value: View>: View {
  let title: LocalizedStringKey
  @ViewBuilder let choices: Choices
  @ViewBuilder let value: Value

  var body: some View {
    Menu {
      choices
    } label: {
      HStack(spacing: 12) {
        Text(title).font(.system(size: 15)).foregroundStyle(Palette.ink2)
        Spacer(minLength: 8)
        HStack(spacing: 5) { value }
          .font(.system(size: 15))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
        Image(icon: .upDown).font(.system(size: 15)).foregroundStyle(Palette.faint).padding(.leading, -4)
      }
      .padding(.leading, 48)
      .padding(.trailing, 14)
      .frame(minHeight: 46)
      .contentShape(Rectangle())
    }
    .shareSeparator(true, leading: 48)
  }
}

/// The kit's radio: a ring, or the blue disc with a white dot.
private struct ShareRadio: View {
  let on: Bool

  var body: some View {
    ZStack {
      if on {
        Circle().fill(Palette.control)
        Circle().fill(.white).frame(width: 8, height: 8)
      } else {
        Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5)
      }
    }
    .frame(width: 20, height: 20)
    .accessibilityHidden(true)
  }
}

/// The first item shared, or how many there are.
private struct SharedPreview: View {
  let model: ShareModel

  var body: some View {
    HStack(spacing: 10) {
      tile
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.system(size: 14.5, weight: .medium)).foregroundStyle(Palette.ink).lineLimit(1)
        if let subtitle {
          Text(subtitle).font(.system(size: 12.5)).foregroundStyle(Palette.ink3).lineLimit(1)
        }
      }
      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .combine)
  }

  private var tile: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    return Color.clear
      .frame(width: 28, height: 28)
      .raised(.card, in: shape)
      .overlay {
        if let thumbnail = model.thumbnail {
          Image(uiImage: thumbnail).resizable().scaledToFill().clipShape(shape)
        } else if model.loading {
          ProgressView().controlSize(.small)
        } else {
          Image(icon: icon).font(.system(size: 16)).accessibilityHidden(true).foregroundStyle(Palette.iconInk)
        }
      }
  }

  private var icon: ImageResource {
    switch model.items.first {
    case .link: .link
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

private struct SessionChoiceRow: View {
  let session: ShareChoices.Session
  let host: ShareChoices.Host?
  let checked: Bool

  var body: some View {
    HStack(spacing: 12) {
      ShareRadio(on: checked)
      VStack(alignment: .leading, spacing: 1) {
        Text(session.title ?? String(localized: "New session")).font(.system(size: 16)).foregroundStyle(Palette.ink)
          .lineLimit(1)
        HStack(spacing: 5) {
          AgentMark(session.agentId, size: 12)
          Text(subtitle).lineLimit(1)
        }
        .font(.system(size: 13))
        .foregroundStyle(Palette.ink3)
      }
      Spacer(minLength: 8)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 9)
    .frame(minHeight: 50)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(checked ? .isSelected : [])
  }

  private var subtitle: String {
    let status = session.waiting ? String(localized: "Waiting for you") : nil
    return [session.projectName, host.map(\.info.displayName), status].compactMap { $0 }.joined(separator: " · ")
  }
}

extension View {
  /// The kit's `.group`: a white card on the sheet's gray, 16 pt from the edges.
  fileprivate func shareGroup() -> some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    return clipShape(shape).raised(.card, in: shape).padding(.horizontal, 16)
  }

  fileprivate func shareSeparator(_ shown: Bool, leading: CGFloat) -> some View {
    overlay(alignment: .top) {
      if shown { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, leading) }
    }
  }
}

/// A group's title (`.group-h`).
private struct ShareGroupHeader: View {
  let text: Text

  var body: some View {
    text
      .font(.system(size: 13.5, weight: .medium))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 32)
      .padding(.top, 22)
      .padding(.bottom, 8)
      .accessibilityAddTraits(.isHeader)
  }
}

/// A quiet line under a group (`.group-f`).
private struct ShareFooter: View {
  let text: Text

  var body: some View {
    text
      .font(.system(size: 13))
      .lineSpacing(2)
      .foregroundStyle(Palette.ink3)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 32)
      .padding(.top, 8)
  }
}

extension HostInfo {
  /// "Lin's Mac mini" for a teammate's host.
  var displayName: String {
    sharedBy.map { String(localized: "\($0)'s \(name)") } ?? name
  }
}
