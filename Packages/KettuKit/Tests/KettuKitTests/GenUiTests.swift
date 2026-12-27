import Foundation
import Testing

@testable import KettuKit

@Suite struct GenUiEvaluatorTests {
  @Test func evaluatesArithmeticTernaryComparisonsAndHelpers() {
    let state: GenUiState = [
      "nodes": .number(3),
      "price": .number(32),
      "ha": .bool(true),
      "selected": .stringArray(["r1", "r2", "r3"]),
      "mult": .number(1.15),
      "text": .string("hello"),
      "cfg.rate": .number(4.5),
    ]

    #expect(GenUiEvaluator.evaluate("nodes * price", state: state) == .number(96))
    #expect(
      GenUiEvaluator.evaluate("round((nodes + (ha ? 1 : 0)) * price * mult)", state: state)
        == .number(147))
    #expect(GenUiEvaluator.evaluate("round(3.14159, 2)", state: state) == .number(3.14))
    #expect(GenUiEvaluator.evaluate("floor(3.9)", state: state) == .number(3))
    #expect(GenUiEvaluator.evaluate("ceil(3.1)", state: state) == .number(4))
    #expect(GenUiEvaluator.evaluate("abs(-12.5)", state: state) == .number(12.5))
    #expect(GenUiEvaluator.evaluate("min(9, nodes, 5)", state: state) == .number(3))
    #expect(GenUiEvaluator.evaluate("max(9, nodes, 5)", state: state) == .number(9))
    #expect(GenUiEvaluator.evaluate("clamp(nodes * 50, 0, 100)", state: state) == .number(100))
    #expect(GenUiEvaluator.evaluate("clamp(-5, 0, 100)", state: state) == .number(0))
    #expect(
      GenUiEvaluator.evaluate(#"ha ? "99.99%" : (nodes >= 3 ? "99.95%" : "99.5%")"#, state: state)
        == .string("99.99%"))
    #expect(GenUiEvaluator.evaluate("count(selected)", state: state) == .number(3))
    #expect(GenUiEvaluator.evaluate("len(selected)", state: state) == .number(3))
    #expect(GenUiEvaluator.evaluate("len(text)", state: state) == .number(5))
    #expect(GenUiEvaluator.evaluate("sum(nodes, price, 2)", state: state) == .number(37))
    #expect(GenUiEvaluator.evaluate(#"includes(selected, "r2")"#, state: state) == .bool(true))
    #expect(GenUiEvaluator.evaluate(#"includes(selected, "r9")"#, state: state) == .bool(false))
    #expect(GenUiEvaluator.evaluate(#"includes(text, "ell")"#, state: state) == .bool(true))
    #expect(GenUiEvaluator.evaluate(#"if(ha, "HA", "STD")"#, state: state) == .string("HA"))
    #expect(GenUiEvaluator.evaluate("selected.length", state: state) == .number(3))
    #expect(GenUiEvaluator.evaluate("text.length", state: state) == .number(5))
    #expect(GenUiEvaluator.evaluate("cfg.rate * 2", state: state) == .number(9))
    #expect(GenUiEvaluator.evaluate("formatNum(nodes * 20000)", state: state) == .string("60,000"))
    #expect(GenUiEvaluator.evaluate("formatNum(1234.5, 2)", state: state) == .string("1,234.50"))
    #expect(GenUiEvaluator.evaluate("nodes / 0", state: state) == .number(0))
    #expect(GenUiEvaluator.evaluate("nodes % 0", state: state) == .number(0))
    #expect(GenUiEvaluator.evaluate("10 % 3", state: state) == .number(1))
    #expect(GenUiEvaluator.evaluate("!false && (nodes == 3 || false)", state: state) == .bool(true))
    #expect(GenUiEvaluator.evaluate("-nodes + +5", state: state) == .number(2))
    #expect(GenUiEvaluator.evaluate(#""Total: " + (nodes * price)"#, state: state) == .string("Total: 96"))
  }

  @Test func rejectsForbiddenKeysUnknownFunctionsAndInvalidSyntax() {
    #expect(GenUiEvaluator.evaluate("constructor", state: [:]) == nil)
    #expect(GenUiEvaluator.evaluate("__proto__", state: [:]) == nil)
    #expect(GenUiEvaluator.evaluate("prototype", state: [:]) == nil)
    #expect(GenUiEvaluator.evaluate("a.__proto__", state: [:]) == nil)
    #expect(GenUiEvaluator.evaluate(#"eval("1+1")"#, state: [:]) == nil)
    #expect(GenUiEvaluator.evaluate("unknownFn(1)", state: [:]) == nil)
    #expect(GenUiEvaluator.evaluate("1 +", state: [:]) == nil)
    #expect(GenUiEvaluator.evaluate("(1 + 2", state: [:]) == nil)
    #expect(GenUiEvaluator.evaluate("a ? 1", state: [:]) == nil)
    #expect(GenUiEvaluator.evaluate("'unterminated", state: [:]) == nil)
  }

  @Test func interpolatesTemplatesAndEvaluatesVisibleWhenConditions() {
    let state: GenUiState = [
      "nodes": .number(4),
      "price": .number(25),
      "ha": .bool(true),
      "region": .string("sg-1"),
      "picked": .stringArray(["a"]),
      "empty": .stringArray([]),
    ]

    #expect(
      GenUiEvaluator.interpolate("Total {{nodes}} nodes · ${{nodes * price}}/mo", state: state)
        == "Total 4 nodes · $100/mo")
    #expect(GenUiEvaluator.interpolate("No tokens here", state: state) == "No tokens here")

    #expect(GenUiEvaluator.evaluateCondition(nil, state: state) == true)
    #expect(GenUiEvaluator.evaluateCondition(GenUiVisibleWhen(key: "ha", eq: .bool(true)), state: state) == true)
    #expect(GenUiEvaluator.evaluateCondition(GenUiVisibleWhen(key: "ha", eq: .bool(false)), state: state) == false)
    #expect(
      GenUiEvaluator.evaluateCondition(GenUiVisibleWhen(key: "region", neq: .string("jp-1")), state: state) == true)
    #expect(
      GenUiEvaluator.evaluateCondition(GenUiVisibleWhen(key: "region", neq: .string("sg-1")), state: state) == false)
    #expect(
      GenUiEvaluator.evaluateCondition(
        GenUiVisibleWhen(key: "region", inValues: [.string("sg-1"), .string("jp-1")]), state: state) == true)
    #expect(
      GenUiEvaluator.evaluateCondition(
        GenUiVisibleWhen(key: "region", inValues: [.string("us-1"), .string("jp-1")]), state: state) == false)
    #expect(GenUiEvaluator.evaluateCondition(GenUiVisibleWhen(key: "picked", truthy: true), state: state) == true)
    #expect(GenUiEvaluator.evaluateCondition(GenUiVisibleWhen(key: "empty", truthy: false), state: state) == true)
    #expect(
      GenUiEvaluator.evaluateCondition(GenUiVisibleWhen(key: "__proto__", truthy: false), state: state) == false)
  }
}

