import Darwin
import Foundation
import XCTest

@testable import AgentSessionsCore

/// `agentctl install`/`uninstall`: backups, the manifest, exact restores and refusals, all in a
/// throwaway home.
final class InstallerTests: XCTestCase {
    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    private func mode(_ url: URL) -> mode_t {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info.st_mode & 0o777 : 0
    }

    func testClaudeInstallBacksUpAndUninstallRestoresTheExactBytes() throws {
        let workspace = try TempWorkspace()
        let installer = Installer(paths: workspace.paths)
        let original = "{\n  \"model\": \"opus[1m]\",\n  \"theme\": \"auto\"\n}\n"
        let settings = try workspace.write(".claude/settings.json", lines: [original.dropLast().description])
        chmod(settings.path, 0o600)

        let plan = try installer.planInstall(.claude)
        XCTAssertTrue(plan.changes)
        XCTAssertTrue(plan.unifiedDiff().contains("+  \"hooks\": {"), plan.unifiedDiff())
        try installer.apply(plan, installing: true, nowMs: 1)
        let installed = try XCTUnwrap(text(settings))
        XCTAssertTrue(installed.contains("\(workspace.home.path)/.local/bin/agentctl hook claude"))
        XCTAssertEqual(mode(settings), 0o600, "permissions are kept")
        XCTAssertTrue(Coverage.installed(.claude, paths: workspace.paths))
        let entry = try XCTUnwrap(installer.manifest()[settings.path])
        XCTAssertEqual(entry.backup.flatMap { text(URL(fileURLWithPath: $0)) }, original)

        XCTAssertFalse(try installer.planInstall(.claude).changes, "installing twice changes nothing")

        let undo = try installer.planUninstall(.claude)
        XCTAssertEqual(undo.after, original)
        try installer.apply(undo, installing: false, nowMs: 2)
        XCTAssertEqual(text(settings), original)
        XCTAssertNil(installer.manifest()[settings.path])
    }

    func testUninstallAfterOtherEditsRemovesOnlyOurEntries() throws {
        let workspace = try TempWorkspace()
        let installer = Installer(paths: workspace.paths)
        try installer.apply(try installer.planInstall(.codex), installing: true, nowMs: 1)
        let hooks = workspace.paths.codexHooks
        let installed = try XCTUnwrap(text(hooks))
        // The user (or another tool) edits the file after install.
        let edited = installed.replacingOccurrences(of: "{\n  \"hooks\"", with: "{\n  \"note\": \"mine\",\n  \"hooks\"")
        try Data(edited.utf8).write(to: hooks)

        let undo = try installer.planUninstall(.codex)
        XCTAssertEqual(undo.after, "{\n  \"note\": \"mine\"\n}\n")
        try installer.apply(undo, installing: false, nowMs: 2)
        XCTAssertFalse(text(hooks)?.contains("agentctl") ?? true)
    }

    func testInstallLeavesSettingsSavedAfterPlanningUntouched() throws {
        let workspace = try TempWorkspace()
        let installer = Installer(paths: workspace.paths)
        let settings = try workspace.write(".claude/settings.json", lines: ["{}"])
        let plan = try installer.planInstall(.claude)
        let newer = Data(#"{"theme":"dark"}"#.utf8)
        try newer.write(to: settings)

        XCTAssertThrowsError(try installer.apply(plan, installing: true, nowMs: 1)) { error in
            XCTAssertEqual(error as? InstallError, .fileChanged(settings.path))
        }
        XCTAssertEqual(try Data(contentsOf: settings), newer)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.installDirectory.path))
    }

    func testReinstallAfterEditsNeverLetsUninstallRestoreTheOldBackup() throws {
        let workspace = try TempWorkspace()
        let installer = Installer(paths: workspace.paths)
        try installer.apply(try installer.planInstall(.codex), installing: true, nowMs: 1)
        let hooks = workspace.paths.codexHooks
        // The person adds a setting and removes the hook; then agentctl installs again.
        try Data("{\n  \"note\": \"mine\",\n  \"hooks\": {}\n}\n".utf8).write(to: hooks)
        try installer.apply(try installer.planInstall(.codex), installing: true, nowMs: 2)
        XCTAssertEqual(installer.manifest()[hooks.path]?.backupIsCurrent, false)

        let undo = try installer.planUninstall(.codex)
        XCTAssertNotNil(undo.after, "the file is kept, not deleted because it did not exist before the first install")
        try installer.apply(undo, installing: false, nowMs: 3)
        let left = try XCTUnwrap(text(hooks))
        XCTAssertTrue(left.contains("\"note\": \"mine\""), left)
        XCTAssertFalse(left.contains("agentctl"), left)
    }

    func testAdaptersAreWrittenOnlyOverTheirOwnFiles() throws {
        let workspace = try TempWorkspace()
        let installer = Installer(paths: workspace.paths)
        let pi = installer.target(.pi)
        try installer.apply(try installer.planInstall(.pi), installing: true, nowMs: 1)
        XCTAssertTrue(text(pi)?.contains(AdapterSources.marker) ?? false)
        XCTAssertFalse(try installer.planInstall(.pi).changes)
        try installer.apply(try installer.planUninstall(.pi), installing: false, nowMs: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pi.path), "a file that wasn't there is removed again")

        let omp = installer.target(.omp)
        try workspace.write(".omp/agent/extensions/agent-sessions.ts", lines: ["export default function () {}"])
        XCTAssertThrowsError(try installer.planInstall(.omp)) { error in
            XCTAssertEqual(error as? InstallError, .foreignFile(omp.path))
        }
        XCTAssertFalse(try installer.planUninstall(.omp).changes, "someone else's file is never removed")
    }

    func testRefusesSymlinksAndInvalidSettings() throws {
        let workspace = try TempWorkspace()
        let installer = Installer(paths: workspace.paths)
        let real = try workspace.write("dotfiles/settings.json", lines: ["{}"])
        try FileManager.default.createDirectory(
            at: workspace.paths.claudeSettings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: workspace.paths.claudeSettings, withDestinationURL: real)
        XCTAssertThrowsError(try installer.planInstall(.claude)) { error in
            XCTAssertEqual(error as? InstallError, .symlink(workspace.paths.claudeSettings.path))
        }

        try workspace.write(".codex/hooks.json", lines: ["{ \"hooks\": ["])
        XCTAssertThrowsError(try installer.planInstall(.codex)) { error in
            guard case .invalid = error as? InstallError else { return XCTFail("\(error)") }
        }
    }
}
