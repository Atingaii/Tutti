import KettuKit
import SwiftUI

/// An MCP server's form, through the agent: the server, its message, then the fields as a grouped
/// list in the phone's own controls, the label on the left and the value on the right, and Decline
/// and Submit. What can't go is marked once Submit is pressed, and the card waits until it can.
struct ElicitationFormCard: View {
  let tool: ToolEntry
  let server: String
  let message: String
  let fields: [FormField]
  let model: SessionModel
  /// Drawn as the dock's answer: the fields with Decline and Submit.
  var dock = false
  @Environment(\.answersInDock) private var inDock
  @Environment(\.requestAnswerer) private var envAnswerer
  @State private var texts: [String: String] = [:]
  @State private var flags: [String: Bool] = [:]
  @State private var lists: [String: [String]] = [:]
  @State private var tried = false
  @State private var started = false
  @State private var answered = 0

  /// Whether the card can draw every field; one of a type it doesn't know leaves the request to
  /// the plain card.
  static func draws(_ fields: [FormField]) -> Bool {
    !fields.contains { if case .unsupported = $0.kind { true } else { false } }
  }

  var body: some View {
    if dock { dockBody } else { card }
  }

  private var card: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 12) {
        AskHeading(
          icon: .mcp, title: Text(verbatim: server), note: Text("MCP server in \(model.agentName)"))
        if !message.isEmpty {
          Text(verbatim: message).threadFont(14.5, relativeTo: .subheadline).foregroundStyle(Palette.prose)
            .fixedSize(horizontal: false, vertical: true)
        }
        if !fields.isEmpty && !inDock { list }
        Text("Sent to \(server)").threadFont(12.5, relativeTo: .caption).foregroundStyle(.tertiary)
      }
      .padding(12)
      if !inDock {
        CardRule()
        AnswerButtons(
          answers: [
            .init(id: "decline", title: String(localized: "Decline"), look: .deny),
            .init(id: "submit", title: String(localized: "Submit"), look: .allow),
          ]
        ) { item in
          item.id == "submit" ? submit() : decline()
        }
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(inDock)
    .sensoryFeedback(.success, trigger: answered)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("MCP server request")
    .onAppear(perform: start)
  }

  /// "Linear asks which team", the fields, Decline and Submit.
  private var dockBody: some View {
    AnswerDock {
      DockHead(icon: .mcp) {
        Text("\(Text(verbatim: server).fontWeight(.semibold).foregroundStyle(Palette.ink)) asks for input")
      } trail: {
        Text("\(fields.count) fields").foregroundStyle(Palette.ink3)
      }
    } content: {
      ScrollView { list }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 260)
        .fixedSize(horizontal: false, vertical: true)
    } actions: {
      DockActions {
        Button("Submit") { submit() }
          .buttonStyle(.dock(.primary))
          .tint(Palette.primaryInk)
      } others: {
        Button("Decline") { decline() }
          .buttonStyle(.dock(.secondary))
          .tint(Palette.ink)
      }
    }
    .disabled(!model.host.state.isConnected)
    .sensoryFeedback(.success, trigger: answered)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("MCP server request")
    .onAppear(perform: start)
  }

  private var errors: [String: String] {
    var errors: [String: String] = [:]
    for field in fields { if let error = error(field) { errors[field.key] = error } }
    return errors
  }

  private var list: some View {
    let shown = tried ? errors : [:]
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    return VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(fields.enumerated()), id: \.element.key) { index, field in
        if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) }
        row(field, error: shown[field.key])
      }
    }
    .padding(.horizontal, 12)
    .background(Palette.card, in: shape)
    .overlay(
      shape.strokeBorder(
        shown.isEmpty ? Palette.line : Palette.dangerStrong.opacity(0.5), lineWidth: shown.isEmpty ? 0.5 : 1))
  }

  // MARK: Rows

  @ViewBuilder private func row(_ field: FormField, error: String?) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      switch field.kind {
      case .text(let format, _, _, _) where format == "date" || format == "date-time":
        HStack {
          label(field)
          Spacer(minLength: 8)
          dateValue(field, time: format == "date-time")
        }
      case .text(let format, _, _, _):
        label(field)
        // The field's own hint, or its title, so an empty field still shows where to type.
        TextField(
          text: text(field.key), prompt: Text(verbatim: field.description ?? field.title),
          axis: format == nil ? .vertical : .horizontal
        ) {
          Text(verbatim: field.title)
        }
        .threadFont(14.5, relativeTo: .subheadline)
        .foregroundStyle(Palette.ink)
        .lineLimit(1...4)
        .keyboardType(format == "email" ? .emailAddress : format == "uri" ? .URL : .default)
        .textInputAutocapitalization(format == nil ? .sentences : .never)
        .autocorrectionDisabled(format != nil)
      case .number:
        HStack {
          label(field)
          Spacer(minLength: 8)
          TextField(text: text(field.key), prompt: Text(verbatim: "")) { Text(verbatim: field.title) }
            .threadFont(14.5, relativeTo: .subheadline)
            .foregroundStyle(error == nil ? Palette.ink : Palette.dangerStrong)
            .multilineTextAlignment(.trailing)
            .keyboardType(.numbersAndPunctuation)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(minWidth: 64, maxWidth: 140)
            .fixedSize(horizontal: true, vertical: false)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
      case .boolean:
        Toggle(isOn: Binding(get: { flags[field.key] ?? false }, set: { flags[field.key] = $0 })) { label(field) }
      case .choice(let choices, _) where choices.count <= 3:
        HStack {
          label(field)
          Spacer(minLength: 8)
          SegmentPicker(
            choices: choices.map { ConfigOption.Choice(value: $0.value, name: $0.label) },
            selected: texts[field.key]
          ) { texts[field.key] = $0 }
          .frame(maxWidth: 200)
        }
      case .choice(let choices, _):
        HStack {
          label(field)
          Spacer(minLength: 8)
          Menu {
            Picker(selection: text(field.key)) {
              ForEach(choices, id: \.value) { Text(verbatim: $0.label).tag($0.value) }
            } label: {
              Text(verbatim: field.title)
            }
            .pickerStyle(.inline)
          } label: {
            menuLabel(choices.first { $0.value == texts[field.key] }?.label ?? String(localized: "Choose"))
          }
        }
      case .choices(let choices, _, _, _):
        HStack {
          label(field)
          Spacer(minLength: 8)
          Menu {
            ForEach(choices, id: \.value) { choice in
              let on = lists[field.key, default: []].contains(choice.value)
              Button {
                var picked = lists[field.key, default: []]
                if on { picked.removeAll { $0 == choice.value } } else { picked.append(choice.value) }
                lists[field.key] = picked
              } label: {
                if on { Label(choice.label, image: .check) } else { Text(verbatim: choice.label) }
              }
            }
          } label: {
            menuLabel(picked(field.key, choices))
          }
          .menuActionDismissBehavior(.disabled)
        }
      case .unsupported:
        EmptyView()
      }
      if let description = field.description, !isText(field) {
        Text(verbatim: description).threadFont(12.5, relativeTo: .caption).foregroundStyle(.tertiary)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let error {
        Text(verbatim: error).threadFont(12.5, relativeTo: .caption).foregroundStyle(Palette.dangerStrong)
          .frame(maxWidth: .infinity, alignment: isText(field) ? .leading : .trailing)
      }
    }
    .padding(.vertical, 9)
    .frame(minHeight: 42)
  }

  private func menuLabel(_ text: String) -> some View {
    HStack(spacing: 5) {
      Text(verbatim: text).lineLimit(1)
      Image(icon: .upDown).font(Typography.icon(13))
        .foregroundStyle(.tertiary)
    }
    .threadFont(14.5, relativeTo: .subheadline)
    .foregroundStyle(Palette.ink)
  }

  private func label(_ field: FormField) -> some View {
    HStack(spacing: 5) {
      Text(verbatim: field.title).foregroundStyle(Palette.ink2)
      if !field.required, !isBoolean(field) { Text("Optional").foregroundStyle(.tertiary) }
    }
    .threadFont(13.5, relativeTo: .footnote)
  }

  @ViewBuilder private func dateValue(_ field: FormField, time: Bool) -> some View {
    if let date = Self.date(texts[field.key] ?? "", time: time) {
      DatePicker(
        selection: Binding(get: { date }, set: { texts[field.key] = Self.string($0, time: time) }),
        displayedComponents: time ? [.date, .hourAndMinute] : [.date]
      ) {
        Text(verbatim: field.title)
      }
      .labelsHidden()
      .datePickerStyle(.compact)
    } else {
      Button("Pick a date") { texts[field.key] = Self.string(.now, time: time) }
        .threadFont(14.5, relativeTo: .subheadline)
        .foregroundStyle(Palette.control)
        .buttonStyle(.plain)
    }
  }

  private func text(_ key: String) -> Binding<String> {
    Binding(get: { texts[key] ?? "" }, set: { texts[key] = $0 })
  }

  private func picked(_ key: String, _ choices: [FormChoice]) -> String {
    let on = lists[key, default: []]
    let names = choices.filter { on.contains($0.value) }.map(\.label)
    return names.isEmpty ? String(localized: "Choose") : names.joined(separator: ", ")
  }

  private func isText(_ field: FormField) -> Bool {
    if case .text(let format, _, _, _) = field.kind { return format != "date" && format != "date-time" }
    return false
  }

  private func isBoolean(_ field: FormField) -> Bool {
    if case .boolean = field.kind { true } else { false }
  }

  // MARK: Values

  /// Each field starts with the server's default, or empty.
  private func start() {
    guard !started else { return }
    started = true
    for field in fields {
      switch field.kind {
      case .text(_, _, _, let value): if let value { texts[field.key] = value }
      case .number(let integer, _, _, let value):
        if let value { texts[field.key] = integer ? String(Int(value)) : String(value) }
      case .boolean(let value): flags[field.key] = value ?? false
      case .choice(_, let value): if let value { texts[field.key] = value }
      case .choices(_, _, _, let value): lists[field.key] = value ?? []
      case .unsupported: break
      }
    }
  }

  private static let email = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

  /// Why a field's value can't go, or nil; the host checks the same again.
  private func error(_ field: FormField) -> String? {
    let text = (texts[field.key] ?? "").trimmingCharacters(in: .whitespaces)
    switch field.kind {
    case .text(let format, let minLength, let maxLength, _):
      if text.isEmpty { return field.required ? String(localized: "Required") : nil }
      if let minLength, text.count < minLength {
        return String(AttributedString(localized: "At least ^[\(minLength) character](inflect: true)").characters)
      }
      if let maxLength, text.count > maxLength {
        return String(AttributedString(localized: "At most ^[\(maxLength) character](inflect: true)").characters)
      }
      if format == "email", (try? Self.email.wholeMatch(in: text)) == nil {
        return String(localized: "Not an email address")
      }
      if format == "uri", URL(string: text)?.scheme.map({ $0 == "http" || $0 == "https" }) != true {
        return String(localized: "Not a web address")
      }
      return nil
    case .number(let integer, let minimum, let maximum, _):
      if text.isEmpty { return field.required ? String(localized: "Required") : nil }
      guard let number = Double(text), number.isFinite, !integer || number.rounded() == number else {
        return integer ? String(localized: "Not a whole number") : String(localized: "Not a number")
      }
      if let minimum, number < minimum { return String(localized: "At least \(Self.number(minimum))") }
      if let maximum, number > maximum { return String(localized: "At most \(Self.number(maximum))") }
      return nil
    case .choice:
      return text.isEmpty && field.required ? String(localized: "Required") : nil
    case .choices(_, let minItems, let maxItems, _):
      let count = lists[field.key, default: []].count
      if count == 0 { return field.required ? String(localized: "Required") : nil }
      if let minItems, count < minItems {
        return String(AttributedString(localized: "Pick at least ^[\(minItems) item](inflect: true)").characters)
      }
      if let maxItems, count > maxItems {
        return String(AttributedString(localized: "Pick at most ^[\(maxItems) item](inflect: true)").characters)
      }
      return nil
    case .boolean, .unsupported:
      return nil
    }
  }

  /// The values as the host takes them: numbers as numbers, empty optional fields left out.
  private var values: [String: FormValue] {
    var values: [String: FormValue] = [:]
    for field in fields {
      let text = (texts[field.key] ?? "").trimmingCharacters(in: .whitespaces)
      switch field.kind {
      case .text, .choice: if !text.isEmpty { values[field.key] = .text(text) }
      case .number: if let number = Double(text) { values[field.key] = .number(number) }
      case .boolean: values[field.key] = .bool(flags[field.key] ?? false)
      case .choices:
        let picked = lists[field.key, default: []]
        if !picked.isEmpty || field.required { values[field.key] = .list(picked) }
      case .unsupported: break
      }
    }
    return values
  }

  private func submit() {
    tried = true
    guard errors.isEmpty, let requestId = tool.permission?.requestId else { return }
    answered += 1
    if let envAnswerer {
      envAnswerer.form(requestId, values: values)
    } else {
      model.submitForm(requestId: requestId, values: values)
    }
  }

  private func decline() {
    guard let permission = tool.permission, let option = permission.options.first(where: { !$0.kind.allows })
    else { return }
    if let envAnswerer {
      envAnswerer.permission(permission.requestId, option)
    } else {
      model.answer(requestId: permission.requestId, optionId: option.id, allows: false)
    }
  }

  private static func number(_ value: Double) -> String {
    value.rounded() == value ? String(Int(value)) : String(value)
  }

  private static func date(_ text: String, time: Bool) -> Date? {
    guard !text.isEmpty else { return nil }
    if time { return try? Date(text, strategy: .iso8601) }
    return try? Date(text, strategy: Date.ISO8601FormatStyle().year().month().day())
  }

  private static func string(_ date: Date, time: Bool) -> String {
    time ? date.formatted(.iso8601) : date.formatted(Date.ISO8601FormatStyle().year().month().day())
  }
}