@Suite struct GenUiDecodingAndProtocolTests {
  @Test func decodesTier1SpecWithAll23NodesAndUnknownFutureNode() throws {
    let json: JSONObject = [
      "kind": "genui",
      "id": "g:1",
      "format": 1,
      "mode": "spec",
      "title": "Cluster Estimator",
      "interaction": "blocking",
      "status": "waiting",
      "state": ["nodes": 3, "ha": true, "region": "sg-1", "tags": ["prod"], "notes": "hello", "date": "2026-11-28"],
      "initialState": ["nodes": 2, "ha": false],
      "spec": [
        "format": 1,
        "subtitle": "Estimate {{nodes}} nodes",
        "body": [
          [
            "type": "stack",
            "direction": "vertical",
            "gap": "md",
            "children": [
              [
                "type": "grid",
                "columns": 2,
                "children": [
                  ["type": "metric", "label": "Monthly", "expr": "nodes * 32", "prefix": "$", "precision": 0],
                  ["type": "badge", "text": "Live", "tone": "ok"],
                ],
              ],
              [
                "type": "tabs",
                "defaultTab": "t1",
                "tabs": [
                  [
                    "id": "t1",
                    "label": "Config",
                    "children": [
                      ["type": "text", "content": "Hello {{region}}", "size": "md", "tone": "neutral"],
                      ["type": "divider"],
                      ["type": "progress", "label": "Capacity", "expr": "nodes * 10", "max": 100, "tone": "ok"],
                      ["type": "kv", "items": [["label": "Region", "expr": "region", "mono": true]]],
                      ["type": "callout", "title": "Tip", "content": "Check failover", "tone": "fox"],
                    ],
                  ]
                ],
              ],
              [
                "type": "section",
                "title": "Inputs",
                "collapsible": true,
                "defaultOpen": true,
                "children": [
                  [
                    "type": "slider",
                    "bind": "nodes",
                    "label": "Nodes",
                    "min": 1,
                    "max": 8,
                    "step": 1,
                    "unit": "nodes",
                    "marks": [["value": 1, "label": "1"], ["value": 8, "label": "8"]],
                  ],
                  ["type": "number_input", "bind": "nodes", "label": "Exact", "min": 1, "max": 8, "step": 1],
                  ["type": "text_input", "bind": "notes", "label": "Notes", "multiline": true, "maxLength": 200],
                  ["type": "switch", "bind": "ha", "label": "High availability", "description": "Multi-AZ"],
                  [
                    "type": "segmented",
                    "bind": "region",
                    "label": "Region",
                    "options": [["value": "sg-1", "label": "SG"], ["value": "jp-1", "label": "JP"]],
                  ],
                  [
                    "type": "select",
                    "bind": "region",
                    "label": "Primary",
                    "options": [["value": "sg-1", "label": "Singapore"]],
                  ],
                  [
                    "type": "radio_group",
                    "bind": "region",
                    "columns": 2,
                    "options": [["value": "sg-1", "label": "SG", "description": "Low latency"]],
                  ],
                  [
                    "type": "checkbox_group",
                    "bind": "tags",
                    "label": "Tags",
                    "options": [["value": "prod", "label": "Production"]],
                  ],
                  ["type": "date_picker", "bind": "date", "label": "Launch", "min": "2026-01-01", "max": "2027-01-01"],
                  [
                    "type": "button", "actionId": "copy_cfg", "label": "Copy", "behavior": "copy", "copyExpr": "region",
                  ],
                ],
              ],
              [
                "type": "table",
                "columns": [
                  ["key": "name", "label": "Suite"],
                  ["key": "ms", "label": "Duration", "numeric": true, "sortable": true],
                ],
                "rows": [
                  ["id": "r1", "name": "relay.test.ts", "ms": 14.8],
                  ["name": "noise.test.ts", "ms": 6.2],
                ],
                "searchable": true,
                "filters": [["label": "Slow", "key": "name", "value": "relay.test.ts"]],
                "selectable": "multi",
                "bindSelection": "tags",
                "defaultSort": ["key": "ms", "desc": true],
              ],
              [
                "type": "chart",
                "chartType": "bar",
                "data": [
                  ["label": "Mon", "value": 12.5, "tone": "accent", "note": "Normal"],
                  ["label": "Tue", "value": 18.0, "tone": "fox"],
                ],
                "unit": "k",
                "bindSelected": "day",
                "height": 200,
              ],
              ["type": "future_widget_v2", "id": "fw1", "payload": 42],
            ],
          ]
        ],
        "footer": [
          "summaryTemplate": "{{nodes}} nodes",
          "actions": [
            ["type": "button", "actionId": "apply", "label": "Apply", "variant": "primary", "behavior": "submit"]
          ],
        ],
      ],
      "after": "a:1",
      "at": 1_700_000_000_000,
    ]

    let entry = ThreadEntry(json: json)
    guard case .genui(let card) = entry else {
      Issue.record("Expected .genui entry, got \(entry)")
      return
    }
    #expect(card.id == "g:1")
    #expect(card.mode == .spec)
    #expect(card.interaction == .blocking)
    #expect(card.status == .waiting)
    #expect(card.spec?.subtitle == "Estimate {{nodes}} nodes")
    #expect(card.spec?.footer?.actions?.first?.actionId == "apply")
    #expect(card.state["nodes"] == .number(3))

    guard case .stack(let rootStack)? = card.spec?.body.first else {
      Issue.record("Expected root stack node")
      return
    }
    #expect(rootStack.children.count == 6)

    // Verify table synthesized missing row id cleanly.
    if case .table(let table) = rootStack.children[3] {
      #expect(table.rows.count == 2)
      #expect(table.rows[0].id == "r1")
      #expect(table.rows[0].cells["ms"] == .number(14.8))
      #expect(table.rows[1].id == "row_1")
    } else {
      Issue.record("Expected table node at index 3")
    }

    // Verify unknown future node degraded gracefully instead of failing decode.
    if case .unknown(let type, let id, _) = rootStack.children[5] {
      #expect(type == "future_widget_v2")
      #expect(id == "fw1")
    } else {
      Issue.record("Expected unknown fallback node at index 5")
    }

    // Verify JSON round-trip preserves structure.
    let encoded = try JSONEncoder().encode(card)
    let decoded = try JSONDecoder().decode(GenUiEntry.self, from: encoded)
    #expect(decoded == card)
  }

