import XCTest
import Foundation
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

    }

    func testSkillScannerSyntheticDirectory() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-skill-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let skillDir = tmpDir.appendingPathComponent("demo-skill")
        let scriptsDir = skillDir.appendingPathComponent("scripts")
        try FileManager.default.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
        let skillMD = """
        ---
        name: demo-skill
        description: Synthetic skill for tests
        ---
        # Demo
        """
        try skillMD.write(to: skillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let script = """
        import argparse
        parser = argparse.ArgumentParser()
        sub = parser.add_subparsers(dest="cmd")
        sub.add_parser("list")
        """
        try script.write(to: scriptsDir.appendingPathComponent("demo.py"), atomically: true, encoding: .utf8)

        let skills = SkillScanner.scanSkills(in: [tmpDir.path])
        XCTAssertEqual(skills.count, 1)
        XCTAssertEqual(skills.first?.name, "demo-skill")
        XCTAssertEqual(skills.first?.hasScripts, true)
        XCTAssertTrue(skills.first?.scripts.first?.subcommands.contains("list") == true)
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

    func testCodeKeywordTargetsProjectDirectory() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-proj-\(UUID().uuidString)")
        let projDir = tmpDir.appendingPathComponent("my-demo-app")
        try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = SettingsStore(baseDirectory: tmpDir.appendingPathComponent("store"))
        store.settings.projectDirectories = [tmpDir.path]
        store.settings.projectEditorApp = "/Applications/TestEditor.app"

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
            XCTAssertEqual(editor, "/Applications/TestEditor.app")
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

    // MARK: - 路由 / 边界 / 安全回归

    func testSlashRoutingSkillsAndFiles() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-route-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let store = SettingsStore(baseDirectory: tmpDir.appendingPathComponent("store"))
        let coordinator = SearchCoordinator(
            store: store,
            appScanner: AppScanner(),
            skillScanner: SkillScanner(),
            clipboardManager: ClipboardManager(store: store)
        )
        XCTAssertEqual(coordinator.search(rawQuery: "/").mode, .skills)
        XCTAssertEqual(coordinator.search(rawQuery: "/demo").mode, .skills)
        XCTAssertEqual(coordinator.search(rawQuery: "/Users").mode, .files)
        XCTAssertEqual(coordinator.search(rawQuery: "/Applications/").mode, .files)
        XCTAssertEqual(coordinator.search(rawQuery: tmpDir.path).mode, .files)
        XCTAssertEqual(coordinator.search(rawQuery: "~/").mode, .files)
        XCTAssertTrue(SearchCoordinator.isFileBrowseQuery("/Applications"))
        XCTAssertTrue(SearchCoordinator.isFileBrowseQuery("/tmp/abc"))
        XCTAssertFalse(SearchCoordinator.isFileBrowseQuery("/demo"))
        XCTAssertFalse(SearchCoordinator.isFileBrowseQuery("/"))
    }

    func testDetectURLAndSchemeValidation() {
        XCTAssertEqual(WebSearchService.detectURL("example.com"), "https://example.com")
        XCTAssertEqual(WebSearchService.detectURL("https://example.com/a?b=1"), "https://example.com/a?b=1")
        XCTAssertNil(WebSearchService.detectURL("main.swift"))
        XCTAssertNil(WebSearchService.detectURL("v1.2.3"))
        XCTAssertNil(WebSearchService.detectURL("javascript:alert(1)"))
        XCTAssertNil(WebSearchService.detectURL("localhost:99999"))
        XCTAssertFalse(WebSearchService.isAllowedWebURL("file:///etc/passwd"))
        XCTAssertFalse(WebSearchService.isAllowedWebURL("javascript:alert(1)"))
        XCTAssertTrue(WebSearchService.isAllowedWebURL("https://example.com"))
    }

    func testCalculatorEdgeCases() {
        XCTAssertEqual(CalculatorService.evaluate("-2^2")?.formatted, "-4")
        XCTAssertEqual(CalculatorService.evaluate("1e5")?.formatted, "100,000")
        XCTAssertNil(CalculatorService.evaluate("api+1"))
        XCTAssertNil(CalculatorService.evaluate("2026-12-25"))
        XCTAssertNil(CalculatorService.evaluate("1,,2+3"))
        XCTAssertEqual(CalculatorService.evaluate("2 + 2")?.formatted, "4")
    }

    func testTemplateQuotingAndEnvironmentSanitize() {
        let doubleQuoted = SkillRunner.renderCommandTemplate(
            "claude -p \"{prompt}\"",
            values: ["prompt": "$(rm -rf /)"]
        )
        XCTAssertTrue(doubleQuoted.contains("\\$(rm -rf /)"))
        XCTAssertFalse(doubleQuoted.contains("\"$(rm"))

        let singleQuoted = SkillRunner.renderCommandTemplate(
            "cli '{prompt}'",
            values: ["prompt": "a'b"]
        )
        XCTAssertEqual(singleQuoted, "cli 'a'\\''b'")

        let cleaned = SkillRunner.sanitizeWorkflowEnvironment([
            "DYLD_INSERT_LIBRARIES": "x",
            "PATH": "/tmp",
            "HTTP_PROXY": "http://127.0.0.1",
            "FOO": "bar"
        ])
        XCTAssertNil(cleaned["DYLD_INSERT_LIBRARIES"])
        XCTAssertNil(cleaned["PATH"])
        XCTAssertEqual(cleaned["FOO"], "bar")
    }

    func testResolveSafePathBlocksTraversalAndSymlink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("velo-safe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let inside = root.appendingPathComponent("icon.png")
        try Data([1, 2, 3]).write(to: inside)
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("velo-outside-\(UUID().uuidString).txt")
        try Data([4]).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        let link = root.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        XCTAssertNotNil(WorkflowImporter.resolveSafePath("icon.png", within: root.path))
        XCTAssertNil(WorkflowImporter.resolveSafePath("../\(outside.lastPathComponent)", within: root.path))
        XCTAssertNil(WorkflowImporter.resolveSafePath("link.txt", within: root.path))
        XCTAssertNil(WorkflowImporter.resolveSafePath(outside.path, within: root.path))
    }

    func testWorkflowStableIDDecoding() throws {
        let json = """
        {"bundleId":"com.test.wf","name":"Demo","keyword":"demo","sourcePath":"/tmp/demo"}
        """
        let decoder = JSONDecoder()
        let first = try decoder.decode(WorkflowItem.self, from: Data(json.utf8))
        let second = try decoder.decode(WorkflowItem.self, from: Data(json.utf8))
        XCTAssertEqual(first.id, second.id)
        let explicit = """
        {"id":"11111111-1111-1111-1111-111111111111","name":"Demo","keyword":"demo"}
        """
        let decoded = try decoder.decode(WorkflowItem.self, from: Data(explicit.utf8))
        XCTAssertEqual(decoded.id.uuidString.lowercased(), "11111111-1111-1111-1111-111111111111")
    }

    func testParseScriptFilterNoiseAndMalformed() {
        let workflow = WorkflowItem(name: "WF", keyword: "demo", script: "echo", sourcePath: "")
        let noisy = """
        debug: starting filter
        {"items":[{"title":"Hi","subtitle":"there","arg":"x"}]}
        trailing logs
        """
        let parsed = SearchCoordinator.parseScriptFilterItems(from: noisy, workflow: workflow)
        XCTAssertEqual(parsed?.count, 1)
        XCTAssertEqual(parsed?.first?.title, "Hi")
        XCTAssertNil(SearchCoordinator.parseScriptFilterItems(from: "not json at all", workflow: workflow))
        XCTAssertNil(SearchCoordinator.parseScriptFilterItems(from: "", workflow: workflow))
    }

    func testSettingsStoreFlushAndSensitivePermissions() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let store = SettingsStore(baseDirectory: tmpDir)
        store.snippets.append(Snippet(keyword: "kk", title: "TT", content: "CC"))
        store.saveClipboard([])
        store.flush()

        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("snippets.json").path))
        let clipboardPath = tmpDir.appendingPathComponent("clipboard.json").path
        XCTAssertTrue(FileManager.default.fileExists(atPath: clipboardPath))
        let attrs = try FileManager.default.attributesOfItem(atPath: clipboardPath)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(perms & 0o777, 0o600)
    }

    func testScriptFilterRunnerTimeoutTerminates() {
        let runner = ScriptFilterRunner()
        let exp = expectation(description: "timeout completion")
        let started = Date()
        runner.run(command: "sleep 5", timeout: 0.4) { code, _, _ in
            XCTAssertNotEqual(code, 0)
            exp.fulfill()
        }
        wait(for: [exp], timeout: 4.0)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3.5)
    }

}
