import XCTest
@testable import VeloCore

final class VeloTests: XCTestCase {
    func testCalculatorMathAndPrecedence() {
        XCTAssertEqual(CalculatorService.evaluate("2 + 3 * 4")?.formatted, "14")
        XCTAssertEqual(CalculatorService.evaluate("(2 + 3) * 4")?.formatted, "20")
        XCTAssertEqual(CalculatorService.evaluate("2^10")?.formatted, "1,024")
        XCTAssertEqual(CalculatorService.evaluate("sqrt(144)")?.formatted, "12")
        XCTAssertEqual(CalculatorService.evaluate("10 % 3")?.formatted, "1")
        XCTAssertEqual(CalculatorService.evaluate("200 * 15%")?.formatted, "30")
    }

    func testCalculatorConversions() {
        XCTAssertEqual(CalculatorService.evaluate("0xFF")?.formatted, "255")
        XCTAssertEqual(CalculatorService.evaluate("0b1010")?.formatted, "10")
        XCTAssertEqual(CalculatorService.evaluate("#ff8800")?.formatted, "rgb(255, 136, 0)")
        XCTAssertEqual(CalculatorService.evaluate("100c to f")?.formatted, "212 F")
        XCTAssertEqual(CalculatorService.evaluate("1024 mb to gb")?.formatted, "1 GB")
        XCTAssertNotNil(CalculatorService.evaluate("1700000000"))
        XCTAssertNotNil(CalculatorService.evaluate("ts"))
    }

    func testFuzzyMatcherAndPinyin() {
        let pf = FuzzyMatcher.pinyinForms(for: "微信")
        XCTAssertEqual(pf.full, "weixin")
        XCTAssertEqual(pf.initials, "wx")

        XCTAssertNotNil(FuzzyMatcher.score(query: "wx", target: "微信", aliases: [pf.full, pf.initials]))
        XCTAssertNotNil(FuzzyMatcher.score(query: "weixin", target: "微信", aliases: [pf.full, pf.initials]))
        XCTAssertNil(FuzzyMatcher.score(query: "zzz", target: "Safari", aliases: []))
    }

    func testSkillFrontmatterAndScripts() {
        let sample = """
        ---
        name: demo-skill
        description: >-
          A multi-line
          demo skill description
        allowed-tools: Bash(python3:*)
        ---

        # Demo Skill
        Body text here.
        """
        let parsed = SkillScanner.parseFrontmatter(sample)
        XCTAssertEqual(parsed.fields["name"], "demo-skill")
        XCTAssertEqual(parsed.fields["description"], "A multi-line demo skill description")
        XCTAssertEqual(parsed.fields["allowed-tools"], "Bash(python3:*)")
        XCTAssertTrue(parsed.body.contains("# Demo Skill"))

        let realSkills = SkillScanner.scanSkills(in: ["~/.gemini/config/skills"])
        let weToolsPath = (NSHomeDirectory() as NSString).appendingPathComponent(".gemini/config/skills/we-tools/SKILL.md")
        if FileManager.default.fileExists(atPath: weToolsPath) {
            let weTools = realSkills.first(where: { $0.name == "we-tools" })
            XCTAssertNotNil(weTools)
            XCTAssertEqual(weTools?.hasScripts, true)
        }
    }

    func testWebSearchAndSnippetExpansion() {
        XCTAssertEqual(WebSearchService.detectURL("github.com/apple"), "https://github.com/apple")
        XCTAssertEqual(WebSearchService.detectURL("localhost:3000"), "http://localhost:3000")
        XCTAssertNil(WebSearchService.detectURL("not a url"))

        let engine = WebSearchEngine(keyword: "g", name: "Google", urlTemplate: "https://www.google.com/search?q={query}")
        XCTAssertEqual(WebSearchService.buildURL(engine: engine, query: "swift ui"), "https://www.google.com/search?q=swift%20ui")

        let expanded = WebSearchService.expandSnippet("clip={clipboard} uuid={uuid}", clipboardText: "hello")
        XCTAssertTrue(expanded.hasPrefix("clip=hello uuid="))
    }

