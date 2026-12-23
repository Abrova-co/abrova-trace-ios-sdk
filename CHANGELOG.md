# Changelog

## 0.4.2 - 2026-12-24

- Errors kept on the device while it could not reach the server are sent while the app runs: they are tried again every minute until none is left, not only at the next launch or after the next error that goes through. Reports the server refuses for good are dropped and the others kept, as before; each keeps its event id and the time it happened.

## 0.4.1 - 2026-12-24

- No false freeze (ANR) reports while the app launches. The freeze watch begins once the app is active and has drawn its first frame; a launch that keeps the main thread busy for more than the timeout was reported as a freeze.
- Nothing is reported while a debugger is attached: a breakpoint stops the main thread on purpose.
- Freezes while the app is on screen are reported as before. On macOS the watch starts at once, as before. A timeout under 1 second is raised to 1 second.

## 0.4.0 - 2026-12-22

- Every error report says what it is: a crash (uncaught exception or native crash), a freeze (main thread blocked), an error or a warning, so Abrova Trace can show them apart.
- `captureError` and `captureException` take an optional `level`. Pass `.warning` to report a handled problem as a warning: `AbrovaTrace.shared.captureError(error, level: .warning)`. Without it, reports are sent as before.

## 0.3.2 - 2026-11-30

- A wrong key or setting turns the SDK off and says why in the log, instead of stopping the app.
- An uncaught `NSException` has its name and reason as the title (it was the signal).
- An exception handler the app installed before the SDK still runs, and a crashing app waits 3 seconds at most for its report; unsent, it is kept for the next launch.
- Extras and tags can be set from any thread while an error is reported.
- A frozen screen report has the main thread's stack (it was the watchdog's own), the session, the user, breadcrumbs and tags.
- A hang is measured from its own start, and an app that comes back from suspension, or is busy right after a hang, is not reported as frozen.

## 0.3.1 - 2026-11-30

- An error the server could not take (408, 429, 5xx) is kept and sent later, as an offline error is.

## 0.3.0 - 2026-11-14

- Release health: the SDK reports app sessions, so Abrova Trace shows crash-free sessions and users per release. A session starts at launch and again after 30 minutes in the background; it counts as crashed after an uncaught exception or a native crash. Only a random install id made by the SDK is sent, never a device id. On by default; turn it off with `enableReleaseHealth: false`.
- Errors carry the id of the current session.

## 0.2.5 - 2026-10-28

- One hang is one ANR report. Before, a report was sent every few seconds for as long as the main thread stayed blocked.

## 0.2.4 - 2026-10-06

- A report that is sent again is counted once: every error carries an `event_id` that stays the same on each attempt.

## 0.2.3 - 2026-10-05

- `initialize` no longer waits for the network: the crash report of the previous session is sent in the background.
- A crash report is kept and sent on a later launch when the server or the network fails.
- `enableOfflineStorage` works: errors that cannot be sent while offline are kept (up to 100) and sent later.

## 0.2.1 - 2026-10-05

First public release.

- Native crash reports (signals and Mach exceptions), sent on the next app launch.
- Automatic reporting of uncaught `NSException`s and main-thread hangs.
- `captureError`, `captureException` and `captureMessage` for handled errors and messages, with user ID, tags and extra data.
- Breadcrumbs: automatic for app foreground/background, plus your own.
- Batched logging with six levels, from trace to fatal.
- HTTP request timing and breadcrumbs for `URLSession`.
- Performance spans for your own operations with `PerformanceTracker`.
- Swift Package Manager and CocoaPods support.
