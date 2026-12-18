#if DEBUG
  import Foundation
  import KettuKit

  /// Kettu plugins on fixtures, for the Marketplace gallery: three plugins installed on the computer
  /// (one with a held update that asks for more, one added from GitHub and one from a folder, off),
  /// their commands, roles, mention sources and link kinds, listings of kind `agent-plugin` and the
  /// plan a package inspection gives. Debug builds only.
  enum PluginsGallery {
    private static let at: Double = 1_795_300_000_000

    private static func item(_ name: String, _ description: String = "", title: String? = nil) -> JSONValue {
      ["name": .string(name), "title": title.map(JSONValue.string) ?? nil, "description": .string(description)]
    }

    private static func contents(
      name: String, title: String, description: String, version: String, author: String, skills: [JSONValue] = [],
      servers: [JSONValue] = [], commands: [JSONValue] = [], roles: [JSONValue] = [], themes: [JSONValue] = [],
      templates: [JSONValue] = [], script: Bool = false, permissions: [String] = [], settings: [JSONValue] = [],
      mentions: [JSONValue] = [], links: [JSONValue] = [], hooks: Bool = false
    ) -> JSONValue {
      [
        "name": .string(name), "title": .string(title), "description": .string(description),
        "version": .string(version), "author": .string(author), "homepage": "https://kettu.sh",
        "repository": "https://github.com/KettuAI/plugins", "license": "MIT",
        "titles": ["zh-CN": .string(title)], "descriptions": [:], "kettu": ">=0.3.0", "icon": nil,
        "skills": .array(skills), "servers": .array(servers), "commands": .array(commands),
        "roles": .array(roles), "workflows": [], "themes": .array(themes), "templates": .array(templates),
        "script": script ? ["entry": "dist/plugin.js", "api": 1] : nil,
        "permissions": .array(permissions.map(JSONValue.string)), "events": [],
        "settings": .array(settings), "tools": [], "views": [], "mentions": .array(mentions),
        "links": .array(links), "hooks": .bool(hooks), "warnings": [],
      ]
    }

    private static let releaseKit: JSONValue = contents(
      name: "release-kit", title: "Release kit",
      description: "A release checklist, a reviewer role and Linear issues in your messages.", version: "1.2.0",
      author: "kettu-labs",
      skills: [item("changelog", "Write the changelog from merged work")],
      servers: [["name": "linear", "type": "streamable-http", "runs": "https://mcp.linear.app/mcp"]],
      commands: [item("ship", "Run the release checklist"), item("standup", "Summarize yesterday's merges")],
      roles: [item("reviewer", "Reads diffs and finds what breaks", title: "Reviewer")],
      script: true,
      permissions: ["tools", "network:api.linear.app", "prompt.attach", "sessions.content"],
      settings: [
        ["key": "team", "type": "string", "title": "Team key", "default": "ENG"],
        [
          "key": "tracker", "type": "select", "title": "Tracker", "default": "linear",
          "options": [["value": "linear", "title": "Linear"], ["value": "github", "title": "GitHub issues"]],
        ],
        ["key": "notify", "type": "boolean", "title": "Notify when a release ships", "default": true],
        ["key": "token", "type": "secret", "title": "Linear API token"],
      ],
      mentions: [["id": "issues", "title": ["en": "Linear issues"], "icon": "bug"]],
      links: [["id": "issue", "patterns": ["https://linear.app/{team}/issue/{key}/**"], "icon": "bug"]])

    private static let docsStyle: JSONValue = contents(
      name: "docs-style", title: "Docs style", description: "House writing rules, a theme and a README template.",
      version: "0.4.1", author: "lena",
      skills: [item("plain-words", "Rewrites jargon in plain words"), item("headings", "Fixes heading levels")],
      themes: [item("paper", "A warm paper theme", title: "Paper")],
      templates: [item("readme", "A README with the sections people look for", title: "README")])

    private static let myChecks: JSONValue = contents(
      name: "my-checks", title: "My checks", description: "Pre-push checks I am writing.", version: "0.1.0",
      author: "sam", commands: [item("check", "Run my checks")], script: true, permissions: ["tools"])

    private static func installed(
      _ id: String, source: JSONValue, contents: JSONValue, enabled: Bool = true, origin: String? = nil,
      development: Bool = false, held: JSONValue? = nil, previous: JSONValue? = nil, values: JSONValue = [:],
      state: String? = nil
    ) -> JSONValue {
      [
        "id": .string(id), "source": source, "development": .bool(development), "enabled": .bool(enabled),
        "installedAt": .double(at - 86_400_000 * 9), "updatedAt": .double(at - 86_400_000 * 2),
        "revision": contents["version"] ?? nil, "origin": origin.map(JSONValue.string) ?? nil,
        "contents": contents,
        "kept": [
          "skills": id == "p0123456789ab" ? ["plugin:p0123456789ab:changelog"] : [],
          "servers": id == "p0123456789ab" ? ["plugin:p0123456789ab:linear"] : [], "workflows": [],
        ],
        "previous": previous ?? nil, "held": held ?? nil, "updateError": nil, "values": values, "secretsSet": [],
        "scriptState": state.map(JSONValue.string) ?? nil,
      ]
    }

    private static var plugins: [JSONValue] {
      [
        installed(
          "p0123456789ab", source: ["kind": "kettu", "id": "relkit8abc"], contents: releaseKit,
          origin: "@kettu-labs/release-kit",
          held: [
            "version": "1.3.0", "revision": "1.3.0", "script": true, "permissions": ["requests.answer"],
            "declared": ["tools", "network:api.linear.app", "prompt.attach", "sessions.content", "requests.answer"],
            "foundAt": .double(at - 3_600_000),
          ],
          previous: ["version": "1.1.0", "revision": "1.1.0"],
          values: ["team": "ENG", "tracker": "linear", "notify": true], state: "idle"),
        installed(
          "p1123456789ab", source: ["kind": "github", "url": "https://github.com/lena/docs-style"],
          contents: docsStyle, values: [:]),
        installed(
          "p2123456789ab", source: ["kind": "local", "path": "/Users/me/Dev/my-checks"], contents: myChecks,
          enabled: false, development: true),
      ]
    }

    private static let source: JSONValue = [
      "pluginId": "p0123456789ab", "name": "release-kit", "title": "Release kit", "icon": nil,
      "mentions": [["id": "issues", "title": ["en": "Linear issues"], "icon": "bug"]],
      "links": [["id": "issue", "patterns": ["https://linear.app/{team}/issue/{key}/**"], "icon": "bug"]],
    ]

    private static let origin: JSONValue = [
      "kind": "plugin", "id": "p0123456789ab", "name": "release-kit", "title": "Release kit",
    ]

    private static let standupBot: JSONValue = contents(
      name: "standup-bot", title: "Standup bot", description: "Posts a standup to the team's channel each morning.",
      version: "0.9.0", author: "noor",
      commands: [item("standup", "Draft today's standup")], roles: [item("scribe", "Keeps the notes", title: "Scribe")],
      script: true,
      permissions: ["sessions.summary", "sessions.content", "requests.answer", "network:hooks.slack.com"])

    /// The listings of kind `agent-plugin`, with what each holds.
    private static let listings:
      [(
        id: String, handle: String, slug: String, name: String, about: String,
        installs: Int, official: Bool, adds: JSONValue
      )] = [
        (
          "relkit8abc", "kettu-labs", "release-kit", "Release kit",
          "A release checklist, a reviewer role and Linear issues in your messages.", 2410, true,
          [
            ["label": "skills", "items": ["changelog"]], ["label": "servers", "items": ["linear"]],
            ["label": "commands", "items": ["ship", "standup"]], ["label": "roles", "items": ["reviewer"]],
            ["label": "script", "items": ["dist/plugin.js"]],
          ]
        ),
        (
          "docsty7def", "lena", "docs-style", "Docs style", "House writing rules, a theme and a README template.", 530,
          false,
          [
            ["label": "skills", "items": ["plain-words", "headings"]], ["label": "themes", "items": ["paper"]],
            ["label": "templates", "items": ["readme"]],
          ]
        ),
        (
          "standup4jk", "noor", "standup-bot", "Standup bot", "Posts a standup to the team's channel each morning.", 96,
          false,
          [
            ["label": "commands", "items": ["standup"]], ["label": "roles", "items": ["scribe"]],
            ["label": "script", "items": ["dist/plugin.js"]],
          ]
        ),
      ]

    private static func listing(
      _ found: (
        id: String, handle: String, slug: String, name: String, about: String,
        installs: Int, official: Bool, adds: JSONValue
      )
    ) -> JSONValue {
      [
        "id": .string(found.id), "handle": .string(found.handle), "slug": .string(found.slug),
        "name": .string(found.name), "kind": "agent-plugin", "harness": nil, "description": .string(found.about),
        "about": nil, "visibility": "public", "version": "1.2.0", "versions": ["1.1.0", "1.2.0"],
        "installs": .int(found.installs), "updatedAt": "2026-11-20T09:00:00Z", "mine": false,
        "official": .bool(found.official), "adds": found.adds,
      ]
    }

    /// The fixture's answers for the plugin requests and the Marketplace's plugin listings.
    static func answers(into answers: inout [String: JSONValue]) {
      answers["plugins.list"] = ["plugins": .array(plugins)]
      answers["plugins.refs"] = ["plugins": [source]]
      answers["commands.list"] = [
        "commands": [
          ["name": "ship", "description": "Run the release checklist", "inputHint": "<version>", "origin": origin],
          ["name": "standup", "description": "Summarize yesterday's merges", "origin": origin],
          ["name": "tidy-notes", "description": "Rewrite my scratch notes", "origin": ["kind": "user"]],
        ]
      ]
      answers["roles.list"] = [
        "roles": [
          [
            "ref": "release-kit:reviewer", "title": "Reviewer", "description": "Reads diffs and finds what breaks",
            "suggests": ["agent": "claude-code", "model": "Opus"], "origin": origin,
          ],
          [
            "ref": "scribe", "title": "Scribe", "description": "Keeps the notes", "suggests": [:],
            "origin": ["kind": "user"],
          ],
        ]
      ]
      answers["plugins.mentionSearch"] = [
        "ok": true,
        "items": [
          ["id": "ENG-41", "title": "Fix the login loop", "subtitle": "Mira · Sprint 12", "end": "Open"],
          ["id": "ENG-47", "title": "Retry the push on a 502", "subtitle": "Sam", "end": "In review"],
          ["id": "ENG-52", "title": "Release notes skip empty areas", "end": "Done"],
        ],
      ]
      answers["plugins.linkCard"] = [
        "ok": true,
        "card": [
          "label": "ENG-41", "title": "Fix the login loop", "subtitle": "Sprint 12 · Backend",
          "icon": "bug", "badges": [["text": "In progress", "tone": "info"], ["text": "High", "tone": "danger"]],
          "fields": [
            ["label": "Owner", "value": "Mira"], ["label": "Due", "value": "Nov 28"],
            ["label": "Branch", "value": "fix/eng-41-login-loop", "mono": true],
          ],
          "body": "Signing in twice in a row sends the user back to the login page until the cookie is cleared.",
        ],
      ]
      answers["plugins.inspect"] = [
        "token": "g-plugin-token", "source": ["kind": "kettu", "id": "standup4jk"], "contents": standupBot,
        "replaces": nil, "blocked": nil,
      ]
      answers["plugins.discard"] = .null
      answers["plugins.install"] = plugins[1]
      answers["plugins.setEnabled"] = plugins[0]
      answers["plugins.setSetting"] = plugins[0]
      answers["plugins.setSecret"] = plugins[0]
      answers["plugins.setChannelKinds"] = plugins[0]
      answers["plugins.setToolAgents"] = plugins[0]
      answers["plugins.reload"] = plugins[0]
      answers["plugins.checkUpdates"] = ["plugins": .array(plugins)]
      answers["plugins.applyUpdate"] = plugins[0]
      answers["plugins.declineUpdate"] = plugins[0]
      answers["plugins.rollBack"] = plugins[0]
      answers["market.communityInstalled"] = [
        "standings": [
          "relkit8abc": ["state": "listed", "current": "1.2.0", "versions": ["1.1.0", "1.2.0", "1.3.0"]],
          "docsty7def": ["state": "listed", "current": "0.4.1", "versions": ["0.4.1"]],
        ]
      ]
      for found in listings {
        answers["market.communityListing#\(found.id)"] = [
          "state": "listed", "listing": listing(found), "server": nil, "bundle": nil,
        ]
      }
      if case .object(var community)? = answers["market.community"], case .array(let items)? = community["items"] {
        community["items"] = .array(items + listings.map(listing))
        answers["market.community"] = .object(community)
      }
    }

    /// The session the plugin thread gallery opens: a message from a command and one with attached
    /// items, a plugin's denial, a plugin's tool, and a reply that links an issue.
    static func threadEntries(now: Double) -> [JSONValue] {
      [
        [
          "kind": "user", "id": "u-ship",
          "content": [
            [
              "type": "text", "text": "/ship 1.2 and check @ENG-41 first",
              "command": [
                "name": "ship", "origin": origin,
                "sent":
                  "Run the release checklist for 1.2: tag it, write the changelog and open the release PR. Check ENG-41 first.",
              ],
            ],
            [
              "type": "ref",
              "ref": [
                "kind": "plugin", "pluginId": "p0123456789ab", "source": "issues", "item": "ENG-41", "word": "ENG-41",
                "name": "Fix the login loop",
              ],
            ],
          ],
          "attached": [
            [
              "pluginId": "p0123456789ab", "plugin": "Release kit",
              "items": [
                [
                  "title": "ENG-41",
                  "text": "Fix the login loop. Signing in twice sends the user back to the login page.",
                ]
              ],
            ]
          ],
          "at": .double(now - 90_000),
        ],
        [
          "kind": "tool", "id": "t-plugin", "title": "mcp__kettu__release_kit__summary", "toolKind": "other",
          "status": "completed", "content": [], "locations": [], "permission": nil, "permissionResult": nil,
          "rawInput": nil,
        ],
        [
          "kind": "plugin_denial", "id": "d-force", "pluginId": "p0123456789ab", "plugin": "Release kit",
          "request": "git push --force origin main", "reason": "Force pushes to main need you.", "after": "t-plugin",
        ],
        [
          "kind": "agent", "id": "a-1",
          "markdown":
            "The push was held back, so I tagged the release locally. ENG-41 is still open: https://linear.app/eng/issue/ENG-41/fix-the-login-loop",
          "attachments": [], "streaming": false, "at": .double(now - 30_000),
        ],
      ]
    }
  }
#endif