/// An MCP server asks the user to open a page: the site and its whole address, and that Kettu
/// doesn't see what is entered there. Open answers and opens it in the phone's browser, since the
/// page can be finished in any browser.
struct ElicitationLinkCard: View {
  let tool: ToolEntry
  let server: String
  let message: String
  let url: String
  let model: SessionModel
  /// Drawn as the dock's answer: Decline and Open.
  var dock = false
  @Environment(\.answersInDock) private var inDock
  @Environment(\.requestAnswerer) private var envAnswerer
  @Environment(\.openURL) private var openURL

  var body: some View {
    if dock { dockBody } else { card }
  }

  private var dockBody: some View {
    AnswerDock {
      DockHead(icon: .mcp) {
        Text(
          "\(Text(verbatim: server).fontWeight(.semibold).foregroundStyle(Palette.ink)) asks you to open \(Text(verbatim: ElicitationSite.of(url)).fontWeight(.semibold).foregroundStyle(Palette.ink))"
        )
      } trail: {
        EmptyView()
      }
    } content: {
      EmptyView()
    } actions: {
      DockActions {
        Button("Open \(ElicitationSite.of(url))") { answer(open: true) }
          .buttonStyle(.dock(.primary))
          .tint(Palette.primaryInk)
      } others: {
        Button("Decline") { answer(open: false) }
          .buttonStyle(.dock(.secondary))
          .tint(Palette.ink)
      }
    }
    .disabled(!model.host.state.isConnected)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("MCP server request")
  }

