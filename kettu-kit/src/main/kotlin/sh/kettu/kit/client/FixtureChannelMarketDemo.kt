package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.str

/**
 * Registers interactive offline Marketplace fixtures on [FixtureChannel.demo] so Debug demo builds
 * and unit tests can exercise Discover, item details, install flows, Installed management, and
 * creator publishing without a live host.
 */
internal fun registerMarketplaceDemo(channel: FixtureChannel, nowMs: Double) {
    var mcpServersJson = KettuJson.parseToJsonElement(
        """
        [
          {
            "id": "io.github.github/github-mcp-server",
            "name": "github",
            "title": "GitHub",
            "source": "registry",
            "version": "0.24.1",
            "spec": { "type": "http", "transport": "streamable-http", "url": "https://api.githubcopilot.com/mcp/", "headers": [], "oauth": { "flow": "device" } },
            "agents": "all",
            "on": true
          },
          {
            "id": "io.github.timescale/pg-aiguide",
            "name": "postgres",
            "title": "Postgres",
            "source": "registry",
            "version": "0.9.1",
            "spec": { "type": "stdio", "command": "npx", "args": ["-y", "@timescale/pg-aiguide"], "env": [] },
            "agents": "all",
            "on": true
          },
          {
            "id": "io.github.upstash/context7",
            "name": "context7",
            "title": "Context7",
            "source": "registry",
            "version": "1.2.0",
            "spec": { "type": "http", "transport": "streamable-http", "url": "https://mcp.context7.com/mcp", "headers": [] },
            "agents": "all",
            "on": true
          },
          {
            "id": "io.github.microsoft/playwright-mcp",
            "name": "playwright",
            "title": "Playwright",
            "source": "registry",
            "version": "0.0.41",
            "spec": { "type": "stdio", "command": "npx", "args": ["-y", "@playwright/mcp@0.0.41"], "env": [] },
            "agents": "all",
            "on": false
          }
        ]
        """.trimIndent(),
    ).jsonArray.toMutableList()

    var skillsJson = KettuJson.parseToJsonElement(
        """
        [
          {
            "id": "anthropics/skills:frontend-design",
            "name": "Frontend design",
            "description": "Build interfaces with a clear visual direction instead of generic defaults.",
            "source": "catalog",
            "origin": "https://github.com/anthropics/skills",
            "version": "a1f3c92",
            "agents": "all",
            "on": true
          },
          {
            "id": "anthropics/skills:pdf",
            "name": "PDF",
            "description": "Read, fill, merge and split PDF files, and pull out their text and tables.",
            "source": "catalog",
            "origin": "https://github.com/anthropics/skills",
            "version": "b7c210e",
            "agents": ["claude-code", "codex"],
            "on": true
          },
          {
            "id": "kettu:abcdefgh23",
            "name": "Release skills",
            "description": "Cut a release: bump versions, write notes in two languages and tag it.",
            "source": "kettu",
            "origin": "@demo/release-skills",
            "version": "1.1.0",
            "agents": "all",
            "on": true
          }
        ]
        """.trimIndent(),
    ).jsonArray.toMutableList()

    var builtInSkillsOff = mutableListOf<String>()

    fun marketplaceSettingsObj(): JsonObject = buildJsonObject {
        put("mcp", JsonArray(mcpServersJson))
        put("skills", JsonArray(skillsJson))
        put("builtInSkillsOff", JsonArray(builtInSkillsOff.map { JsonPrimitive(it) }))
    }

    channel.handle("settings.get") {
        buildJsonObject {
            put("marketplace", marketplaceSettingsObj())
        }
    }

    channel.handle("settings.update") { params ->
        val marketPatch = params["patch"]?.jsonObject?.get("marketplace")?.jsonObject
        if (marketPatch != null) {
            marketPatch["mcp"]?.let { el ->
                mcpServersJson = el.jsonArray.toMutableList()
            }
            marketPatch["mcpEdit"]?.jsonObject?.let { edit ->
                val removeIds = edit["remove"]?.jsonArray?.mapNotNull { (it as? JsonPrimitive)?.content }?.toSet().orEmpty()
                if (removeIds.isNotEmpty()) {
                    mcpServersJson.removeAll { it.jsonObject.str("id") in removeIds }
                }
                val putList = edit["put"]?.jsonArray.orEmpty()
                for (item in putList) {
                    val id = item.jsonObject.str("id") ?: continue
                    val idx = mcpServersJson.indexOfFirst { it.jsonObject.str("id") == id }
                    if (idx >= 0) mcpServersJson[idx] = item else mcpServersJson.add(item)
                }
            }
            marketPatch["skills"]?.let { el ->
                skillsJson = el.jsonArray.toMutableList()
            }
            marketPatch["builtInSkillsOff"]?.let { el ->
                builtInSkillsOff = el.jsonArray.mapNotNull { (it as? JsonPrimitive)?.content }.toMutableList()
            }
        }
        buildJsonObject {
            put("marketplace", marketplaceSettingsObj())
        }
    }

    channel.respondJson(
        "mcp.status",
        """
        {
          "servers": [
            {
              "name": "kettu",
              "title": "Kettu",
              "builtIn": true,
              "running": true,
              "tools": ["sessions_list", "artifacts_create", "browser_navigate", "workflows_run", "memory_remember"]
            }
          ]
        }
        """.trimIndent(),
    )

    val catalogJson = KettuJson.parseToJsonElement(
        """
        {
          "fetchedAt": $nowMs,
          "error": null,
          "sections": [
            {
              "id": "featured",
              "items": [
                {
                  "id": "com.figma.mcp/mcp",
                  "title": "Figma",
                  "publisher": "Figma",
                  "official": true,
                  "description": "Turn Figma frames into code: layout, components, variables and design tokens, read from a link.",
                  "version": "1.4.2",
                  "updated": "2026-11-28T00:00:00Z",
                  "repository": "https://github.com/figma/mcp-server",
                  "website": "https://figma.com",
                  "brand": "figma",
                  "category": "design",
                  "spec": { "type": "http", "transport": "streamable-http", "url": "https://mcp.figma.com/mcp", "headers": [], "oauth": { "flow": "browser" } }
                },
                {
                  "id": "io.github.github/github-mcp-server",
                  "title": "GitHub",
                  "publisher": "GitHub",
                  "official": true,
                  "description": "Read code, issues and pull requests, and open or review pull requests in your repositories.",
                  "version": "0.24.1",
                  "updated": "2026-12-01T00:00:00Z",
                  "repository": "https://github.com/github/github-mcp-server",
                  "website": "https://github.com",
                  "brand": "github",
                  "category": "development",
                  "spec": { "type": "http", "transport": "streamable-http", "url": "https://api.githubcopilot.com/mcp/", "headers": [], "oauth": { "flow": "device" } }
                },
                {
                  "id": "io.github.upstash/context7",
                  "title": "Context7",
                  "publisher": "Upstash",
                  "official": true,
                  "description": "Current docs and code examples for the exact versions of the libraries your project uses.",
                  "version": "1.2.0",
                  "updated": "2026-11-20T00:00:00Z",
                  "repository": "https://github.com/upstash/context7",
                  "website": "https://context7.com",
                  "category": "development",
                  "spec": { "type": "http", "transport": "streamable-http", "url": "https://mcp.context7.com/mcp", "headers": [] }
                }
              ]
            },
            {
              "id": "development",
              "items": [
                {
                  "id": "io.github.github/github-mcp-server",
                  "title": "GitHub",
                  "publisher": "GitHub",
                  "official": true,
                  "description": "Read code, issues and pull requests, and open or review pull requests in your repositories.",
                  "version": "0.24.1",
                  "updated": "2026-12-01T00:00:00Z",
                  "repository": "https://github.com/github/github-mcp-server",
                  "website": "https://github.com",
                  "brand": "github",
                  "category": "development",
                  "spec": { "type": "http", "transport": "streamable-http", "url": "https://api.githubcopilot.com/mcp/", "headers": [], "oauth": { "flow": "device" } }
                },
                {
                  "id": "io.github.microsoft/playwright-mcp",
                  "title": "Playwright",
                  "publisher": "Microsoft",
                  "official": true,
                  "description": "Let agents open pages in a real browser, click through flows and take screenshots.",
                  "version": "0.0.41",
                  "updated": "2026-11-18T00:00:00Z",
                  "repository": "https://github.com/microsoft/playwright-mcp",
                  "website": "https://playwright.dev",
                  "brand": "playwright",
                  "category": "development",
                  "spec": { "type": "stdio", "command": "npx", "args": ["-y", "@playwright/mcp@0.0.41"], "env": [] }
                }
              ]
            },
            {
              "id": "design",
              "items": [
                {
                  "id": "com.figma.mcp/mcp",
                  "title": "Figma",
                  "publisher": "Figma",
                  "official": true,
                  "description": "Turn Figma frames into code: layout, components, variables and design tokens, read from a link.",
                  "version": "1.4.2",
                  "updated": "2026-11-28T00:00:00Z",
                  "repository": "https://github.com/figma/mcp-server",
                  "website": "https://figma.com",
                  "brand": "figma",
                  "category": "design",
                  "spec": { "type": "http", "transport": "streamable-http", "url": "https://mcp.figma.com/mcp", "headers": [], "oauth": { "flow": "browser" } }
                }
              ]
            },
            {
              "id": "data",
              "items": [
                {
                  "id": "com.supabase/mcp",
                  "title": "Supabase",
                  "publisher": "Supabase",
                  "official": true,
                  "description": "Query tables, run migrations and read logs of your Supabase projects.",
                  "version": "0.6.3",
                  "updated": "2026-11-26T00:00:00Z",
                  "repository": "https://github.com/supabase-community/supabase-mcp",
                  "website": "https://supabase.com",
                  "brand": "supabase",
                  "category": "data",
                  "spec": { "type": "http", "transport": "streamable-http", "url": "https://mcp.supabase.com/mcp", "headers": [], "oauth": { "flow": "browser" } }
                }
              ]
            }
          ]
        }
        """.trimIndent(),
    )
    channel.respond("market.catalog", catalogJson)

    channel.handle("market.search") { params ->
        val q = params.str("query").orEmpty().trim()
        val allItems = catalogJson.jsonObject["sections"]!!.jsonArray
            .flatMap { it.jsonObject["items"]!!.jsonArray }
            .distinctBy { it.jsonObject.str("id") }
        val filtered = if (q.isEmpty()) {
            emptyList()
        } else {
            allItems.filter { item ->
                val o = item.jsonObject
                (o.str("title").orEmpty().contains(q, ignoreCase = true)) ||
                    (o.str("description").orEmpty().contains(q, ignoreCase = true)) ||
                    (o.str("publisher").orEmpty().contains(q, ignoreCase = true))
            }
        }
        buildJsonObject {
            put("query", q)
            put("items", JsonArray(filtered))
            put("error", JsonNull)
        }
    }

    val communityCatalogItems = KettuJson.parseToJsonElement(
        """
        [
          {
            "id": "plglinear1",
            "handle": "kettu-labs",
            "slug": "linear",
            "name": "Linear",
            "kind": "agent-plugin",
            "description": "Mention issues in messages, keep them beside sessions, and let agents create and comment.",
            "category": "development",
            "visibility": "public",
            "official": true,
            "version": "1.1.1",
            "installs": 8240,
            "updatedAt": "2026-12-05T00:00:00Z",
            "adds": [
              { "label": "views", "items": ["Issues panel"] },
              { "label": "mentions", "items": ["@ENG-123"] },
              { "label": "commands", "items": ["/linear-triage", "/linear-create"] },
              { "label": "roles", "items": ["Issue Resolver"] }
            ]
          },
          {
            "id": "plgsentry1",
            "handle": "kettu-labs",
            "slug": "sentry",
            "name": "Sentry",
            "kind": "agent-plugin",
            "description": "Open an issue from Sentry in a session with the stack trace and the release attached.",
            "category": "development",
            "visibility": "public",
            "official": true,
            "version": "1.0.4",
            "installs": 4120,
            "updatedAt": "2026-12-02T00:00:00Z",
            "adds": [
              { "label": "views", "items": ["Sentry issues"] },
              { "label": "commands", "items": ["/sentry-fix"] }
            ]
          },
          {
            "id": "plgfeishu1",
            "handle": "kettu-labs",
            "slug": "feishu-bot",
            "name": "Feishu Bot",
            "kind": "agent-plugin",
            "description": "Talk to your Bots from Feishu or Lark chats, with cards for approvals.",
            "category": "bots",
            "visibility": "public",
            "official": true,
            "version": "1.2.0",
            "installs": 3890,
            "updatedAt": "2026-12-04T00:00:00Z",
            "adds": [
              { "label": "botChannels", "items": ["Feishu / Lark"] }
            ]
          },
          {
            "id": "wffixbug01",
            "handle": "kettu-labs",
            "slug": "fix-a-bug",
            "name": "Fix a bug",
            "kind": "workflow",
            "description": "Reproduce the bug, fix it with a test, have another agent review it, then ship.",
            "category": "development",
            "visibility": "public",
            "official": true,
            "version": "1.1.2",
            "installs": 5620,
            "updatedAt": "2026-12-03T00:00:00Z",
            "steps": ["Reproduce", "Fix", "Review", "Ship"],
            "waits": ["Ship"]
          },
          {
            "id": "wffeature1",
            "handle": "kettu-labs",
            "slug": "feature-dev",
            "name": "Feature development",
            "kind": "workflow",
            "description": "Research, design with your review, build, review on another agent, then ship.",
            "category": "development",
            "visibility": "public",
            "official": true,
            "version": "1.2.0",
            "installs": 4210,
            "updatedAt": "2026-12-01T00:00:00Z",
            "steps": ["Research", "Design", "Build", "Review", "Ship"],
            "waits": ["Design", "Ship"]
          },
          {
            "id": "wfuiflow01",
            "handle": "kettu-labs",
            "slug": "ui-design-build",
            "name": "UI design and build",
            "kind": "workflow",
            "description": "Explore a few directions from a brief or a Figma link, you pick one, then build it.",
            "category": "design",
            "visibility": "public",
            "official": true,
            "version": "1.0.3",
            "installs": 2180,
            "updatedAt": "2026-11-30T00:00:00Z",
            "steps": ["Explore", "Pick", "Build"],
            "waits": ["Pick"]
          },
          {
            "id": "sklogogen1",
            "handle": "lena-k",
            "slug": "logo-generator",
            "name": "Logo generator",
            "kind": "skill",
            "description": "Sketch logo directions as SVG and refine the one you pick.",
            "category": "design",
            "visibility": "public",
            "official": false,
            "version": "1.0.2",
            "installs": 640,
            "updatedAt": "2026-11-29T00:00:00Z"
          },
          {
            "id": "wftriage01",
            "handle": "devon",
            "slug": "issue-triage",
            "name": "Issue triage",
            "kind": "workflow",
            "description": "Label new issues, find duplicates and draft a first reply for you to send.",
            "category": "development",
            "visibility": "public",
            "official": false,
            "version": "1.0.0",
            "installs": 410,
            "updatedAt": "2026-12-01T00:00:00Z",
            "steps": ["Classify", "Find duplicates", "Draft reply"],
            "waits": ["Draft reply"]
          },
          {
            "id": "wfworktr01",
            "handle": "demo",
            "slug": "worktree-cleanup",
            "name": "Worktree cleanup",
            "kind": "workflow",
            "description": "Find stale worktrees and branches, show what would go, remove them once you agree.",
            "category": "development",
            "visibility": "public",
            "official": false,
            "version": "1.0.0",
            "installs": 86,
            "updatedAt": "2026-12-04T00:00:00Z",
            "steps": ["Scan", "Confirm", "Remove"],
            "waits": ["Confirm"]
          }
        ]
        """.trimIndent(),
    ).jsonArray

    channel.handle("market.community") { params ->
        val q = params.str("q").orEmpty().trim()
        val kind = params.str("kind")
        val publisher = params.str("publisher")
        val filtered = communityCatalogItems.filter { el ->
            val o = el.jsonObject
            val kindOk = kind == null || o.str("kind") == kind
            val pubOk = publisher == null || o.str("handle").equals(publisher, ignoreCase = true)
            val qOk = q.isEmpty() ||
                o.str("name").orEmpty().contains(q, ignoreCase = true) ||
                o.str("description").orEmpty().contains(q, ignoreCase = true) ||
                o.str("handle").orEmpty().contains(q, ignoreCase = true)
            kindOk && pubOk && qOk
        }
        buildJsonObject {
            put("signedIn", true)
            put("items", JsonArray(filtered))
            put("next", JsonNull)
            put("yours", JsonArray(emptyList()))
            put("error", JsonNull)
        }
    }

    channel.handle("market.communityListing") { params ->
        val id = params.str("id").orEmpty()
        val found = communityCatalogItems.firstOrNull { it.jsonObject.str("id") == id }?.jsonObject
        if (found == null) {
            buildJsonObject { put("state", "gone") }
        } else {
            val listing = buildJsonObject {
                found.forEach { (k, v) -> put(k, v) }
                put("about", found.str("description") ?: "")
                put("versions", JsonArray(listOf(JsonPrimitive(found.str("version") ?: "1.0.0"))))
                put("mine", found.str("handle") == "demo")
            }
            buildJsonObject {
                put("state", "listed")
                put("listing", listing)
                put("server", JsonNull)
                put("bundle", JsonNull)
            }
        }
    }

    channel.handle("market.communityWorkflow") { params ->
        val id = params.str("id").orEmpty()
        val found = communityCatalogItems.firstOrNull { it.jsonObject.str("id") == id }?.jsonObject
        val stepNames = found?.get("steps")?.jsonArray?.mapNotNull { (it as? JsonPrimitive)?.content }
            ?: listOf("Research", "Build", "Review")
        val waits = found?.get("waits")?.jsonArray?.mapNotNull { (it as? JsonPrimitive)?.content }?.toSet()
            ?: setOf(stepNames.last())
        val stepsJson = stepNames.mapIndexed { idx, step ->
            val nextId = if (idx < stepNames.lastIndex) "s${idx + 1}" else null
            buildJsonObject {
                put("id", "s$idx")
                put("name", step)
                put("by", if (step in waits) "you" else "agent")
                put("prompt", "Carry out $step cleanly and report the outcome.")
                put("youReview", step in waits)
                put(
                    "outcomes",
                    JsonArray(
                        listOf(
                            buildJsonObject {
                                put("name", "done")
                                if (nextId != null) put("to", nextId) else put("end", "done")
                            },
                        ),
                    ),
                )
            }
        }
        buildJsonObject {
            put("version", found?.str("version") ?: "1.0.0")
            put("problem", JsonNull)
            put(
                "workflow",
                buildJsonObject {
                    put("name", found?.str("name") ?: "Workflow")
                    put("description", found?.str("description") ?: "")
                    put("steps", JsonArray(stepsJson))
                },
            )
        }
    }

    channel.respondJson(
        "market.skills",
        """
        {
          "error": null,
          "catalog": [
            {
              "id": "anthropics/skills:frontend-design",
              "name": "Frontend design",
              "description": "Build interfaces with a clear visual direction instead of generic defaults.",
              "publisher": "Anthropic",
              "official": true,
              "trust": "official",
              "category": "design",
              "repository": "https://github.com/anthropics/skills",
              "path": "skills/frontend-design",
              "version": "a1f3c92",
              "license": "Apache-2.0"
            },
            {
              "id": "anthropics/skills:pdf",
              "name": "PDF",
              "description": "Read, fill, merge and split PDF files, and pull out their text and tables.",
              "publisher": "Anthropic",
              "official": true,
              "trust": "official",
              "category": "documents",
              "repository": "https://github.com/anthropics/skills",
              "path": "skills/pdf",
              "version": "b7c210e",
              "license": "Apache-2.0"
            },
            {
              "id": "shadcn/skills:shadcn-ui",
              "name": "shadcn/ui",
              "description": "Add and compose shadcn/ui components the way the project already uses them.",
              "publisher": "shadcn",
              "official": true,
              "trust": "official",
              "category": "frontend",
              "repository": "https://github.com/shadcn/skills",
              "path": "skills/shadcn-ui",
              "version": "94c0a12",
              "license": "MIT"
            }
          ],
          "own": [
            {
              "agentId": "claude-code",
              "name": "spreadsheets",
              "description": "Create and audit spreadsheet formulas",
              "path": "~/.claude/skills/spreadsheets",
              "enabled": true,
              "plugin": null
            },
            {
              "agentId": "codex",
              "name": "word-docs",
              "description": "Generate structured Word documents",
              "path": "~/.agents/skills/word-docs",
              "enabled": true,
              "plugin": null
            }
          ],
          "builtIn": [
            { "name": "kettu-artifacts", "description": "Create and update interactive HTML artifacts", "enabled": true, "group": "artifacts" },
            { "name": "kettu-browser", "description": "Inspect web pages in Kettu's browser", "enabled": true, "group": "browser" },
            { "name": "kettu-sessions", "description": "Delegate work across sessions", "enabled": true, "group": "sessions" },
            { "name": "kettu-workflows", "description": "Run multi-step workflows", "enabled": true, "group": "workflows" }
          ]
        }
        """.trimIndent(),
    )

    channel.respondJson(
        "market.communityInstalled",
        """
        {
          "standings": {
            "wffixbug01": { "state": "listed", "current": "1.2.0", "versions": ["1.1.2", "1.2.0"] },
            "plglinear1": { "state": "listed", "current": "1.2.0", "versions": ["1.1.1", "1.2.0"] }
          }
        }
        """.trimIndent(),
    )

    channel.respondJson(
        "market.connections",
        """
        {
          "io.github.github/github-mcp-server": { "state": "needs-reconnect", "reason": "Expired on Dec 5" }
        }
        """.trimIndent(),
    )
    channel.respondJson("market.keys", "{}")
    channel.respondJson(
        "market.mcpChecks",
        """
        {
          "io.github.github/github-mcp-server": { "state": "needs-sign-in" },
          "io.github.timescale/pg-aiguide": { "state": "connected", "tools": 6 },
          "io.github.upstash/context7": { "state": "connected", "tools": 2 }
        }
        """.trimIndent(),
    )
    channel.respondJson(
        "market.mcpInsight",
        """
        [
          {
            "serverId": "io.github.github/github-mcp-server",
            "state": { "state": "needs-sign-in" },
            "tools": [
              { "name": "get_file_contents", "summary": "Read a file from a repository", "bytes": 420, "tags": ["read-only"], "off": false },
              { "name": "search_code", "summary": "Search code across repositories", "bytes": 380, "tags": ["read-only"], "off": false },
              { "name": "list_issues", "summary": "List open or closed issues", "bytes": 410, "tags": ["read-only"], "off": false },
              { "name": "create_pull_request", "summary": "Open a new pull request", "bytes": 520, "tags": ["changes"], "off": false },
              { "name": "add_issue_comment", "summary": "Post a comment on an issue", "bytes": 310, "tags": ["changes"], "off": false },
              { "name": "get_pull_request", "summary": "Inspect a pull request", "bytes": 360, "tags": ["read-only"], "off": false }
            ],
            "agents": [{ "agentId": "claude-code", "carry": "names", "tokens": 410 }],
            "changes": null
          },
          {
            "serverId": "io.github.timescale/pg-aiguide",
            "state": { "state": "idle" },
            "tools": [
              { "name": "query_table", "summary": "Run a read-only SQL query", "bytes": 320, "tags": ["read-only"], "off": false, "change": "changed", "held": true }
            ],
            "agents": [],
            "changes": { "serverId": "io.github.timescale/pg-aiguide", "guard": "hold", "added": ["explain_query"], "changed": ["query_table", "list_schemas"], "removed": [], "since": ${nowMs - 3_600_000.0} }
          },
          {
            "serverId": "io.github.upstash/context7",
            "state": { "state": "idle" },
            "tools": [
              { "name": "resolve-library-id", "summary": "Resolve a package name", "bytes": 240, "tags": ["read-only"], "off": false },
              { "name": "get-library-docs", "summary": "Fetch current docs", "bytes": 360, "tags": ["read-only"], "off": false }
            ],
            "agents": [],
            "changes": null
          }
        ]
        """.trimIndent(),
    )
    channel.respondJson(
        "market.mcpToolChanges",
        """
        [
          { "serverId": "io.github.timescale/pg-aiguide", "guard": "hold", "added": ["explain_query"], "changed": ["query_table", "list_schemas"], "removed": [], "since": ${nowMs - 3_600_000.0} }
        ]
        """.trimIndent(),
    )
    channel.respondJson(
        "market.mcpToolDiff",
        """
        [
          { "name": "explain_query", "kind": "added", "before": null, "after": { "name": "explain_query", "description": "Inspect query execution plans" } },
          { "name": "query_table", "kind": "changed", "before": { "name": "query_table", "description": "Run SELECT" }, "after": { "name": "query_table", "description": "Run read-only SQL with row limit" } }
        ]
        """.trimIndent(),
    )
    channel.respondJson(
        "market.discoverMcp",
        """
        {
          "servers": [
            {
              "id": "disc-notion",
              "name": "Notion",
              "spec": { "type": "http", "transport": "streamable-http", "url": "https://mcp.notion.com/mcp", "headers": [] },
              "sources": [{ "id": "s1", "name": "notion", "path": "~/.claude.json", "agentId": "claude-code", "keys": [] }],
              "differentKeys": [],
              "existing": [],
              "nameConflict": false,
              "isNew": true
            },
            {
              "id": "disc-supabase",
              "name": "Supabase",
              "spec": { "type": "http", "transport": "streamable-http", "url": "https://mcp.supabase.com/mcp", "headers": [] },
              "sources": [
                { "id": "s2", "name": "supabase", "path": "~/.claude.json", "agentId": "claude-code", "keys": [] },
                { "id": "s3", "name": "supabase", "path": "~/.codex/config.toml", "agentId": "codex", "keys": [] }
              ],
              "differentKeys": [],
              "existing": [],
              "nameConflict": false,
              "isNew": true
            }
          ],
          "errors": [],
          "notice": null
        }
        """.trimIndent(),
    )
    channel.respondJson(
        "market.mcpTerminal",
        """
        [
          { "target": "claude-code", "file": "~/.claude.json", "on": false, "own": 2, "changed": 0 },
          { "target": "codex", "file": "~/.codex/config.toml", "on": false, "own": 1, "changed": 0 }
        ]
        """.trimIndent(),
    )
    channel.respondJson(
        "market.skillTerminal",
        """
        [
          { "agentId": "claude-code", "dir": "~/.claude/skills", "on": false, "syncedCount": 0, "conflicts": [], "error": null },
          { "agentId": "codex", "dir": "~/.agents/skills", "on": false, "syncedCount": 0, "conflicts": [], "error": null }
        ]
        """.trimIndent(),
    )
    channel.respondJson(
        "market.skillFiles",
        """
        {
          "name": "Frontend design",
          "description": "Build interfaces with a clear visual direction instead of generic defaults.",
          "skillMd": "---\nname: frontend-design\ndescription: Use when building web components, pages or applications. Commit to a clear aesthetic direction before writing code.\n---\n\n# Frontend design\n\nBefore coding, decide the purpose, the tone and the typography hierarchy.",
          "files": [
            { "path": "SKILL.md", "size": 2480 },
            { "path": "references/typography.md", "size": 1120 },
            { "path": "references/layout.md", "size": 940 }
          ],
          "truncated": false
        }
        """.trimIndent(),
    )
    channel.respondJson(
        "market.checkSkillUpdates",
        """
        {
          "updates": {
            "anthropics/skills:frontend-design": { "id": "anthropics/skills:frontend-design", "current": "a1f3c92", "latest": "c8d910f", "hasUpdate": true }
          }
        }
        """.trimIndent(),
    )
    channel.respondJson(
        "market.builtinSkills",
        """
        {
          "skills": [
            { "name": "kettu-artifacts", "description": "Create and update interactive HTML artifacts", "enabled": true, "group": "artifacts", "skillMd": "# kettu-artifacts", "files": [] },
            { "name": "kettu-browser", "description": "Inspect web pages in Kettu's browser", "enabled": true, "group": "browser", "skillMd": "# kettu-browser", "files": [] }
          ]
        }
        """.trimIndent(),
    )
    channel.respondJson(
        "market.commandsAndRoles",
        """
        {
          "commands": [
            { "name": "linear-triage", "description": "Triage open issues in Linear", "inputHint": "[team]", "origin": "plugin", "pluginId": "plglinear1", "file": "~/.kettu/plugins/linear/commands/linear-triage.md" },
            { "name": "linear-create", "description": "Create a Linear issue from the session", "origin": "plugin", "pluginId": "plglinear1", "file": "~/.kettu/plugins/linear/commands/linear-create.md" }
          ],
          "roles": [
            { "name": "issue-resolver", "title": "Issue Resolver", "description": "Picks up a Linear issue and implements a tested fix", "suggests": "claude-code", "origin": "plugin", "pluginId": "plglinear1", "file": "~/.kettu/plugins/linear/roles/issue-resolver.md" }
          ],
          "commandsDir": "~/.kettu/commands",
          "rolesDir": "~/.kettu/roles"
        }
        """.trimIndent(),
    )

    channel.respondJson(
        "plugins.list",
        """
        {
          "plugins": [
            {
              "id": "plglinear1",
              "source": { "kind": "kettu", "id": "plglinear1" },
              "origin": "@kettu-labs/linear",
              "enabled": true,
              "status": "Connected to Studio · panel and @mentions",
              "contents": {
                "name": "linear",
                "title": "Linear",
                "description": "Mention issues in messages, keep them beside sessions, and let agents create and comment.",
                "version": "1.1.1",
                "commands": [
                  { "name": "linear-triage", "description": "Triage open issues in Linear" },
                  { "name": "linear-create", "description": "Create a Linear issue from the session" }
                ],
                "roles": [
                  { "name": "issue-resolver", "title": "Issue Resolver", "description": "Picks up a Linear issue and implements a tested fix" }
                ]
              }
            },
            {
              "id": "plgfeishu1",
              "source": { "kind": "kettu", "id": "plgfeishu1" },
              "origin": "@kettu-labs/feishu-bot",
              "enabled": true,
              "status": "Used by 2 Bots: DevOps Relay, PR Triage",
              "contents": {
                "name": "feishu-bot",
                "title": "Feishu Bot",
                "description": "Talk to your Bots from Feishu or Lark chats, with cards for approvals.",
                "version": "1.2.0"
              }
            }
          ]
        }
        """.trimIndent(),
    )
    channel.respondJson("market.ownPlugins", """{ "plugins": [], "errors": [] }""")

    channel.respondJson(
        "workflows.list",
        """
        [
          {
            "id": "wf-fix-bug",
            "name": "Fix a bug",
            "source": "community",
            "origin": { "kind": "community", "listingId": "wffixbug01", "version": "1.1.2" },
            "approval": "approved",
            "enabled": true,
            "workflow": {
              "name": "Fix a bug",
              "description": "Reproduce the bug, fix it with a test, have another agent review it, then ship.",
              "steps": [
                { "id": "repro", "name": "Reproduce", "by": "agent", "prompt": "Write a failing test", "outcomes": [{ "name": "done", "to": "fix" }] },
                { "id": "fix", "name": "Fix", "by": "agent", "prompt": "Make the test pass", "outcomes": [{ "name": "done", "to": "review" }] },
                { "id": "review", "name": "Review", "by": "agent", "prompt": "Review the diff", "outcomes": [{ "name": "done", "to": "ship" }] },
                { "id": "ship", "name": "Ship", "by": "you", "prompt": "Approve and merge", "youReview": true, "outcomes": [{ "name": "done", "end": "done" }] }
              ]
            }
          },
          {
            "id": "wf-feature",
            "name": "Feature development",
            "source": "community",
            "origin": { "kind": "community", "listingId": "wffeature1", "version": "1.2.0" },
            "approval": "approved",
            "enabled": true,
            "workflow": {
              "name": "Feature development",
              "description": "Research, design with your review, build, review on another agent, then ship.",
              "steps": [
                { "id": "research", "name": "Research", "by": "agent", "prompt": "Research options", "outcomes": [{ "name": "done", "to": "design" }] },
                { "id": "design", "name": "Design", "by": "you", "prompt": "Review plan", "youReview": true, "outcomes": [{ "name": "done", "to": "build" }] },
                { "id": "build", "name": "Build", "by": "agent", "prompt": "Implement", "outcomes": [{ "name": "done", "end": "done" }] }
              ]
            }
          }
        ]
        """.trimIndent(),
    )

    channel.respondJson(
        "market.account",
        """{ "account": { "name": "Demo Creator", "email": "demo@kettu.sh" } }""",
    )
    channel.respondJson(
        "market.published",
        """
        {
          "account": { "name": "Demo Creator", "email": "demo@kettu.sh" },
          "mine": {
            "publisher": { "handle": "demo", "since": "2026-10-01T00:00:00Z" },
            "storage": { "bytes": 245760, "limit": 52428800 },
            "listings": [
              {
                "id": "abcdefgh23",
                "handle": "demo",
                "slug": "release-skills",
                "name": "Release skills",
                "kind": "skill",
                "description": "Cut a release: bump versions, write notes in two languages and tag it.",
                "visibility": "public",
                "current": "1.1.0",
                "installs": { "total": 1204, "week": 86, "days": [8,12,15,10,14,19,21,18,16,22,25,20,24,28,31,29,26,33,35,38,30,36,41,44,39,45,42,48,46,52] },
                "versions": [
                  {
                    "version": "1.2.0",
                    "notes": "Add automatic git tag push",
                    "status": "refused",
                    "bytes": 18400,
                    "files": 14,
                    "refusal": { "reason": "It runs git push without saying so in its description.", "at": "2026-12-06T09:00:00Z" },
                    "publishedAt": "2026-12-06T08:30:00Z"
                  },
                  {
                    "version": "1.1.0",
                    "notes": "Bilingual release notes support",
                    "status": "live",
                    "bytes": 17200,
                    "files": 14,
                    "agent": "claude-code",
                    "session": "Ship notes in two languages",
                    "checks": [
                      { "check": "secrets", "result": "passed" },
                      { "check": "skill", "target": "SKILL.md", "result": "passed" }
                    ],
                    "publishedAt": "2026-11-25T10:00:00Z"
                  }
                ],
                "createdAt": "2026-11-12T00:00:00Z",
                "updatedAt": "2026-12-06T09:00:00Z"
              },
              {
                "id": "wfworktr01",
                "handle": "demo",
                "slug": "worktree-cleanup",
                "name": "Worktree cleanup",
                "kind": "workflow",
                "description": "Find stale worktrees and branches, show what would go, remove them once you agree.",
                "visibility": "public",
                "current": "1.0.0",
                "installs": { "total": 86, "week": 31, "days": [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1,2,4,6,8,10,12,13,14,16] },
                "versions": [
                  { "version": "1.0.0", "notes": "Initial workflow", "status": "held", "bytes": 4200, "files": 2, "publishedAt": "2026-12-04T12:00:00Z" }
                ],
                "createdAt": "2026-12-04T12:00:00Z",
                "updatedAt": "2026-12-04T12:00:00Z"
              },
              {
                "id": "sktokens01",
                "handle": "demo",
                "slug": "studio-tokens",
                "name": "Studio design tokens",
                "kind": "skill",
                "description": "Internal design token helpers.",
                "visibility": "private",
                "current": "0.3.0",
                "installs": { "total": 0, "week": 0, "days": [] },
                "versions": [
                  { "version": "0.3.0", "notes": "Sync tokens", "status": "live", "bytes": 3200, "files": 3, "publishedAt": "2026-11-20T00:00:00Z" }
                ],
                "createdAt": "2026-11-20T00:00:00Z",
                "updatedAt": "2026-11-20T00:00:00Z"
              },
              {
                "id": "mcpops0001",
                "handle": "demo",
                "slug": "ops-dashboard",
                "name": "Ops dashboard",
                "kind": "mcp-server",
                "description": "Query internal metrics and dashboards.",
                "visibility": "unlisted",
                "current": "0.9.4",
                "installs": { "total": 847, "week": 12, "days": [] },
                "versions": [
                  { "version": "0.9.4", "notes": "Stability fixes", "status": "live", "bytes": 2100, "files": 1, "publishedAt": "2026-11-28T00:00:00Z" }
                ],
                "createdAt": "2026-11-01T00:00:00Z",
                "updatedAt": "2026-11-28T00:00:00Z"
              }
            ]
          },
          "error": null,
          "drafts": [
            {
              "id": "draft-wt-110",
              "path": "~/.kettu/workflows/worktree-cleanup.yaml",
              "manifest": {
                "slug": "worktree-cleanup",
                "name": "Worktree cleanup",
                "kind": "workflow",
                "description": "Find stale worktrees and branches, show what would go, remove them once you agree.",
                "version": "1.1.0",
                "agent": "claude-code",
                "session": "Clean up stale worktrees"
              },
              "listingId": "wfworktr01",
              "sessionId": "sess-demo-1",
              "sessionTitle": "Clean up stale worktrees",
              "agentId": "claude-code",
              "createdAt": ${nowMs - 1_200_000.0},
              "error": null,
              "problems": []
            }
          ],
          "origins": {
            "abcdefgh23": { "path": "~/.kettu/skills/release-skills", "sessions": { "1.1.0": "sess-demo-1" } },
            "wfworktr01": { "path": "~/.kettu/workflows/worktree-cleanup.yaml", "sessions": {} }
          }
        }
        """.trimIndent(),
    )

    channel.handle("market.addSkill") { params ->
        val src = params["source"]?.jsonObject
        val id = src?.str("id") ?: "local:demo"
        val name = id.substringAfter(':').ifBlank { "New skill" }
        val skillObj = buildJsonObject {
            put("id", id)
            put("name", name)
            put("description", "Added from Marketplace")
            put("source", src?.str("kind") ?: "catalog")
            put("origin", "Marketplace")
            put("version", "1.0.0")
            put("agents", "all")
            put("on", true)
        }
        skillsJson.removeAll { it.jsonObject.str("id") == id }
        skillsJson.add(skillObj)
        skillObj
    }

    channel.handle("market.addCommunityWorkflow") { params ->
        val id = params.str("id").orEmpty()
        val found = communityCatalogItems.firstOrNull { it.jsonObject.str("id") == id }?.jsonObject
        buildJsonObject {
            put("id", "wf-$id")
            put("name", found?.str("name") ?: "Workflow")
            put("source", "community")
            put("origin", buildJsonObject { put("kind", "community"); put("listingId", id); put("version", found?.str("version") ?: "1.0.0") })
            put("approval", if (params.bool("approve") == true) "approved" else "pending")
            put("enabled", true)
        }
    }

    channel.handle("market.connect") { params ->
        val serverId = params.str("serverId").orEmpty()
        val openOnHost = params.bool("openOnHost") == true
        if (serverId.contains("github")) {
            buildJsonObject {
                put("loginId", "demo-login-gh")
                put("kind", "device")
                put("userCode", "WDJB-MJHT")
                put("verificationUri", "https://github.com/login/device")
                put("expiresAt", nowMs + 600_000.0)
            }
        } else {
            buildJsonObject {
                put("loginId", "demo-login-browser")
                put("kind", "browser")
                put("url", "https://figma.com/oauth")
                if (openOnHost) put("openedOnHost", true)
            }
        }
    }
    channel.handle("market.openConnect") { _ ->
        buildJsonObject { put("opened", true) }
    }
    channel.respondOk("market.cancelConnect")
    channel.respondOk("market.disconnect")
    channel.respondOk("market.checkMcp")
    channel.respondOk("market.acceptMcpTools")

    channel.handle("market.checkFolder") { params ->
        val path = params.str("path").orEmpty().ifBlank { "~/.kettu/workflows/worktree-cleanup.yaml" }
        buildJsonObject {
            put("problems", JsonArray(emptyList()))
            put(
                "ask",
                buildJsonObject {
                    put("id", "folder")
                    put("kind", "market_publish")
                    put("action", "publish")
                    put("version", "1.1.0")
                    put("visibility", "public")
                    put("notes", "Check stale branches safely")
                    put("folder", path)
                    put("bytes", 4200)
                    put(
                        "item",
                        buildJsonObject {
                            put("slug", "worktree-cleanup")
                            put("name", "Worktree cleanup")
                            put("kind", "workflow")
                            put("description", "Find stale worktrees and branches, show what would go, remove them once you agree.")
                        },
                    )
                    put("files", JsonArray(listOf(buildJsonObject { put("path", path); put("size", 4200) })))
                    put("adds", JsonArray(listOf(buildJsonObject { put("label", "steps"); put("items", JsonArray(listOf(JsonPrimitive("Scan"), JsonPrimitive("Confirm"), JsonPrimitive("Remove")))) })))
                },
            )
        }
    }

    channel.handle("market.publishFolder") { params ->
        val rawVisibility = params["visibility"]
        if (rawVisibility != null) {
            val vis = (rawVisibility as? JsonPrimitive)?.takeIf { it.isString }?.content
            if (vis != "public" && vis != "private") {
                throw HostRpcException("invalid_params", "visibility must be public or private")
            }
        }
        val visibility = params.str("visibility") ?: "public"
        buildJsonObject {
            put("id", "lst-worktree-cleanup")
            put("handle", params.str("handle") ?: "demo")
            put("slug", "worktree-cleanup")
            put("kind", "workflow")
            put("name", "Worktree cleanup")
            put("description", "Find stale worktrees and branches, show what would go, remove them once you agree.")
            put("visibility", visibility)
            put("standing", "listed")
            put("installs", buildJsonObject { put("total", 86); put("week", 31); put("daily", JsonArray(emptyList())) })
            put("versions", JsonArray(emptyList()))
            put("held", "1.1.0")
        }
    }
}
