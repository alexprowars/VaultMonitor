import SwiftUI
import XCTest
@testable import VaultMonitor

final class AgentTests: XCTestCase {
    private func status(_ arch: String = "amd64", installed: Bool = false, root: Bool = true,
                        version: String = "", digest: String = "") -> AgentStatus {
        AgentStatus(arch: arch, state: installed ? "active" : "absent", stamp: "expected",
                    version: version, digest: digest, installed: installed, enabled: installed,
                    healthy: installed, root: root, canSudo: !root, now: 123,
                    config: .init(format: "vaultmonitor-agent-v1", sampleSeconds: 5, flushSeconds: 300, retentionDays: 30),
                    health: nil)
    }

    private func split(_ request: AgentRequest) throws -> ([String: Any], Data) {
        let data = try request.input()
        let end = try XCTUnwrap(data.firstIndex(of: 10))
        let header = try XCTUnwrap(JSONSerialization.jsonObject(with: data[..<end]) as? [String: Any])
        return (header, Data(data.dropFirst(end + 1)))
    }

    func testReadOnlyStatusAndExplicitCleanup() throws {
        let current = status(installed: true, root: false)
        let (header, payload) = try split(AgentRequest(.status, current: current, password: "discard", deleteHistory: true))
        XCTAssertEqual(header as? [String: String], ["action": "status"])
        XCTAssertTrue(payload.isEmpty)
        let (keep, data) = try split(AgentRequest(.uninstall, current: current))
        XCTAssertEqual(keep["deleteHistory"] as? Bool, false)
        XCTAssertEqual(keep["deleteConfig"] as? Bool, false)
        XCTAssertEqual(keep["stamp"] as? String, current.stamp)
        XCTAssertTrue(data.isEmpty)
        let (remove, _) = try split(AgentRequest(.uninstall, current: current, deleteHistory: true))
        XCTAssertEqual(remove["deleteHistory"] as? Bool, true)
        XCTAssertEqual(remove["deleteConfig"] as? Bool, false)
        XCTAssertThrowsError(try AgentRequest(.uninstall).input())
    }

    func testBundledImagesAndUpdateEligibility() throws {
        let release = try AgentRelease.bundled()
        XCTAssertEqual(Set(release.images.keys), ["amd64", "arm64"])
        for (arch, image) in release.images {
            let (header, payload) = try split(AgentRequest(.install, current: status(arch), password: "discard"))
            XCTAssertEqual(header["arch"] as? String, arch)
            XCTAssertEqual(header["sha256"] as? String, image.sha256)
            XCTAssertEqual(header["version"] as? String, release.version)
            XCTAssertEqual(header["size"] as? Int, image.size)
            XCTAssertNil(header["password"])
            XCTAssertEqual(payload.count, image.size)
            XCTAssertEqual(Array(payload.prefix(2)), [0x1f, 0x8b])
            XCTAssertFalse(release.canUpdate(status(arch)))
            XCTAssertFalse(release.canUpdate(status(arch, installed: true, version: "999.0.0")))
            XCTAssertFalse(release.canUpdate(status(arch, installed: true, version: release.version, digest: image.sha256)))
            XCTAssertTrue(release.canUpdate(status(arch, installed: true, version: release.version, digest: "different")))
            XCTAssertTrue(release.canUpdate(status(arch, installed: true, version: "0.0.1")))
        }
        XCTAssertThrowsError(try AgentRequest(.install, current: status("unknown")).input())
    }

    func testSecretAndSettingsOnlyTravelOnStdin() throws {
        let secret = "sample-'$ test"
        let current = status(installed: true, root: false)
        let tool = try RemoteTool.python(.agent)
        let (header, data) = try split(AgentRequest(.configure, current: current, config: current.config,
                                                 password: secret, deleteConfig: true, deleteHistory: true))
        XCTAssertNil(header["deleteConfig"])
        XCTAssertNil(header["deleteHistory"])
        XCTAssertEqual(header["password"] as? String, secret)
        XCTAssertEqual((header["config"] as? [String: Any])?["flushSeconds"] as? Int, 300)
        XCTAssertTrue(data.isEmpty)
        XCTAssertFalse(tool.command.contains(secret))
    }

    @MainActor func testSettingsAndConfirmationSizesInBothLanguages() throws {
        let release = try AgentRelease.bundled()
        let model = Workspace()
        let old = Localization.shared.selection.language
        defer { Localization.shared.select(old) }
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            XCTAssertTrue(SettingsSection.monitoring.matches("SQLite"))
            XCTAssertTrue(SettingsSection.monitoring.matches(language == .ru ? "агент" : "agent"))
            for action in [AgentAction.install, .update, .stop, .restart, .configure, .uninstall] {
                let current = status(installed: action != .install, root: false)
                let sheet = AgentConfirmation(action: action, current: current, release: release,
                                              server: Server(name: "Vault", host: "vault.local"),
                                              config: current.config) { _ in }
                let host = NSHostingView(rootView: sheet.environment(model))
                let expectedWidth = action == .configure ? LayoutMetrics.formWidth : LayoutMetrics.promptWidth
                XCTAssertEqual(host.fittingSize.width, expectedWidth, accuracy: 1)
                XCTAssertLessThanOrEqual(host.fittingSize.height, LayoutMetrics.editorHeight + 1)
            }
        }
    }
}