  private func answer(open: Bool) {
    guard let permission = tool.permission else { return }
    if open {
      guard let page = ElicitationSite.web(url), let accept = permission.options.first(where: { $0.kind.allows })
      else { return }
      if let envAnswerer {
        envAnswerer.permission(permission.requestId, accept)
      } else {
        model.answer(requestId: permission.requestId, optionId: accept.id, allows: true)
      }
      openURL(page)
    } else if let decline = permission.options.first(where: { !$0.kind.allows }) {
      if let envAnswerer {
        envAnswerer.permission(permission.requestId, decline)
      } else {
        model.answer(requestId: permission.requestId, optionId: decline.id, allows: false)
      }
    }
  }

  private var card: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 12) {
        AskHeading(
          icon: .mcp, title: Text(verbatim: server), note: Text("MCP server in \(model.agentName)"))
        if !message.isEmpty {
          Text(verbatim: message).threadFont(14.5, relativeTo: .subheadline).foregroundStyle(Palette.prose)
            .fixedSize(horizontal: false, vertical: true)
        }
        HStack(alignment: .top, spacing: 10) {
          Image(icon: .globe).font(Typography.icon(15)).foregroundStyle(.secondary).padding(.top, 1)
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: ElicitationSite.of(url)).threadFont(14.5, .semibold, relativeTo: .subheadline)
              .foregroundStyle(Palette.ink)
            Text(verbatim: url).font(Typography.mono(12, relativeTo: .caption)).foregroundStyle(.secondary)
              .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
          }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        Text("Opens in your browser. Tutti doesn't see what you enter there.")
          .threadFont(12.5, relativeTo: .caption).foregroundStyle(.tertiary)
      }
      .padding(12)
      if !inDock {
        CardRule()
        AnswerButtons(
          answers: [
            .init(id: "decline", title: String(localized: "Decline"), look: .deny),
            .init(id: "open", title: String(localized: "Open \(ElicitationSite.of(url))"), look: .allow),
          ]
        ) { item in
          answer(open: item.id == "open")
        }
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(inDock)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("MCP server request")
  }
}

