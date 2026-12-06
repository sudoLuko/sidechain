import XCTest
@testable import SidechainCore

final class DisplayNameTests: XCTestCase {
    private func name(app: String? = nil, exe: String? = nil, bundle: String? = nil, id: String = "id") -> String {
        MicMonitor.displayName(appName: app, executable: exe, bundleID: bundle, identity: id)
    }

    func testAppNameWins() {
        XCTAssertEqual(name(app: "Zoom", exe: "zoom.us", bundle: "us.zoom.xos"), "Zoom")
    }

    func testExecutableNameUsedWhenNoAppName() {
        XCTAssertEqual(name(exe: "ffmpeg"), "ffmpeg")
    }

    func testVersionNamedExecutableFallsBackToBundleID() {
        XCTAssertEqual(name(exe: "2.1.337", bundle: "com.anthropic.claude-code"), "Claude Code")
    }

    func testVersionNamedExecutableWithoutBundleIDFallsBackToIdentity() {
        XCTAssertEqual(name(exe: "2.1.337", id: "2.1.337"), "2.1.337")
    }

    func testNothingKnownFallsBackToIdentity() {
        XCTAssertEqual(name(id: "pid-42"), "pid-42")
    }
}