  @Test func decodesTier2HtmlEntryAndSubmission() {
    let json: JSONObject = [
      "kind": "genui",
      "id": "g:html1",
      "format": 1,
      "mode": "html",
      "title": "Latency Heatmap",
      "interaction": "passive",
      "status": "submitted",
      "html": "<div id='app'>Hi</div><script>window.kettuGenUi.resize(280)</script>",
      "height": 360,
      "artifactId": "art_01TEST",
      "state": ["bucket": "p99"],
      "submission": [
        "action": "export",
        "label": "Export",
        "summary": "Exported p99 bucket",
        "state": ["bucket": "p99"],
        "payload": ["rows": 12],
        "submittedAt": 1_700_000_123_000,
      ],
      "fallbackMarkdown": "**Latency Heatmap**",
      "device": ["id": "d1", "name": "iPhone"],
      "after": nil,
    ]

    let entry = ThreadEntry(json: json)
    guard case .genui(let card) = entry else {
      Issue.record("Expected .genui html entry, got \(entry)")
      return
    }
    #expect(card.mode == .html)
    #expect(card.spec == nil)
    #expect(card.html?.contains("window.kettuGenUi") == true)
    #expect(card.height == 360)
    #expect(card.artifactId == "art_01TEST")
    #expect(card.isSettled)
    #expect(card.submission?.action == "export")
    #expect(card.submission?.summary == "Exported p99 bucket")
    #expect(card.submission?.payload?["rows"] == .number(12))
    #expect(card.device?.name == "iPhone")
  }