/// An MCP server's request once answered: the server and what became of it. A form's values open
/// under it; a page still being finished in the browser can be opened again.
struct ElicitationLine: View {
  let tool: ToolEntry
  let asked: AskedElicitation
  let model: SessionModel
  @State private var open = false
  @Environment(\.openURL) private var openURL

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      AnsweredRequestLine(mark: mark, answer: state, subject: asked.server, device: model.otherDevice(details?.device))
      {
        if finishing, let page = asked.url.flatMap(ElicitationSite.web) {
          LineButton(title: Text("Open again"), icon: .external) { openURL(page) }
        } else if !fields.isEmpty {
          Button {
            withAnimation(.snappy(duration: 0.25)) { open.toggle() }
          } label: {
            DoneLineToggle(title: Text(open ? "Hide values" : "Show values"), open: open)
          }
          .buttonStyle(.plain)
          .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
        }
      }
      if open && !fields.isEmpty {
        DoneLineBox {
          ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
            DoneLineRow(label: Text(verbatim: field.title)) {
              Text(verbatim: field.value).foregroundStyle(Palette.threadInk).lineLimit(3).textSelection(.enabled)
            }
          }
        }
        .transition(.opacity)
      }
    }
  }

  private var details: PermissionResult.AnswerDetails? {
    if case .answered(_, _, let details) = tool.permissionResult { return details }
    return nil
  }

  private var fields: [AnsweredField] { details?.fields ?? [] }

  private var accepted: Bool {
    if case .answered(_, let kind, _) = tool.permissionResult { return kind.allows }
    return false
  }

  private var finishing: Bool { accepted && asked.url != nil && tool.isActive }

  private var mark: AnsweredMark {
    if finishing { return .busy }
    if accepted { return .ok }
    if case .answered = tool.permissionResult { return .no }
    return .quiet(.xCircle)
  }

  private var state: String {
    let site = asked.url.map(ElicitationSite.of)
    if finishing, let site { return String(localized: "Finish in your browser on \(site)") }
    if accepted { return site.map { String(localized: "Opened \($0)") } ?? String(localized: "Submitted") }
    if case .answered = tool.permissionResult { return String(localized: "Declined") }
    return String(localized: "Cancelled")
  }
}

/// The site a request's link names, and the link itself when it is a web page.
enum ElicitationSite {
  static func web(_ url: String) -> URL? {
    guard let page = URL(string: url), page.scheme == "https" || page.scheme == "http" else { return nil }
    return page
  }

  static func of(_ url: String) -> String {
    guard let host = web(url)?.host() else { return url }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }
}
