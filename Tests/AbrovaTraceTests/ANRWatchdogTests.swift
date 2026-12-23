import XCTest
@testable import AbrovaTrace

/// The ANR watchdog: one report per hang, however long the hang lasts.
final class ANRWatchdogTests: XCTestCase {

    private func checks(_ ping: inout MainThreadPing, _ times: [Double]) -> [MainThreadPing.Step] {
        return times.map { ping.check(now: $0) }
    }

    func testAHangIsReportedOnceHoweverLong() {
        var ping = MainThreadPing(timeout: 5, interval: 1)
        XCTAssertEqual(checks(&ping, Array(0...30).map(Double.init)), [.ask(1), .wait, .wait, .wait, .wait, .report] + Array(repeating: .wait, count: 25))
    }

    func testAShorterHangIsNotReported() {
        var ping = MainThreadPing(timeout: 5, interval: 1)
        XCTAssertFalse(checks(&ping, [0, 1, 2, 3, 4]).contains(.report))
        ping.answered(1)
        XCTAssertEqual(checks(&ping, [5, 6, 7, 8, 9]), [.ask(2), .wait, .wait, .wait, .wait])
    }

    func testAHangAfterTheMainThreadAnsweredReportsAgain() {
        var ping = MainThreadPing(timeout: 5, interval: 1)
        XCTAssertTrue(checks(&ping, [0, 1, 2, 3, 4, 5]).contains(.report))
        ping.answered(1)
        XCTAssertEqual(checks(&ping, [6, 7, 8, 9, 10, 11]), [.ask(2), .wait, .wait, .wait, .wait, .report])
    }

    func testComingBackFromSuspensionIsNotAHang() {
        // Suspended for an hour with a question out; the main thread is busy for a second when the app comes back.
        var ping = MainThreadPing(timeout: 5, interval: 1)
        XCTAssertEqual(checks(&ping, [0, 3600, 3600.2, 3601.2]), [.ask(1), .wait, .wait, .wait])
        ping.answered(1)
        XCTAssertEqual(ping.check(now: 3602.2), .ask(2))
    }

    func testALateAnswerToAnEarlierQuestionIsNotTaken() {
        var ping = MainThreadPing(timeout: 5, interval: 1)
        XCTAssertEqual(ping.check(now: 0), .ask(1))
        ping.answered(1)
        XCTAssertEqual(ping.check(now: 1), .ask(2))
        ping.answered(1)
        XCTAssertEqual(ping.check(now: 2), .wait)
    }

    func testALongBlockBeforeTheFirstFrameIsNotReportedTheSameBlockAfterItIs() {
        // Launching: the main thread is busy for 10 s before the first frame; nothing is asked, nothing reported.
        var ping = MainThreadPing(timeout: 5, interval: 1)
        let launch = (0...10).map { ping.check(now: Double($0), watching: false) }
        XCTAssertEqual(launch, Array(repeating: .wait, count: 11))
        // On screen: the same block is a hang.
        XCTAssertEqual((11...16).map { ping.check(now: Double($0), watching: true) }, [.ask(1), .wait, .wait, .wait, .wait, .report])
    }

    func testAHangWhileADebuggerIsAttachedIsNotReported() {
        var ping = MainThreadPing(timeout: 5, interval: 1)
        XCTAssertEqual(ping.check(now: 0), .ask(1))
        // Stopped at a breakpoint from the second second on.
        XCTAssertFalse((1...10).map { ping.check(now: Double($0), watching: false) }.contains(.report))
        // The debugger lets go; the same stop is still not a hang.
        XCTAssertFalse((11...20).map { ping.check(now: Double($0)) }.contains(.report))
        // The main thread answers; a later hang is reported.
        ping.answered(1)
        XCTAssertEqual((21...26).map { ping.check(now: Double($0)) }, [.ask(2), .wait, .wait, .wait, .wait, .report])
    }

    func testTheStackIsTheMainThreads() {
        let read = expectation(description: "read")
        var symbols: [String] = []
        DispatchQueue.global().async {
            symbols = NativeCrashReporter.shared.mainThreadStack()?.symbols ?? []
            read.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.5)
        wait(for: [read], timeout: 20)
        #if canImport(CrashReporter)
        XCTAssertTrue(symbols.contains { $0.contains("sleepForTimeInterval") } && symbols.contains { $0.contains("ANRWatchdog") }, symbols.joined(separator: "\n"))
        #endif
    }

    func testALongHangIsReportedOnce() {
        let watchdog = ANRWatchdogService.makeForTesting()
        var reports = 0
        let blocked = expectation(description: "hang reported")
        blocked.assertForOverFulfill = false
        watchdog.start(timeoutMs: 500) { _ in
            reports += 1
            blocked.fulfill()
        }
        // Block the main thread for six timeouts.
        Thread.sleep(forTimeInterval: 3.0)
        wait(for: [blocked], timeout: 2)
        // Let the queued checks run out, then make sure nothing else arrived.
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        watchdog.stop()
        XCTAssertEqual(reports, 1)
    }

    func testAWatchdogHeldUpAfterAHangDoesNotReportAnother() {
        // Reporting takes time (the report is written), and the process can be suspended: checks that were due
        // meanwhile must not be taken for a main thread that does not answer.
        let watchdog = ANRWatchdogService.makeForTesting()
        var reports = 0
        watchdog.start(timeoutMs: 500) { _ in
            reports += 1
            Thread.sleep(forTimeInterval: 2.0)
        }
        Thread.sleep(forTimeInterval: 2.0)
        // A main thread that works, in pieces shorter than the timeout.
        let end = Date().addingTimeInterval(5)
        while Date() < end {
            Thread.sleep(forTimeInterval: 0.25)
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
        watchdog.stop()
        XCTAssertEqual(reports, 1)
    }
}