  @Test func parsesAndFormatsGenUiActionNotice() {
    let raw = """
      I submitted an action in GenUI card `Slow Tests` (`e:42`): Optimize 3 suites (31.4 s saved)

      ```json
      {
        "entryId": "e:42",
        "action": "optimize",
        "state": {
          "picked": ["r1", "r2", "r3"],
          "dryRun": false
        },
        "payload": {
          "estSavedSec": 31.4
        }
      }
      ```
      """

    let parsed = GenUiActionNotice.parse(raw)
    #expect(parsed != nil)
    #expect(parsed?.entryId == "e:42")
    #expect(parsed?.title == "Slow Tests")
    #expect(parsed?.action == "optimize")
    #expect(parsed?.summary == "Optimize 3 suites (31.4 s saved)")
    #expect(parsed?.state["picked"] == .stringArray(["r1", "r2", "r3"]))
    #expect(parsed?.state["dryRun"] == .bool(false))
    #expect(parsed?.payload?["estSavedSec"] == .double(31.4))

    // Round-trip formatted output.
    if let parsed {
      let reparsed = GenUiActionNotice.parse(parsed.formatted())
      #expect(reparsed == parsed)
    }

    // Reject ordinary messages and malformed JSON.
    #expect(GenUiActionNotice.parse("Regular user message") == nil)
    #expect(
      GenUiActionNotice.parse(
        "I submitted an action in GenUI card `Bad` (`e:1`): x\n\n```json\n{not json}\n```") == nil)
    #expect(
      GenUiActionNotice.parse(
        "I submitted an action in GenUI card `MissingAction` (`e:1`): x\n\n```json\n{\"state\":{}}\n```")
        == nil)
  }

  @Test func sendsAllFourGenUiRpcMethods() async throws {
    let channel = CallRecorder(["genui.promote": ["artifactId": "art_promoted", "version": 1]])
    let client = HostClient(channel: channel)

    try await client.genUiSaveState("s1", entryId: "g:1", state: ["nodes": .number(4)])
    try await client.genUiSubmit(
      "s1", entryId: "g:1", action: "apply", label: "Apply", summary: "4 nodes",
      state: ["nodes": .number(4)], payload: ["confirm": .bool(true)])
    try await client.genUiDismiss("s1", entryId: "g:1")
    let promoted = try await client.genUiPromote("s1", entryId: "g:1")

    #expect(channel.requests.count == 4)
    #expect(channel.requests[0].method == "genui.saveState")
    #expect(channel.requests[0].params == ["sessionId": "s1", "entryId": "g:1", "state": ["nodes": 4]])
    #expect(channel.requests[1].method == "genui.submit")
    #expect(
      channel.requests[1].params == [
        "sessionId": "s1", "entryId": "g:1", "action": "apply", "label": "Apply", "summary": "4 nodes",
        "state": ["nodes": 4], "payload": ["confirm": true],
      ])
    #expect(channel.requests[2].method == "genui.dismiss")
    #expect(channel.requests[2].params == ["sessionId": "s1", "entryId": "g:1"])
    #expect(channel.requests[3].method == "genui.promote")
    #expect(channel.requests[3].params == ["sessionId": "s1", "entryId": "g:1"])
    #expect(promoted == GenUiPromoteResult(artifactId: "art_promoted", version: 1))
  }
}

@Suite struct GenUiHtmlSandboxTests {
  private static let policyMarkup = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'\">"

