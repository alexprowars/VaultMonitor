import SwiftUI
import XCTest
@testable import VaultMonitor

@MainActor
final class NginxTemplateTests: XCTestCase {
    private func proxy() -> NginxTemplate {
        var port = TemplateParameter()
        port.key = "backend"
        port.label = "Backend port"
        port.type = .port
        port.defaultValue = "3000"
        return NginxTemplate(metadata: .init(name: "Reverse proxy", parameters: [port]), source: """
        # {{domain}} → {{backend}}
        server {
            listen 80;
            server_name {{server_names}};
            location / {
                proxy_pass http://127.0.0.1:{{backend}};
                proxy_set_header Host $host;
                proxy_set_header X-Forwarded-Proto ${scheme};
            }
        }

        """)
    }

    private func folder() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: path) }
        return path
    }

    func testLibraryIsLocalAndChangingDirectoryDoesNotMoveOrOverwriteFiles() async throws {
        let a = try folder(), b = try folder()
        let store = TemplateStore(path: a.path)
        let item = proxy()
        try await store.save(item)
        let dir = a.appending(path: item.id.uuidString)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(Set(files), ["template.json", "nginx.conf.tpl"])
        XCTAssertEqual(try String(contentsOf: dir.appending(path: "nginx.conf.tpl"), encoding: .utf8), item.source)
        let library = TemplateLibrary()
        await library.load(path: a.path)
        XCTAssertEqual(library.items.map(\.template), [item])
        await library.load(path: b.path)
        XCTAssertTrue(library.items.isEmpty)
        let imported = try await library.store.read(dir)
        try await library.store.save(imported)
        var edited = item
        edited.metadata.name = "Changed"
        edited.source += "# Updated"
        try await store.save(edited, replacing: item)
        let saved = try await store.read(dir)
        XCTAssertEqual(saved, edited)
        let stillCurrent = await store.isCurrent(item)
        XCTAssertFalse(stillCurrent)
        do {
            try await store.save(item, replacing: item)
            XCTFail("Stale save")
        } catch { }
        await library.load(path: b.path)
        XCTAssertEqual(library.items.map(\.template), [item])
        try await store.delete(edited)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.appending(path: item.id.uuidString).path))
    }

    func testChangeDuringConfirmationRequiresANewPreview() async throws {
        let vm = SiteWizardModel()
        let root = try folder()
        let item = proxy()
        try await TemplateStore(path: root.path).save(item)
        await vm.library.load(path: root.path)
        vm.kind = .customTemplate
        vm.domain = "demo.example.org"
        vm.selectTemplate(item)
        vm.step = 3
        vm.preview.value = SitePreview(files: [], revision: "approved")
        vm.next()
        let check = try XCTUnwrap(vm.pending?.validateBeforeExecution)
        try await check()
        var edited = item
        edited.source += "# changed on disk"
        try await vm.library.store.save(edited, replacing: item)
        do {
            try await check()
            XCTFail("Published stale configuration")
        } catch { }
        XCTAssertEqual(vm.step, 0)
        XCTAssertNil(vm.template)
        XCTAssertNil(vm.preview.value)
        XCTAssertNil(vm.pending)
        XCTAssertEqual(vm.library.items.first?.template, edited)
    }

    func testLibrarySkipsBadFilesAndDoesNotDeleteUnrelatedFiles() async throws {
        let base = try folder(), store = TemplateStore(path: base.path)
        let item = proxy()
        try await store.save(item)
        let dir = base.appending(path: item.id.uuidString)
        let extra = dir.appending(path: "keep")
        try Data("keep".utf8).write(to: extra)
        do {
            try await store.delete(item)
            XCTFail("Removed unexpected content")
        } catch { }
        XCTAssertEqual(try Data(contentsOf: extra), Data("keep".utf8))
        try FileManager.default.createSymbolicLink(at: base.appending(path: UUID().uuidString), withDestinationURL: dir)
        try FileManager.default.createDirectory(at: base.appending(path: UUID().uuidString), withIntermediateDirectories: false)
        let catalog = try await store.list()
        XCTAssertEqual(catalog.items.map(\.template), [item])
        XCTAssertEqual(catalog.invalid.count, 2)
    }

    func testOnlyExplicitVariablesAreReplacedAndUnknownNamesHaveALineNumber() throws {
        var item = proxy()
        let system = ["domain": "shop.test", "server_names": "shop.test www.shop.test"]
        let result = try item.example(system: system, values: [:])
        XCTAssertEqual(result, item.source.replacingOccurrences(of: "{{backend}}", with: "3000")
            .replacingOccurrences(of: "{{domain}}", with: "shop.test")
            .replacingOccurrences(of: "{{server_names}}", with: "shop.test www.shop.test"))
        XCTAssertTrue(result.contains("${scheme}"))
        XCTAssertThrowsError(try item.example(system: system, values: ["backend": "3000; return 200"]))
        item.source = "# config\r\n# {{bad}}\r\n" + item.source
        XCTAssertThrowsError(try item.validate()) { XCTAssertTrue($0.localizedDescription.contains("2")) }
        item = proxy()
        item.metadata.parameters.append(item.parameters[0])
        XCTAssertThrowsError(try item.validate())
        item = proxy()
        item.metadata.parameters[0].key = "domain"
        XCTAssertThrowsError(try item.validate())
        item = proxy()
        item.source += "{{ssl_certificate}}"
        XCTAssertThrowsError(try item.validate())
        item = proxy()
        item.source += "{{ssl_trusted_certificate}}"
        XCTAssertThrowsError(try item.validate())
        item.source += " {{ssl_certificate}} {{ssl_certificate_key}}"
        XCTAssertNoThrow(try item.validate())
        item = proxy()
        item.source += "{{unfinished"
        XCTAssertThrowsError(try item.validate())
    }

    func testAllParameterTypesAndOptionalValues() throws {
        for (type, good, bad) in [(TemplateParameter.Kind.integer, "-1", "5"), (.port, "65535", "65536"),
                                  (.ip, "::1", "127.0.0.256"), (.string, "web-v2", "$host"),
                                  (.domain, "api.example.org", "-invalid.org"), (.url, "http://host:3000/api", "https://u:p@host"),
                                  (.path, "/srv/web", "/srv/../etc"), (.list, "http", "ftp")] {
            var field = TemplateParameter()
            field.type = type
            field.min = -3
            field.max = 4
            field.choices = ["http", "https"]
            XCTAssertNoThrow(try field.validate(good), type.rawValue)
            for value in ["", bad, "1\n", "a;b", "#", "x{", "{{root}}", "a b", "a\\b", "'"] {
                XCTAssertThrowsError(try field.validate(value), type.rawValue + " · " + value)
            }
            field.required = false
            XCTAssertNoThrow(try field.validate(""))
        }
    }

    func testCustomProxyWizardKeepsDatabaseWithoutRootAndOmitsCredentials() throws {
        let vm = SiteWizardModel()
        vm.kind = .customTemplate
        vm.domain = "demo.example.org"
        vm.folder = "dev"
        vm.aliases = "cdn.example.org"
        XCTAssertThrowsError(try vm.validateSite())
        vm.selectTemplate(proxy())
        XCTAssertFalse(vm.needsFiles || vm.usesPHP || vm.accessStep)
        XCTAssertTrue(vm.hasAliases)
        vm.database = "postgres"
        vm.dbName = "demo"
        vm.createUser = true
        vm.username = "app_user"
        vm.password = "never-in-preview"
        vm.confirmation = vm.password
        vm.next()
        XCTAssertEqual(vm.step, 1)
        vm.parameterValues["backend"] = "-4"
        vm.next()
        XCTAssertEqual(vm.problem?.target, .parameter("backend"))
        vm.parameterValues["backend"] = "3080"
        vm.next()
        XCTAssertEqual(vm.step, 3)
        let req = try vm.request(previewOnly: true)
        XCTAssertNil(req.root)
        XCTAssertNil(req.target)
        XCTAssertNil(req.dbLogin?.password)
        XCTAssertEqual(req.options?.template?.values, ["backend": "3080"])
        XCTAssertEqual(req.options?.aliases, ["cdn.example.org"])
        XCTAssertEqual(req.linkDatabase, true)
        XCTAssertEqual(req.database, "postgres")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(req), as: UTF8.self).contains(vm.password))
        vm.preview.value = SitePreview(files: [], revision: "approved")
        let create = try vm.request(previewOnly: false)
        XCTAssertEqual(create.previewRevision, "approved")
        XCTAssertEqual(create.dbLogin?.password, vm.password)
        XCTAssertTrue(vm.summary.contains("Reverse proxy"))
        XCTAssertFalse(vm.summary.contains(vm.password))
        XCTAssertEqual(req.path, "/etc/nginx/sites-available/dev/demo.example.org.conf")
    }

    func testTemplateResourcesAreExplicitAndClearedOnChange() throws {
        let vm = SiteWizardModel()
        vm.kind = .customTemplate
        vm.domain = "demo.example.org"
        vm.aliases = "other.example.org"
        vm.root = "/srv/demo"
        let php = NginxTemplate(metadata: .init(name: "PHP"), source: """
        server { server_name {{domain}}; root {{root}}/public; fastcgi_pass {{php_endpoint}};
          ssl_certificate {{ssl_certificate}}; ssl_certificate_key {{ssl_certificate_key}};
          auth_basic_user_file {{auth_file}}; }
        """)
        vm.selectTemplate(php)
        XCTAssertEqual(vm.domains, [vm.domain])
        XCTAssertTrue(vm.tls && vm.basic && vm.usesPHP && vm.needsFiles)
        XCTAssertFalse(vm.canIssue)
        vm.poolVersion = "8.4"
        vm.dedicatedUser = true
        vm.basicUser = "admin"
        vm.basicPassword = "secret"
        XCTAssertThrowsError(try vm.options())
        vm.certificate = "demo.example.org"
        let request = try vm.request(previewOnly: true)
        XCTAssertEqual(request.options?.systemUser, vm.suggestedName)
        XCTAssertEqual(request.options?.poolVersion, "8.4")
        XCTAssertNil(request.basicPassword)
        XCTAssertEqual(request.root, "/srv/demo")
        let pool = PHPDestination(version: "8.4", name: "test", endpoint: "unix:/run/php/test.sock", live: true)
        vm.catalog.value = SiteCatalog(targets: [pool], versions: ["8.4"], certificates: [], ports: [],
                                       http2: false, http3: false, wordpress: false, node: false)
        vm.pool = pool.id
        XCTAssertNil(try vm.options().systemUser)
        XCTAssertEqual(try vm.request(previewOnly: true).target, pool)
        vm.preview.value = SitePreview(files: [], revision: "previous")
        vm.selectTemplate(proxy())
        let second = try vm.request(previewOnly: true)
        XCTAssertNil(vm.preview.value)
        XCTAssertFalse(vm.tls || vm.basic || vm.usesPHP || vm.needsFiles)
        XCTAssertTrue(vm.basicPassword.isEmpty)
        XCTAssertNil(second.root)
        XCTAssertNil(second.target)
        XCTAssertNil(second.options?.certificate)
        XCTAssertEqual(second.domain, "demo.example.org")
        XCTAssertEqual(vm.root, "/srv/demo")
        vm.kind = .staticSite
        XCTAssertNil(try vm.options().template)
        XCTAssertTrue(vm.parameterValues.isEmpty)
        XCTAssertTrue(vm.accessStep)
    }

    func testRequestMatchesLocalExampleInTheBundledWebWorker() async throws {
        let testRoot = try folder().resolvingSymlinksInPath()
        for dir in ["sites-available", "sites-enabled"] {
            try FileManager.default.createDirectory(at: testRoot.appending(path: dir), withIntermediateDirectories: false)
        }
        let vm = SiteWizardModel()
        vm.kind = .customTemplate
        let item = proxy()
        vm.selectTemplate(item)
        vm.domain = "demo.example.org"
        vm.includeWWW = true
        vm.parameterValues["backend"] = "3080"
        var req = try vm.request(previewOnly: true)
        req.path = testRoot.appending(path: "sites-available/demo.example.org.conf").path
        let tool = try RemoteTool.python(.web)
        let loader = """
        import sys
        env = {"__name__": "offline"}
        exec(compile(sys.stdin.buffer.read(int(sys.argv[1])), "web", "exec"), env)
        # macOS temp folders can use the /var alias for /private/var.
        env['NGINX'] = env['Path'](sys.argv[2]).resolve()
        request = env['json'].load(sys.stdin)
        request['path'] = str(env['Path'](request['path']).resolve())
        print(env['json'].dumps(env['web_project'](request)))
        """
        let process = try Command("/usr/bin/env", ["python3", "-I", "-c", loader, String(tool.source.count), testRoot.path],
                                  data: tool.input(JSONEncoder().encode(req)))
        let response = try await process.result().checked()
        let preview = try JSONDecoder().decode(SitePreview.self, from: Data(response.utf8))
        let output = try item.example(system: ["domain": vm.host, "server_names": vm.domains.joined(separator: " ")],
                                      values: vm.parameterValues)
        XCTAssertEqual(preview.files.first?.text, output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(req.path)))
    }

    func testTemplateEditorWithAppControls() async throws {
        let initial = proxy()
        let host = NSHostingView(rootView: TemplateEditor(draft: TemplateDraft(original: initial), store: TemplateStore()))
        host.sizingOptions = []
        let size = CGSize(width: LayoutMetrics.documentWidth, height: LayoutMetrics.editorHeight)
        let window = TestWindow(size: size)
        window.contentView = host
        defer { window.detach() }
        try await Task.sleep(for: .milliseconds(120))
        host.layoutSubtreeIfNeeded()
        let tabs = try XCTUnwrap(descendants(PanelTabControl.self, in: host).first)
        XCTAssertEqual(tabs.segments.segmentCount, 3)
        let editor = try XCTUnwrap(descendants(NSTextView.self, in: host).first)
        XCTAssertEqual(editor.string, initial.source)
        XCTAssertTrue(editor.enclosingScrollView?.rulersVisible == true)
        XCTAssertGreaterThan(editor.bounds.width, 420)
        let range = (initial.source as NSString).range(of: "server {")
        editor.setSelectedRange(NSRange(location: NSMaxRange(range), length: 0))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(editor.string.contains("server {\n    \n"))
        let edited = editor.string
        for index in [1, 2, 0] {
            tabs.segments.selectedSegment = index
            XCTAssertTrue(tabs.segments.sendAction(tabs.segments.action, to: tabs.segments.target))
            try await Task.sleep(for: .milliseconds(90))
            host.layoutSubtreeIfNeeded()
            let preview = descendants(PanelTabControl.self, in: host).first { $0 !== tabs }
            XCTAssertEqual(preview != nil, index == 2)
            if index == 0 {
                let reopened = try XCTUnwrap(descendants(NSTextView.self, in: host).first)
                XCTAssertEqual(reopened.string, edited)
            } else {
                XCTAssertFalse(editor.isDescendant(of: host))
            }
            let scroll = try XCTUnwrap(descendants(NSScrollView.self, in: host).first)
            XCTAssertLessThanOrEqual(try XCTUnwrap(scroll.documentView).bounds.width, scroll.bounds.width + 1)
        }
    }
}
