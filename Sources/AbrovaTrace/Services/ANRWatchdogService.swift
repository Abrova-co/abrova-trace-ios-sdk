import Foundation

/// ANR (Application Not Responding) Watchdog Service
/// Detects main thread hangs that could cause the app to appear frozen
public class ANRWatchdogService: @unchecked Sendable {

    /// Shared instance
    public static let shared = ANRWatchdogService()

    /// ANR timeout in milliseconds (default: 5000ms = 5 seconds)
    private var timeoutMs: Int64 = 5000

    /// Timer for monitoring main thread
    private var watchdogTimer: DispatchSourceTimer?

    /// The question out to the main thread; one at a time
    private var ping = MainThreadPing()

    /// Guards `ping` and `anrCallback`
    private let lock = NSLock()

    /// Is the watchdog running
    private var isRunning = false

    /// Callback when ANR is detected
    private var anrCallback: ((String) -> Void)?

    /// The main thread's addresses in the report being handed to the callback
    private(set) var mainThreadAddresses: [String] = []

    /// Watchdog queue
    private let watchdogQueue = DispatchQueue(label: "ir.abrova.trace.anrwatchdog", qos: .utility)

    private init() {}

    /// A separate watchdog for tests; the app uses `shared`.
    static func makeForTesting() -> ANRWatchdogService { ANRWatchdogService() }

    /// Start the ANR watchdog
    /// - Parameters:
    ///   - timeoutMs: ANR detection timeout in milliseconds (default: 5000)
    ///   - callback: Callback when ANR is detected with stack trace
    public func start(timeoutMs: Int64 = 5000, callback: @escaping (String) -> Void) {
        guard !isRunning else {
            logDebug("ANR Watchdog already running")
            return
        }

        let intervalMs = max(Int(timeoutMs / 5), 1)
        self.timeoutMs = timeoutMs
        lock.lock()
        self.anrCallback = callback
        self.ping = MainThreadPing(timeout: Double(timeoutMs) / 1000, interval: Double(intervalMs) / 1000)
        lock.unlock()
        self.isRunning = true

        // Create watchdog timer on background queue
        watchdogTimer = DispatchSource.makeTimerSource(queue: watchdogQueue)
        watchdogTimer?.schedule(deadline: .now(), repeating: .milliseconds(intervalMs))

        watchdogTimer?.setEventHandler { [weak self] in
            self?.checkMainThread()
        }

        watchdogTimer?.resume()

        logDebug("ANR Watchdog started with timeout: \(timeoutMs)ms")
    }

    /// Stop the ANR watchdog
    public func stop() {
        guard isRunning else { return }

        watchdogTimer?.cancel()
        watchdogTimer = nil
        isRunning = false
        lock.lock()
        anrCallback = nil
        lock.unlock()

        logDebug("ANR Watchdog stopped")
    }

    /// Check main thread responsiveness
    private func checkMainThread() {
        lock.lock()
        let step = ping.check(now: ProcessInfo.processInfo.systemUptime)
        lock.unlock()

        switch step {
        case .ask(let id):
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.lock.lock()
                self.ping.answered(id)
                self.lock.unlock()
            }
        case .report:
            handleANRDetected()
        case .wait:
            break
        }
    }

    /// Handle ANR detection
    private func handleANRDetected() {
        logWarn("ANR detected - main thread blocked for >\(timeoutMs)ms")

        // Capture main thread stack trace
        let (stackTrace, addresses) = captureMainThreadStackTrace()
        mainThreadAddresses = addresses

        // Add breadcrumb
        BreadcrumbService.shared.addSystem("ANR detected", data: [
            "duration_ms": timeoutMs,
            "stack_trace": stackTrace
        ])

        // Notify callback
        lock.lock()
        let callback = anrCallback
        lock.unlock()
        callback?(stackTrace)
    }

    /// The main thread's stack. (The stack of this queue's thread, which is
    /// where this runs, would say nothing about the hang.)
    private func captureMainThreadStackTrace() -> (String, [String]) {
        guard let main = NativeCrashReporter.shared.mainThreadStack() else {
            return ("Main Thread Stack Trace:\n(not available)", [])
        }
        return ("Main Thread Stack Trace:\n" + StackTraceParser.formatReadable(main.symbols), main.addresses)
    }

    /// Check if watchdog is running
    public var isActive: Bool {
        return isRunning
    }
}

/// A question to the main thread and how long it has waited for its answer. One question is out at a time, so a hang is
/// reported once however long it lasts. Only time in which the checks really ran counts: after the process was suspended,
/// or the watchdog was held up, a late check is not a main thread that did not answer.
struct MainThreadPing {
    enum Step: Equatable { case ask(Int), report, wait }

    var timeout = 5.0
    var interval = 1.0
    private var id = 0
    private var isOut = false
    private var isReported = false
    private var waited = 0.0
    private var lastCheck = 0.0

    init(timeout: Double = 5.0, interval: Double = 1.0) {
        self.timeout = timeout
        self.interval = interval
    }

    mutating func check(now: Double) -> Step {
        let passed = min(max(now - lastCheck, 0), interval * 1.5)
        lastCheck = now
        guard isOut else {
            id += 1
            isOut = true
            isReported = false
            waited = 0
            return .ask(id)
        }
        waited += passed
        // A hair under the timeout: the checks come on its multiples.
        guard !isReported, waited >= timeout - interval * 0.1 else { return .wait }
        isReported = true
        return .report
    }

    mutating func answered(_ answer: Int) {
        if answer == id { isOut = false }
    }
}
