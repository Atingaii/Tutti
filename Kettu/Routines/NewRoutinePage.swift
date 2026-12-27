import KettuKit
import SwiftUI

/// New routine, a pushed page: the name and prompt, where it runs, its schedule on one card, its
/// permissions and time limit. Create in the bar stays off until there is a prompt; nothing runs,
/// and nothing is saved, before it.
struct NewRoutinePage: View {
  @Environment(AppModel.self) private var app
  @State private var hostId: String?
  @State private var placedHostId: String?
  @State private var draft: RoutineDraft
  @State private var name: String
  @State private var prompt: String
  @State private var schedule: Schedule
  @FocusState private var focused: Field?
  @State private var creating = false
  @State private var failure: String?

  private enum Field { case name, prompt }

  /// `hostId` is the computer it starts on, such as the one the tabs are filtered to.
  init(hostId: String?, example: RoutineExample?) {
    var draft = RoutineDraft()
    if let example {
      draft.scope = example.scope
      draft.schedule = example.schedule
    }
    _hostId = State(initialValue: hostId)
    _draft = State(initialValue: draft)
    _name = State(initialValue: example?.name ?? "")
    _prompt = State(initialValue: example?.prompt ?? "")
    _schedule = State(initialValue: example?.schedule ?? .standard)
  }

  private var host: HostModel? {
    Routine.selectedHostId(
      chosenId: hostId,
      hosts: app.hosts.map { ($0.id, $0.state.isConnected) }
    ).flatMap(app.host)
  }

  private var canCreate: Bool {
    host?.state.isConnected == true && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && schedule.problem(now: Date.now.timeIntervalSince1970 * 1000) == nil
  }

  var body: some View {
    Form {
      Section {
        TextField("Name (optional)", text: $name)
          .font(Typography.scaled(16, relativeTo: .callout))
          .focused($focused, equals: .name)
          .submitLabel(.next)
          .onSubmit { focused = .prompt }
          .padding(.horizontal, 12)
          .frame(minHeight: 44)
          .raised(.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .formBareRow()
        TextField("What should the agent do each time?", text: $prompt, axis: .vertical)
          .font(Typography.scaled(16, relativeTo: .callout))
          .lineSpacing(3)
          .lineLimit(4...14)
          .focused($focused, equals: .prompt)
          .padding(.horizontal, 12)
          .padding(.vertical, 11)
          .frame(minHeight: 116, alignment: .topLeading)
          .raised(.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .padding(.top, 10)
          .formBareRow()
      } footer: {
        FormFootnoteMark {
          Text("Sent as written each time the routine runs. Without a name, the routine is named from its prompt.")
        }
      }
      Section {
        RoutineWhereRows(
          hosts: app.hosts, host: host, pickHost: { pickHost($0) }, projectPath: draft.projectPath,
          agentId: draft.agentId, options: draft.options,
          setProject: {
            if let host { placedHostId = host.id }
            draft.projectPath = $0
          },
          setAgent: {
            if let host { placedHostId = host.id }
            setAgent($0)
          },
          setOption: { id, value in
            if let host { placedHostId = host.id }
            draft.options.removeAll { $0.id == id }
            draft.options.append(RoutineOption(id: id, value: .string(value)))
          }
        )
        .disabled(host == nil)
      } header: {
        Text("Runs as")
      } footer: {
        if let host, !host.state.isConnected {
          FormFootnoteMark {
            Text("\(host.displayName) isn't connected. Try again once it's back.")
          }
        }
      }
      Section {
        ScheduleEditor(schedule: $schedule)
          .formRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 0, trailing: 12))
      } header: {
        Text("When")
      } footer: {
        FormFootnoteMark {
          ScheduleNote(schedule: schedule, hostName: host?.displayName)
        }
      }
      Section {
        RoutineScopeRows(
          scope: draft.scope, projectName: draft.projectPath.map { host?.projectName($0) ?? $0 },
          timeLimitMinutes: draft.timeLimitMinutes,
          set: { draft.scope = $0 }, setTimeLimit: { draft.timeLimitMinutes = $0 })
      } header: {
        Text("May do")
      } footer: {
        FormFootnoteMark {
          Text("What its runs may do without asking. Nothing runs until you create the routine.")
        }
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .formPage(Text("New routine"))
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        if creating {
          ProgressView()
        } else {
          // The bar draws a disabled title in ink, so its gray is set here.
          Button(action: create) {
            Text("Create").fontWeight(.medium).foregroundStyle(canCreate ? Palette.ink : Palette.disabled)
          }
          .disabled(!canCreate)
        }
      }
    }
    .onAppear(perform: syncHost)
    .onChange(of: host?.id) { syncHost() }
    .onChange(of: host?.state.isConnected) { syncHost() }
    .alert("Something went wrong", isPresented: Binding(get: { failure != nil }, set: { _ in failure = nil })) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
  }

  private func pickHost(_ id: String) {
    guard id != hostId else { return }
    hostId = id
    guard let next = app.host(id) else { return }
    resetPlace(on: next)
  }

  private func setAgent(_ id: String, on host: HostModel? = nil) {
    draft.agentId = id
    draft.options = RoutineDefaults.options(host ?? self.host, agentId: id)
  }

  private func syncHost() {
    guard let host else {
      if let hostId, app.host(hostId) == nil {
        self.hostId = nil
      }
      if placedHostId != nil {
        placedHostId = nil
        draft.projectPath = nil
        draft.agentId = ""
        draft.options = []
      }
      return
    }
    if hostId != host.id { hostId = host.id }
    if Routine.shouldResetPlace(hostId: host.id, isConnected: host.state.isConnected, placedHostId: placedHostId) {
      resetPlace(on: host)
    }
  }

  /// A new routine starts in the host's latest project, with its first agent's own options.
  private func resetPlace(on host: HostModel) {
    placedHostId = host.id
    draft.projectPath = host.projects.max { $0.lastOpenedAt < $1.lastOpenedAt }?.path
    setAgent(RoutineDefaults.agent(host), on: host)
  }

  private func create() {
    guard let host, host.state.isConnected else { return }
    creating = true
    focused = nil
    var draft = draft
    draft.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    draft.prompt = prompt
    draft.schedule = schedule
    Task {
      defer { creating = false }
      do {
        let routine = try await host.client.createRoutine(draft)
        app.requests.routines.put(host.id, routine)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        // The routine's page takes this one's place.
        app.replaceTop(.routine(hostId: host.id, routineId: routine.id))
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}
