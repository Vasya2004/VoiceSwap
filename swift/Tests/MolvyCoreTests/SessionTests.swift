import XCTest
import MolvyChecks

final class SessionTests: XCTestCase {
    @MainActor func testInsertionRaces() async throws { try await runInsertionChecks() }
    func testCoreInvariants() throws { try runCoreChecks() }
    func testTextPipeline() throws { try runTextPipelineChecks() }
    func testHotkeys() throws { try runHotkeyChecks() }
    func testSignals() throws { try runSignalChecks() }
}
