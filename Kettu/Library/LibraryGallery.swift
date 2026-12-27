#if DEBUG
  import Foundation
  import KettuKit

  /// The workflow tasks of the demo's computers, one for each place a task can stand: waiting for a
  /// look, running, stopped by a plan limit, merged and cancelled. Debug builds only.
  enum LibraryGallery {
    static func tasks() -> (mac: any HostChannel, box: any HostChannel) {
      let now = Date.now.timeIntervalSince1970 * 1000
      return (channel(mac(now), now: now), channel(box(now), now: now))
    }

    private static let tracker = "/Users/me/Dev/habit-tracker"
    private static let web = "/Users/me/Dev/habits-web"
    private static let minute = 60_000.0
    private static let day = 86_400_000.0

    private struct Job {
      var id: String
      var title: String
      var project = LibraryGallery.tracker
      var steps = LibraryGallery.feature
      var workflow = ("feature-development", "Ship a feature")
      var status = "running"
      /// The step it is at, 1-based, and how that one stands.
      var at: Int
      var state = "done"
      var agents = ["claude-code", "codex"]
      /// Minutes since it started and since anything last happened.
      var began: Double
      var ago: Double
      var pull: Int?
      /// What waits for the person, by the step it is at.
      var need: JSONValue?
      var document: String?
    }

    private static let feature = [
      ("research", "Research"), ("design", "Design"), ("plan", "Plan"), ("build", "Build"),
      ("code-review", "Code review"), ("ship", "Ship"),
    ]
    private static let fix = [("reproduce", "Reproduce"), ("fix", "Fix"), ("check", "Check"), ("ship", "Ship")]

    private static func mac(_ now: Double) -> [Job] {
      [
        Job(
          id: "t-drift", title: "Fix the reminder drift", at: 2, state: "needs_you", began: 55, ago: 6,
          need: ["kind": "review", "stepId": "design", "roundId": "t-drift-design"], document: "Reminder time design"),
        Job(id: "t-groups", title: "Habit groups", at: 4, state: "running", began: 12, ago: 1),
        Job(
          id: "t-presets", title: "Reminder presets", status: "done", at: 6, began: 4 * 1440 + 90, ago: 4 * 1440,
          pull: 204),
        Job(
          id: "t-empty-week", title: "Crash on empty week", steps: fix, workflow: ("bug-fix", "Fix a bug"),
          status: "done", at: 4, began: 6 * 1440 + 40, ago: 6 * 1440, pull: 201),
        Job(
          id: "t-widget", title: "Widget redesign", project: web, status: "cancelled", at: 2, state: "not_reached",
          began: 7 * 1440 + 30, ago: 7 * 1440),
      ]
    }

    private static func box(_ now: Double) -> [Job] {
      [
        Job(
          id: "t-sync", title: "Move to the new sync API", project: "/srv/notes-api", at: 2, state: "waiting",
          agents: ["codex"], began: 180, ago: 70,
          need: [
            "kind": "blocked", "stepId": "design",
            "reason": ["kind": "limit", "agentId": "codex", "resetsAt": .double(now + 95 * minute)],
          ])
      ]
    }

    // MARK: Answers

    private static func channel(_ jobs: [Job], now: Double) -> any HostChannel {
      var answers: [String: JSONValue] = ["tasks.list": .array(jobs.map { .object(summary($0, now)) })]
      for job in jobs { answers["tasks.get#\(job.id)"] = view(job, now) }
      answers["sessions.list"] = .array(
        jobs.flatMap { job in job.steps.prefix(job.at).map { session(job, step: $0, now) } })
      return FixtureChannel(answers: answers, offline: false)
    }

    private static func agent(_ job: Job, _ index: Int) -> String { job.agents[index % job.agents.count] }

    /// When a step began: the time so far split evenly over the steps it reached.
    private static func start(_ job: Job, _ index: Int, _ now: Double) -> Double {
      now - (job.began - (job.began - job.ago) * Double(index) / Double(max(1, job.at))) * minute
    }

    private static func summary(_ job: Job, _ now: Double) -> JSONObject {
      let ended = job.status != "running"
      let steps: [JSONValue] = job.steps.enumerated().map { index, step in
        let state = index + 1 < job.at ? "done" : index + 1 == job.at ? job.state : "not_reached"
        let began = state != "not_reached" && state != "waiting"
        return [
          "id": .string(step.0), "name": .string(step.1), "state": .string(state), "rounds": .int(began ? 1 : 0),
          "agentId": began ? .string(agent(job, index)) : nil,
          "sessionId": began ? .string("s-task-\(job.id)-\(step.0)") : nil,
          "startedAt": began ? .double(start(job, index, now)) : nil,
          "endedAt": state == "done" || state == "needs_you" ? .double(start(job, index + 1, now)) : nil,
        ]
      }
      return [
        "id": .string(job.id), "projectPath": .string(job.project), "title": .string(job.title),
        "workflowId": .string(job.workflow.0), "workflowName": .string(job.workflow.1), "status": .string(job.status),
        "end": job.status == "done" ? "done" : nil, "steps": .array(steps), "at": .int(job.at),
        "needsYou": .bool(job.need != nil), "error": false, "running": .bool(job.state == "running"),
        "branch": .string("kettu/\(job.id.dropFirst(2))"), "worktreePath": nil,
        "agents": .array(job.agents.map(JSONValue.string)), "pinnedAt": nil, "archivedAt": nil, "unread": false,
        "createdAt": .double(now - job.began * minute), "updatedAt": .double(now - job.ago * minute),
        "endedAt": ended ? .double(now - job.ago * minute) : nil,
      ]
    }

    private static func view(_ job: Job, _ now: Double) -> JSONValue {
      var view = summary(job, now)
      view["text"] = .string("\(job.title). Keep the change small and say what you checked.")
      view["pace"] = nil
      view["paceReason"] = nil
      view["workflow"] = [
        "format": 1, "name": .string(job.workflow.1), "description": "From one sentence to a merged pull request.",
        "locales": [:], "sendBackLimit": 3,
        "steps": .array(
          job.steps.enumerated().map { index, step in
            let next = index + 1 < job.steps.count ? job.steps[index + 1].0 : nil
            var outcomes: [JSONValue] = [
              [
                "name": "Done", "to": next.map { [.string($0)] } ?? [], "end": next == nil ? "done" : nil,
                "limit": nil,
              ]
            ]
            if step.0 == "code-review" {
              outcomes.append(["name": "Changes needed", "to": ["build"], "end": nil, "limit": 3])
            }
            return [
              "id": .string(step.0), "name": .string(step.1), "prompt": "Do the step.", "by": "agent",
              "handIn": step.0 == "design" || step.0 == "plan" ? "document" : "note", "outcomes": .array(outcomes),
              "youReview": .bool(step.0 == "design" || step.0 == "plan"), "hint": nil, "reviewOf": [],
              "tools": ["mcp": [], "skills": []],
            ]
          }),
      ]
      view["workflowHash"] = "gallery"
      view["pins"] = [:]
      view["notes"] = []
      view["rounds"] = .array(
        job.steps.enumerated().prefix(job.at).compactMap { index, step in
          let current = index + 1 == job.at
          if current, job.state == "waiting" || job.state == "not_reached" { return nil }
          let state = !current || job.state == "done" ? "done" : job.state == "running" ? "working" : "reviewing"
          let picked: JSONValue =
            index == 0
            ? ["kind": "first"]
            : [
              "kind": "agent", "stepId": .string(job.steps[index - 1].0),
              "roundId": .string("\(job.id)-\(job.steps[index - 1].0)"), "agentId": .string(agent(job, index - 1)),
            ]
          return [
            "id": .string("\(job.id)-\(step.0)"), "stepId": .string(step.0), "n": 1, "state": .string(state),
            "by": ["agentId": .string(agent(job, index)), "model": nil, "effort": nil], "pickedBy": picked,
            "reason": nil, "sessionId": .string("s-task-\(job.id)-\(step.0)"),
            "branch": .string("kettu/\(job.id.dropFirst(2))"), "queuedAt": .double(start(job, index, now)),
            "startedAt": .double(start(job, index, now)),
            "endedAt": state == "working" ? nil : .double(start(job, index + 1, now)),
            "outcome": state == "working" ? nil : "Done",
            "note": state == "working"
              ? nil : .string("Reminders follow the time zone you are in, and move when you travel."),
            "document": step.0 == "design" ? document(job) : .null,
            "sentBack": nil, "stuck": nil, "asking": false, "merge": nil,
          ]
        })
      view["waiting"] =
        job.state == "waiting"
        ? [
          [
            "stepId": .string(job.steps[job.at - 1].0), "since": .double(now - job.ago * minute),
            "blocked": job.need?["reason"] ?? .null, "pick": nil,
          ]
        ] : []
      view["arrows"] = []
      view["needs"] = .array(job.need.map { [$0] } ?? [])
      return .object(view)
    }

    private static func document(_ job: Job) -> JSONValue {
      guard let title = job.document else { return .null }
      return ["artifactId": "art_streaks", "version": 1, "title": .string(title)]
    }

    /// A step's own session, kept off Home, which has sessions of its own in the demo.
    private static func session(_ job: Job, step: (String, String), _ now: Double) -> JSONValue {
      let index = job.steps.firstIndex { $0.0 == step.0 } ?? 0
      let pull: JSONValue? = job.pull.flatMap { number in
        step.0 == "ship"
          ? [
            "number": .int(number), "state": "merged",
            "url": .string("https://github.com/sam/habit-tracker/pull/\(number)"),
          ] : nil
      }
      return [
        "id": .string("s-task-\(job.id)-\(step.0)"), "agentId": .string(agent(job, index)),
        "projectPath": .string(job.project), "scratch": false, "title": .string(step.1), "status": "closed",
        "attention": "none", "permissionCount": 0, "createdAt": .double(start(job, index, now)),
        "updatedAt": .double(start(job, index + 1, now)), "parentId": nil, "origin": "user", "routine": nil,
        "task": nil, "description": nil, "missing": false, "branch": nil, "pr": pull ?? .null, "prs": [],
        "cache": nil, "model": nil, "pinnedAt": nil, "archivedAt": .double(now - job.ago * minute), "plan": nil,
        "turnStartedAt": nil, "activity": nil, "phase": nil, "lastTurn": nil,
      ]
    }
  }
#endif