  @Test func placesHeadMarkupBeforeDocumentContent() {
    let withDoctype = "<!doctype html><html><head><title>Card</title></head><body><p>Hi</p></body></html>"
    let assembledDoctype = GenUiHtmlSandbox.assembleDocument(
      html: withDoctype, headMarkup: Self.policyMarkup, isDark: false)
    #expect(
      assembledDoctype
        == "<!doctype html>\(Self.policyMarkup)<html><head><title>Card</title></head><body><p>Hi</p></body></html>")

    let withBom = "\u{FEFF}<!doctype html><html><body><p>Hi</p></body></html>"
    let assembledBom = GenUiHtmlSandbox.assembleDocument(
      html: withBom, headMarkup: Self.policyMarkup, isDark: true)
    #expect(assembledBom == "<!doctype html>\(Self.policyMarkup)<html><body><p>Hi</p></body></html>")

    let withLeadingComment = "<!-- <head> --><html><body><p>Hi</p></body></html>"
    let assembledComment = GenUiHtmlSandbox.assembleDocument(
      html: withLeadingComment, headMarkup: Self.policyMarkup, isDark: false)
    #expect(assembledComment.hasPrefix(Self.policyMarkup))

    let withLeadingTag = "<style>body{}</style><html><head></head><body><p>Hi</p></body></html>"
    let assembledTag = GenUiHtmlSandbox.assembleDocument(
      html: withLeadingTag, headMarkup: Self.policyMarkup, isDark: false)
    #expect(assembledTag.hasPrefix(Self.policyMarkup))

    let fragment = "<p>Hi</p>"
    let assembledFragment = GenUiHtmlSandbox.assembleDocument(
      html: fragment, headMarkup: Self.policyMarkup, isDark: true)
    #expect(assembledFragment.contains("<head>\(Self.policyMarkup)</head>"))
    #expect(assembledFragment.contains("<body><p>Hi</p></body>"))
  }

  @Test func enforcesReadOnlySettledAndMainFrameChecksOnBridgeMessages() {
    // Active main-frame card accepts all four bridge actions.
    for action in ["resize", "setState", "submit", "dismiss"] {
      #expect(GenUiHtmlSandbox.allowsBridgeMessage(type: action, readOnly: false, isSettled: false, isMainFrame: true))
    }

    // Read-only or settled cards allow resize but reject state mutation, submission, and dismissal.
    #expect(GenUiHtmlSandbox.allowsBridgeMessage(type: "resize", readOnly: true, isSettled: false, isMainFrame: true))
    #expect(GenUiHtmlSandbox.allowsBridgeMessage(type: "resize", readOnly: false, isSettled: true, isMainFrame: true))
    for action in ["setState", "submit", "dismiss"] {
      #expect(!GenUiHtmlSandbox.allowsBridgeMessage(type: action, readOnly: true, isSettled: false, isMainFrame: true))
      #expect(!GenUiHtmlSandbox.allowsBridgeMessage(type: action, readOnly: false, isSettled: true, isMainFrame: true))
      #expect(!GenUiHtmlSandbox.allowsBridgeMessage(type: action, readOnly: true, isSettled: true, isMainFrame: true))
    }

    // Non-main frames and unknown message types are always rejected.
    for action in ["resize", "setState", "submit", "dismiss"] {
      #expect(
        !GenUiHtmlSandbox.allowsBridgeMessage(type: action, readOnly: false, isSettled: false, isMainFrame: false))
    }
    #expect(
      !GenUiHtmlSandbox.allowsBridgeMessage(type: "unknown", readOnly: false, isSettled: false, isMainFrame: true))
  }

  @Test func buildsStrictResponseHeadersAndContentRuleList() throws {
    #expect(GenUiHtmlSandbox.responseHeaders["Content-Security-Policy"] == GenUiHtmlSandbox.strictCSP)
    #expect(GenUiHtmlSandbox.responseHeaders["Referrer-Policy"] == "no-referrer")
    #expect(GenUiHtmlSandbox.responseHeaders["X-Content-Type-Options"] == "nosniff")

    let json = GenUiHtmlSandbox.contentRuleListJSON()
    let parsed = try JSONValue(parsing: Data(json.utf8))
    guard case .array(let rules) = parsed else {
      Issue.record("Expected JSON array for content rule list")
      return
    }
    #expect(rules.first?["action"]?["type"] == "block")
    #expect(rules.first?["trigger"]?["url-filter"] == ".*")
    let allowedFilters = rules.dropFirst().compactMap { $0["trigger"]?["url-filter"]?.stringValue }
    #expect(allowedFilters == ["^kettu-genui:", "^data:", "^blob:", "^about:"])
  }
}
