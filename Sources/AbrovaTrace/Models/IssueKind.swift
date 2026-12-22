import Foundation

/// What an error report is, as Abrova Trace sorts it: a crash, a freeze,
/// an error or a warning. Sent as `kind` with every error report.
public enum IssueKind: String {
    /// The app died from an error nobody caught (uncaught exception, native crash).
    case crash = "crash"
    /// The app stopped answering (main thread blocked).
    case freeze = "freeze"
    /// Caught and reported by the app. The default.
    case error = "error"
    /// Reported by the app as a warning.
    case warning = "warning"

    private static let crashTypes: Set<String> = [
        "uncaught_exception",
        "uncaughtException",
        "async_zone_error",
        "isolate_error",
        "isolate_error_unexpected_format",
        "native_crash"
    ]

    /// The kind of a report that does not say it, read from the marks it
    /// carries (`extra.error_type` and a few others, then `level`).
    static func infer(level: String, platform: String, extra: [String: Any]) -> IssueKind {
        let type = extra["error_type"] as? String ?? ""

        if type == "anr"
            || (extra["exit_reason"] as? String) == "anr"
            || (extra["crashType"] as? String) == "unresponsive" {
            return .freeze
        }

        if crashTypes.contains(type) { return .crash }
        if (extra["crashType"] as? String) == "abnormal_termination" { return .crash }
        if isJSONTrue(extra["errorBoundary"]) { return .crash }
        if type.isEmpty && platform.hasPrefix("flutter")
            && (extra["library"] != nil || extra["widget_tree"] != nil) {
            return .crash
        }

        let lvl = !level.isEmpty ? level : (extra["level"] as? String ?? "")
        if lvl == "warning" || lvl == "warn" { return .warning }
        return .error
    }

    /// True only for a value that is sent as the JSON literal `true`
    /// (a number 1 is not).
    private static func isJSONTrue(_ value: Any?) -> Bool {
        guard let value = value else { return false }
        if let flag = value as? Bool, type(of: value) == Bool.self { return flag }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue
        }
        return false
    }
}
