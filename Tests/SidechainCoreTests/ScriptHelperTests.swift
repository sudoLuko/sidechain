import XCTest
@testable import SidechainCore

/// Uses a real `osascript`, with scripts that touch no player.
final class ScriptHelperTests: XCTestCase {
    private let echo = """
    ObjC.import("Foundation");
    function run() {
      const data = $.NSFileHandle.fileHandleWithStandardInput.availableData;
      return data.length == 0 ? "" : $.NSString.alloc.initWithDataEncoding(data, 4);
    }
    """

    func testAnswersARequest() throws {
        let helper = try XCTUnwrap(ScriptHelper(script: echo))
        guard case .reply(let data) = helper.ask(["pause", "com.example.\"player\""], timeout: 5) else {
            return XCTFail("no reply")
        }
        XCTAssertEqual(try JSONSerialization.jsonObject(with: data) as? [String], ["pause", "com.example.\"player\""])
    }

    func testAHelperThatHasQuitIsReportedAndHarmless() throws {
        let helper = try XCTUnwrap(ScriptHelper(script: "function run() { throw new Error('gone'); }"))
        guard case .died = helper.ask(["pause"], timeout: 5) else { return XCTFail("expected .died") }
        let gone = try XCTUnwrap(ScriptHelper(script: "function run() { throw new Error('gone'); }"))
        Thread.sleep(forTimeInterval: 1)
        guard case .died = gone.ask(["pause"], timeout: 5) else { return XCTFail("expected .died") }
    }

    func testAHelperThatHangsIsStopped() throws {
        let helper = try XCTUnwrap(ScriptHelper(script: "function run() { delay(30); }"))
        let start = Date()
        guard case .timedOut = helper.ask(["pause"], timeout: 1) else { return XCTFail("expected .timedOut") }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }
}
