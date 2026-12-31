// ABOUTME: Tests for removing and purging workstreams.
// ABOUTME: Validates that a purge never touches the project's own directory.

@testable import FactoryFloor
import XCTest

@MainActor
final class WorkstreamArchiverTests: XCTestCase {
    func testPurgeWithoutWorktreeKeepsProjectDirectory() async throws {
        let projectDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: projectDir) }
        _ = GitOperations.initRepo(at: projectDir.path)
        XCTAssertTrue(GitOperations.isGitRepo(at: projectDir.path))

        // What a workstream looks like until its worktree has been created.
        let workstream = Workstream(name: "preparing", worktreePath: nil)
        var project = Project(name: "test", directory: projectDir.path, workstreams: [workstream])

        let removalStarted = expectation(forNotification: WorkstreamArchiver.archivingDidStart, object: nil)
        removalStarted.isInverted = true
        WorkstreamArchiver.purge(workstream.id, in: &project, surfaceCache: TerminalSurfaceCache(), tmuxPath: nil)
        await fulfillment(of: [removalStarted], timeout: 1)

        XCTAssertTrue(project.workstreams.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent(".git").path))
    }
}
