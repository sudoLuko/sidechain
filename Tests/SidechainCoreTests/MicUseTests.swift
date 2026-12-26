import XCTest
@testable import SidechainCore

final class MicUseTests: XCTestCase {
    func testAnAudioTapIsNotMicUse() {
        XCTAssertFalse(MicMonitor.isUsingMic(inputDevices: [], anyMicRunning: false))
    }

    func testAnInputDeviceIsMicUse() {
        XCTAssertTrue(MicMonitor.isUsingMic(inputDevices: [91], anyMicRunning: true))
        XCTAssertTrue(MicMonitor.isUsingMic(inputDevices: [91], anyMicRunning: false),
                      "the device can report running a moment after the process does")
    }

    func testAHiddenDeviceCountsWhileAMicIsRunning() {
        XCTAssertTrue(MicMonitor.isUsingMic(inputDevices: [], anyMicRunning: true))
    }
}
