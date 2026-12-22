import XCTest
@testable import AbrovaTrace

/// Every error report says its kind, and that kind is the one the server
/// works out from the same report without it.
final class IssueKindTests: XCTestCase {

    private struct TestError: Error {}

    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("abrova-trace-kind-\(UUID().uuidString)", isDirectory: true)
        StubURLProtocol.reset(fallback: .status(201))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        StubURLProtocol.reset()
        super.tearDown()
    }

    // MARK: Helpers

    private func makeStore() -> OfflineErrorStore {
        return OfflineErrorStore(fileURL: directory.appendingPathComponent(OfflineErrorStore.fileName))
    }

    private func makeClient(store: OfflineErrorStore? = nil) -> AbrovaTraceClient {
        let config = AbrovaTraceConfig(
            apiKey: "ab_live_kind_test_key",
            httpTimeout: 5,
            enableOfflineStorage: true,
            apiUrl: "https://trace.test.invalid"
        )
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [StubURLProtocol.self]
        return AbrovaTraceClient(
            config: config,
            sessionConfiguration: sessionConfiguration,
            offlineStore: store ?? makeStore()
        )
    }

    /// The JSON body the client sends for an error report.
    private func sentBody(_ error: AbrovaTraceError) throws -> [String: Any] {
        let done = expectation(description: "send")
        makeClient().sendError(error) { _ in done.fulfill() }
        wait(for: [done], timeout: 10)
        let request = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(request.url?.path, "/api/errors")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
    }

    /// The server's rule, kept here as a table: what it computes for a report
    /// that has no `kind`.
    private func serverKind(level: String, platform: String = "ios", extra: [String: Any]) -> String {
        return IssueKind.infer(level: level, platform: platform, extra: extra).rawValue
    }

    // MARK: (a) automatic reports

    func testUncaughtExceptionIsACrash() throws {
        let exception = NSException(name: .invalidArgumentException, reason: "boom", userInfo: nil)
        let error = AbrovaTraceError.from(
            exception: exception,
            message: "NSInvalidArgumentException: boom",
            extra: ["error_type": "uncaught_exception"]
        ).withKind(.crash)

        // Today's report, without the field, is a crash on the server too.
        XCTAssertEqual(serverKind(level: error.level, extra: error.extra), "crash")
        let body = try sentBody(error)
        XCTAssertEqual(body["kind"] as? String, "crash")
        XCTAssertEqual(body["level"] as? String, "fatal")
        XCTAssertEqual((body["extra"] as? [String: Any])?["error_type"] as? String, "uncaught_exception")
    }

    func testUncaughtExceptionKindIsTheSameWithoutWithKind() {
        let exception = NSException(name: .genericException, reason: nil, userInfo: nil)
        let error = AbrovaTraceError.from(exception: exception, extra: ["error_type": "uncaught_exception"])
        XCTAssertEqual(error.kind, .crash)
    }

    func testNativeCrashIsACrash() throws {
        let error = AbrovaTraceError.nativeCrash(crashInfo: "SIGSEGV", signal: "SIGSEGV")
        XCTAssertEqual(serverKind(level: error.level, extra: error.extra), "crash")
        let body = try sentBody(error)
        XCTAssertEqual(body["kind"] as? String, "crash")
        XCTAssertEqual(body["level"] as? String, "fatal")
    }

    func testPLCrashReportShapedErrorIsACrash() {
        // The shape NativeCrashReporter builds from a crash report.
        let error = AbrovaTraceError(
            message: "SIGABRT",
            extra: ["error_type": "native_crash", "signal": "SIGABRT", "crash_reporter": "plcrashreporter"],
            level: MessageLevel.fatal.rawValue,
            kind: .crash
        )
        XCTAssertEqual(serverKind(level: error.level, extra: error.extra), error.kind.rawValue)
    }

    func testAnrIsAFreeze() throws {
        let error = AbrovaTraceError.anr(stackTrace: "main", anrDurationMs: 5000)
        XCTAssertEqual(serverKind(level: error.level, extra: error.extra), "freeze")
        let body = try sentBody(error)
        XCTAssertEqual(body["kind"] as? String, "freeze")
        XCTAssertEqual(body["level"] as? String, "error")
        XCTAssertEqual((body["extra"] as? [String: Any])?["error_type"] as? String, "anr")
    }

    // MARK: (b) manual capture, default

    func testCapturedErrorIsAnErrorWithUnchangedLevel() throws {
        let error = AbrovaTraceError.from(error: TestError())
        XCTAssertEqual(error.level, "error")
        XCTAssertEqual(serverKind(level: error.level, extra: error.extra), "error")
        let body = try sentBody(error)
        XCTAssertEqual(body["kind"] as? String, "error")
        XCTAssertEqual(body["level"] as? String, "error")
    }

    func testCapturedNSExceptionKeepsFatalLevelAndIsAnError() throws {
        let exception = NSException(name: .rangeException, reason: "out of range", userInfo: nil)
        let error = AbrovaTraceError.from(exception: exception)
        XCTAssertEqual(error.level, "fatal")
        XCTAssertEqual(serverKind(level: error.level, extra: error.extra), "error")
        let body = try sentBody(error)
        XCTAssertEqual(body["kind"] as? String, "error")
        XCTAssertEqual(body["level"] as? String, "fatal")
    }

    // MARK: (c) level: .warning

    func testWarningLevelGivesWarningKindAndLevel() throws {
        let error = AbrovaTraceError.from(error: TestError()).withLevel(.warning)
        let body = try sentBody(error)
        XCTAssertEqual(body["kind"] as? String, "warning")
        XCTAssertEqual(body["level"] as? String, "warning")
    }

    func testWarningLevelOnNSException() {
        let exception = NSException(name: .genericException, reason: "minor", userInfo: nil)
        let error = AbrovaTraceError.from(exception: exception).withLevel(.warning)
        XCTAssertEqual(error.kind, .warning)
        XCTAssertEqual(error.level, "warning")
    }

    func testOtherLevelsKeepErrorKind() {
        let exception = NSException(name: .genericException, reason: "x", userInfo: nil)
        let error = AbrovaTraceError.from(exception: exception).withLevel(.error)
        XCTAssertEqual(error.level, "error")
        XCTAssertEqual(error.kind, .error)
        XCTAssertEqual(AbrovaTraceError.from(error: TestError()).withLevel(.info).kind, .error)
    }

    func testWithLevelKeepsEverythingElse() {
        let original = AbrovaTraceError.from(error: TestError(), message: "m", extra: ["a": 1], tags: ["t": "v"])
        let changed = original.withLevel(.warning)
        XCTAssertEqual(changed.eventId, original.eventId)
        XCTAssertEqual(changed.message, original.message)
        XCTAssertEqual(changed.stackTrace, original.stackTrace)
        XCTAssertEqual(changed.timestamp, original.timestamp)
        XCTAssertEqual(changed.tags, original.tags)
        XCTAssertEqual(changed.extra["error_type"] as? String, original.extra["error_type"] as? String)
    }

    func testPublicCaptureCallsCompile() {
        // Not initialized here: each call reports false and sends nothing.
        let exception = NSException(name: .genericException, reason: "x", userInfo: nil)
        var results: [Bool] = []
        AbrovaTrace.shared.captureError(TestError()) { results.append($0) }
        AbrovaTrace.shared.captureError(TestError(), message: "m", extra: [:], tags: [:]) { results.append($0) }
        AbrovaTrace.shared.captureError(TestError(), level: .warning) { results.append($0) }
        AbrovaTrace.shared.captureError(TestError(), message: "m", level: .error, extra: ["k": 1], tags: ["t": "v"])
        AbrovaTrace.shared.captureException(exception) { results.append($0) }
        AbrovaTrace.shared.captureException(exception, level: .warning) { results.append($0) }
        AbrovaTrace.shared.captureMessage("hi", level: .warning) { results.append($0) }
        XCTAssertEqual(results, [false, false, false, false, false, false])
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    // MARK: Messages are sent as before

    func testMessagesDoNotCarryKind() throws {
        let done = expectation(description: "message")
        makeClient().sendMessage(AbrovaTraceError.message("hello", level: .warning)) { _ in done.fulfill() }
        wait(for: [done], timeout: 10)
        let request = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(request.url?.path, "/api/messages")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        XCTAssertNil(body["kind"])
        XCTAssertEqual(body["level"] as? String, "warning")
    }

    // MARK: Same answers as the server's rule

    func testInferenceMatchesTheServerRule() {
        let cases: [(String, String, [String: Any], String)] = [
            ("error", "ios", [:], "error"),
            ("fatal", "ios", [:], "error"),
            ("info", "ios", [:], "error"),
            ("debug", "ios", [:], "error"),
            ("warning", "ios", [:], "warning"),
            ("warn", "ios", [:], "warning"),
            ("", "ios", ["level": "warning"], "warning"),
            ("error", "ios", ["level": "warning"], "error"),
            ("error", "ios", ["error_type": "anr"], "freeze"),
            ("fatal", "ios", ["error_type": "native_crash", "exit_reason": "anr"], "freeze"),
            ("error", "ios", ["crashType": "unresponsive"], "freeze"),
            ("error", "ios", ["error_type": "uncaught_exception"], "crash"),
            ("error", "ios", ["error_type": "uncaughtException"], "crash"),
            ("error", "ios", ["error_type": "async_zone_error"], "crash"),
            ("error", "ios", ["error_type": "isolate_error"], "crash"),
            ("error", "ios", ["error_type": "isolate_error_unexpected_format"], "crash"),
            ("fatal", "ios", ["error_type": "native_crash"], "crash"),
            ("warning", "ios", ["error_type": "native_crash"], "crash"),
            ("error", "ios", ["crashType": "abnormal_termination"], "crash"),
            ("error", "ios", ["errorBoundary": true], "crash"),
            ("error", "ios", ["errorBoundary": 1], "error"),
            ("error", "ios", ["errorBoundary": "true"], "error"),
            ("error", "flutter", ["library": "widgets library"], "crash"),
            ("error", "flutter-ios", ["widget_tree": "..."], "crash"),
            ("error", "ios", ["library": "widgets library"], "error"),
            ("error", "flutter", ["error_type": "StateError", "library": "x"], "error"),
            ("warning", "ios", ["error_type": "MyError"], "warning"),
            ("error", "ios", ["error_type": "TestError"], "error"),
            ("error", "ios", ["error_type": 5], "error"),
        ]
        for (level, platform, extra, expected) in cases {
            XCTAssertEqual(serverKind(level: level, platform: platform, extra: extra), expected,
                           "level=\(level) platform=\(platform) extra=\(extra)")
        }
    }

    func testExplicitKindWins() {
        let error = AbrovaTraceError(message: "m", level: "warning", kind: .crash)
        XCTAssertEqual(error.kind, .crash)
        XCTAssertEqual(error.toDictionary()["kind"] as? String, "crash")
    }

    // MARK: (d) offline reports

    func testStoredReportKeepsItsKind() throws {
        StubURLProtocol.reset(fallback: .failure(.notConnectedToInternet))
        let store = makeStore()
        let client = makeClient(store: store)
        let done = expectation(description: "send offline")
        client.sendError(AbrovaTraceError.anr(stackTrace: "main", anrDurationMs: 5000)) { _ in done.fulfill() }
        wait(for: [done], timeout: 10)

        // Wait for the write, then read the file from disk with a new store.
        XCTAssertEqual(store.snapshot().count, 1)
        let entry = try XCTUnwrap(makeStore().snapshot().first)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: entry.body) as? [String: Any])
        XCTAssertEqual(body["kind"] as? String, "freeze")
    }

    func testOldStoredReportWithoutKindStillLoadsAndSends() throws {
        // A file written by an earlier SDK version: bodies have no kind.
        let oldBody = "{\"message\":\"old report\",\"platform\":\"ios\",\"level\":\"error\",\"extra\":{\"error_type\":\"native_crash\"}}"
        let file: [[String: String]] = [["id": "old-1", "body": oldBody]]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: file)
            .write(to: directory.appendingPathComponent(OfflineErrorStore.fileName))

        let store = makeStore()
        XCTAssertEqual(store.snapshot().count, 1)

        StubURLProtocol.reset(fallback: .status(201))
        let client = makeClient(store: store)
        let done = expectation(description: "resend")
        client.flushOfflineErrors { done.fulfill() }
        wait(for: [done], timeout: 10)

        let request = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(request.url?.path, "/api/errors")
        // Sent byte for byte as stored, without a kind (the server works it out).
        XCTAssertEqual(request.body, Data(oldBody.utf8))
        XCTAssertTrue(store.snapshot().isEmpty)
    }
}