    func testWorkflowInfoPlistParsing() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-wf-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let plist: [String: Any] = [
            "name": "Test WF",
            "bundleid": "com.test.wf",
            "description": "Demo workflow",
            "objects": [
                [
                    "uid": "in-1",
                    "type": "alfred.workflow.input.keyword",
                    "config": ["keyword": "ping", "text": "Ping Host", "subtext": "Run ping"]
                ],
                [
                    "uid": "act-1",
                    "type": "alfred.workflow.action.script",
                    "config": ["script": "echo pong {query}"]
                ]
            ],
            "connections": [
                "in-1": [["destinationuid": "act-1"]]
            ]
        ]
        let plistURL = tmpDir.appendingPathComponent("info.plist")
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: plistURL)

        let items = WorkflowImporter.parseInfoPlist(at: plistURL.path, workflowDir: tmpDir.path)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].keyword, "ping")
        XCTAssertEqual(items[0].name, "Ping Host")
        XCTAssertTrue(items[0].script.contains("echo pong"))
    }

    func testWorkflowScriptFilterActionResolutionAndParsing() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-sf-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let plist: [String: Any] = [
            "name": "SF WF",
            "bundleid": "com.test.sf",
            "objects": [
                [
                    "uid": "sf-1",
                    "type": "alfred.workflow.input.scriptfilter",
                    "config": ["keyword": "demo", "title": "Demo", "script": "echo '{\"items\":[{\"title\":\"One\"}]}'"]
                ],
                [
                    "uid": "act-1",
                    "type": "alfred.workflow.action.script",
                    "config": ["script": "echo selected {arg}"]
                ]
            ],
            "connections": ["sf-1": [["destinationuid": "act-1"]]]
        ]
        let plistURL = tmpDir.appendingPathComponent("info.plist")
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: plistURL)

        let items = WorkflowImporter.parseInfoPlist(at: plistURL.path, workflowDir: tmpDir.path)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].isScriptFilter)
        XCTAssertTrue(items[0].actionScript?.contains("echo selected {arg}") == true)

        let json = """
        {"items":[{"title":"Alpha","subtitle":"first","arg":"a-1","valid":true},{"title":"Beta","arg":"b-2","valid":false}]}
        """
        let parsed = SearchCoordinator.parseScriptFilterItems(from: json, workflow: items[0])
        XCTAssertEqual(parsed?.count, 2)
        XCTAssertEqual(parsed?.first?.title, "Alpha")
        if case .workflowResult(_, let arg, let valid, _)? = parsed?.first?.payload {
            XCTAssertEqual(arg, "a-1")
            XCTAssertTrue(valid)
        } else {
            XCTFail("Expected workflowResult payload")
        }
    }

    func testCodeKeywordTargetsCodeBuddy() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-proj-\(UUID().uuidString)")
        let projDir = tmpDir.appendingPathComponent("my-demo-app")
        try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = SettingsStore(baseDirectory: tmpDir.appendingPathComponent("store"))
        store.settings.projectDirectories = [tmpDir.path]
        store.settings.projectEditorApp = "/Applications/CodeBuddy CN.app"

        let coordinator = SearchCoordinator(
            store: store,
            appScanner: AppScanner(),
            skillScanner: SkillScanner(),
            clipboardManager: ClipboardManager(store: store)
        )
        let out = coordinator.search(rawQuery: "code demo")
        XCTAssertEqual(out.mode, .projects)
        XCTAssertEqual(out.items.count, 1)
        if case .project(let name, let path, let editor) = out.items[0].payload {
            XCTAssertEqual(name, "my-demo-app")
            XCTAssertEqual(path, projDir.path)
            XCTAssertEqual(editor, "/Applications/CodeBuddy CN.app")
        } else {
            XCTFail("Expected .project payload")
        }
    }

    func testForceFuzzyEscapeAndSlowQueryDetection() {
        XCTAssertTrue(SearchCoordinator.isSlowQuery("find foo"))
        XCTAssertTrue(SearchCoordinator.isSlowQuery("kill"))
        XCTAssertTrue(SearchCoordinator.isSlowQuery("~/Documents"))
        XCTAssertFalse(SearchCoordinator.isSlowQuery("!find foo"))
        XCTAssertFalse(SearchCoordinator.isSlowQuery("weixin"))
        XCTAssertFalse(SearchCoordinator.isSlowQuery("find a"))
    }

    func testClipboardEntryBackwardCompatibleDecodingAndAnsiStrip() throws {
        let legacy = """
        [{"id":"11111111-1111-1111-1111-111111111111","content":"hello","kind":"text","sourceApp":"Safari","createdAt":"2026-01-01T00:00:00Z","isPinned":false}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entries = try decoder.decode([ClipboardEntry].self, from: Data(legacy.utf8))
        XCTAssertEqual(entries.count, 1)
        XCTAssertNil(entries[0].imagePath)
        XCTAssertNil(entries[0].filePaths)

        let colored = "\u{001B}[31mred\u{001B}[0m plain \u{001B}]0;title\u{0007}ok"
        XCTAssertEqual(SkillRunner.stripANSI(colored), "red plain ok")
    }
}
