// The command line of Fully's CLI edition, the only way to set it: there is no window. Run as fully-cli (a symlink to
// Fully.app/Contents/MacOS/Fully) or as Fully with a command:
//
//   fully-cli status [--json]       version, running state, this terminal's Accessibility grant, macOS's own
//                                   double-click setting, Open at Login
//   fully-cli fill [APP_NAME]       fills the frontmost (or named) app's focused window to the screen's visible frame
//   fully-cli login on|off          Open at Login (the window's switch)
//   fully-cli start | stop          start it in the background / quit it (the window's Quit)
//   fully-cli update                check for an update now and install it silently (the window's Check for Updates…)
//   fully-cli double-click-settings opens System Settings > Desktop & Dock at macOS's own double-click setting (the
//                                   window's Change…, shown while that setting is not None)
//   fully-cli --version | --help
//
// status and fill answer the same as the windowed Fully's fully-cli (github.com/geragarazagh/fully); status adds
// openAtLogin. The app itself is started with no command (double-click, `open`, the login agent) and runs in the background.

import AppKit
import ApplicationServices
import ServiceManagement

private let fullyCliName = "fully-cli"

private let fuAppBundle: Bundle = {
    // executableURL, not argv[0]: run by name from PATH (the Homebrew symlink) argv[0] is the bare name, and the bundle
    // three levels above it is the current folder's, not the app's (measured 2026-11-23: version 0, settings unread).
    let real = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    let appURL = real.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return Bundle(url: appURL) ?? .main
}()

private var fuID: String { fuAppBundle.bundleIdentifier ?? "com.geragaraza.fully" }
private var fuVersion: String { fuAppBundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

// Distributed notifications between fully-cli and the running app (updates.swift answers them).
let fuUpdateRequest = Notification.Name("com.geragaraza.fully.cli.update")
let fuUpdateReply = Notification.Name("com.geragaraza.fully.cli.update.reply")

// Open at Login is a launchd agent (Contents/Library/LaunchAgents in the bundle) that passes --login. The agent's copy
// only starts the app through `open` and exits, because launchd kills what it started when the agent is unregistered,
// and `login off` would take the running app down with it (the windowed Fully's way). --background: the app does not
// ask for Accessibility at login, as the windowed Fully does not show its window there.
func startInBackgroundIfAtLogin() {
    guard CommandLine.arguments.contains("--login") else { return }
    if !fuRunning() { fuOpen(["--background"]) }
    exit(0)
}

private func fullyAnswersForItself() -> Bool {
    typealias Lookup = @convention(c) (pid_t) -> pid_t
    let me = getpid()
    if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") {
        let r = unsafeBitCast(f, to: Lookup.self)(me)
        if r > 0 { return r == me }
    }
    return getppid() == 1
}

private func fuFail(_ s: String) -> Never {
    FileHandle.standardError.write(Data((s + "\n").utf8))
    exit(1)
}

private func fuJSON(_ obj: Any) -> Never {
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
          let text = String(data: data, encoding: .utf8) else { fuFail("Could not encode JSON.") }
    print(text)
    exit(0)
}

private func fuOthers() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: fuID).filter { $0.processIdentifier != getpid() }
}

private func fuRunning() -> Bool { !fuOthers().isEmpty }

// `open -g`: started by LaunchServices like a double-click, so it is a normal app process, not a child of this one, and
// it answers to Accessibility for itself (a child of a terminal would be credited to the terminal).
private func fuOpen(_ args: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-g", fuAppBundle.bundlePath] + (args.isEmpty ? [] : ["--args"] + args)
    try? p.run()
    p.waitUntilExit()
}

// Runs the main run loop until `done` or the time is up; true when done.
@MainActor private func fuWait(_ seconds: Double, _ done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if done() { return true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    return done()
}

private var fuLogin: SMAppService { SMAppService.agent(plistName: "\(fuID).login.plist") }

private func fmtRect(_ r: CGRect?) -> String {
    guard let r else { return "none" }
    return "\(Int(r.origin.x)),\(Int(r.origin.y)) \(Int(r.width))x\(Int(r.height))"
}

@MainActor func runFullyCLI(_ rawArgs: [String]) -> Bool {
    let exe = fuAppBundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String ?? "Fully"
    let named = URL(fileURLWithPath: rawArgs[0]).lastPathComponent != exe
    let rest = Array(rawArgs.dropFirst())
    let usage = """
    Usage: \(fullyCliName) status [--json]        prints version, running state, this terminal's Accessibility, macOS double-click setting and Open at Login
           \(fullyCliName) fill [APP_NAME]        fills the frontmost or named app's focused window to visibleFrame
           \(fullyCliName) login on|off           turns Open at Login on or off
           \(fullyCliName) start | stop           starts Fully in the background / quits it
           \(fullyCliName) update                 checks for an update now and installs it silently
           \(fullyCliName) double-click-settings  opens macOS's own title-bar double-click setting (Fully needs it set to None)
           \(fullyCliName) --version | --help
    """
    let guiFlags: Set<String> = ["--login", "--background", "--relaunched", "--has-access", "--probe", "--fill", "--scan"]
    guard let cmd = rest.first else {
        if named { print(usage); exit(0) }
        return false
    }
    let tail = Array(rest.dropFirst())
    switch cmd {
    case "--help", "-h":
        print(usage); exit(0)
    case "--version", "-V":
        let n = fuAppBundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Fully"
        print("\(n) \(fuVersion)"); exit(0)
    case "status", "fill", "login", "start", "stop", "update", "double-click-settings":
        break
    default:
        if named || (cmd.hasPrefix("--") && !guiFlags.contains(cmd)) { fuFail(usage) }
        return false
    }
    if fullyAnswersForItself() {
        fuFail("\(fullyCliName) runs from a terminal or script, not launched as an app or launchd job.")
    }

    switch cmd {
    case "status":
        let json = tail == ["--json"]
        guard tail.isEmpty || json else { fuFail(usage) }
        let running = fuRunning()
        // The grant of the terminal running this command (the one `fill` uses), not Fully's: macOS credits a child of a
        // terminal to the terminal (its responsible process). Said so in the name and the text, so an agent never reads
        // "yes" as "the double-click works" (2026-11-24: the key was called accessibility).
        let access = AXIsProcessTrusted()
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        let raw = CFPreferencesCopyAppValue("AppleActionOnDoubleClick" as CFString, kCFPreferencesAnyApplication) as? String ?? "Maximize"
        let ok = raw == "None"
        let login = fuLogin.status == .enabled
        if json {
            fuJSON([
                "version": fuVersion,
                "running": running,
                "terminalAccessibility": access,
                "macOSDoubleClick": raw,
                "macOSDoubleClickReady": ok,
                "openAtLogin": login,
            ])
        }
        print("version: \(fuVersion)")
        print("running: \(running ? "yes" : "no")")
        print("terminalAccessibility: \(access ? "yes" : "no") (this terminal's grant, not Fully's; Fully's is in System Settings > Privacy & Security > Accessibility, on macOS 27 «Device Control and Data Access»)")
        print("macOSDoubleClick: \(raw)\(ok ? " (ok)" : " (set to None/Do Nothing/No Action in System Settings)")")
        print("openAtLogin: \(login ? "yes" : "no")")
        exit(0)

    case "fill":
        guard tail.count <= 1 else { fuFail(usage) }
        guard AXIsProcessTrusted() else {
            fuFail("No Accessibility permission for the terminal running \(fullyCliName).")
        }
        let targetApp: NSRunningApplication?
        if let name = tail.first {
            targetApp = NSWorkspace.shared.runningApplications.first {
                ($0.localizedName?.localizedCaseInsensitiveCompare(name) == .orderedSame) ||
                ($0.bundleIdentifier?.localizedCaseInsensitiveCompare(name) == .orderedSame)
            }
            if targetApp == nil { fuFail("No running app matching «\(name)».") }
        } else {
            targetApp = NSWorkspace.shared.frontmostApplication
        }
        guard let app = targetApp else { fuFail("No target app found.") }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        let win = element(axApp, kAXFocusedWindowAttribute) ?? element(axApp, kAXMainWindowAttribute)
        guard let win, let frame = axFrame(win) else {
            fuFail("No accessible window for \(app.localizedName ?? "app").")
        }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let r = fill(win, at: center)
        print("\(app.localizedName ?? "Window"): \(fmtRect(r.before)) -> \(fmtRect(r.after))")
        exit(0)

    case "login":
        guard tail.count == 1, let on = ["on": true, "off": false][tail[0]] else { fuFail(usage) }
        do {
            if on {
                if fuLogin.status == .requiresApproval {
                    fuFail("Open at Login waits for approval: System Settings > General > Login Items & Extensions, turn Fully on.")
                }
                try fuLogin.register()
            } else if fuLogin.status != .notRegistered {
                try fuLogin.unregister()
            }
        } catch {
            fuFail("Open at Login could not be turned \(on ? "on" : "off"): \(error.localizedDescription)")
        }
        let now = fuLogin.status == .enabled
        guard now == on else { fuFail("Open at Login is still \(now ? "on" : "off").") }
        print("openAtLogin: \(on ? "yes" : "no")"); exit(0)

    case "start":
        guard tail.isEmpty else { fuFail(usage) }
        // Opened as by a double-click (no --background): without the Accessibility grant macOS asks for it, as the
        // windowed Fully does when its window opens.
        if !fuRunning() { fuOpen([]) }
        guard fuWait(10, fuRunning) else { fuFail("Fully did not start.") }
        print("running: yes"); exit(0)

    case "stop":
        guard tail.isEmpty else { fuFail(usage) }
        fuOthers().forEach { $0.terminate() }
        if !fuWait(5, { !fuRunning() }) { fuOthers().forEach { $0.forceTerminate() } }
        guard fuWait(5, { !fuRunning() }) else { fuFail("Fully did not quit.") }
        print("running: no"); exit(0)

    case "update":
        guard tail.isEmpty else { fuFail(usage) }
        fuUpdate()

    case "double-click-settings":
        guard tail.isEmpty else { fuFail(usage) }
        // Desktop & Dock, «Window title bar double-click action» (on macOS 13-15 «Double-click a window's title bar to»).
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!)
        exit(0)

    default:
        fuFail(usage)
    }
}

// The running app owns its updater (one Sparkle per app, and the install replaces the bundle it runs from), so the
// check is asked of it; its replies are printed as they come. An installed update restarts Fully by itself.
@MainActor private func fuUpdate() -> Never {
    guard fuRunning() else { fuFail("Fully is not running; start it first: \(fullyCliName) start") }
    let before = fuVersion
    let center = DistributedNotificationCenter.default()
    var finished = false, heard = false, failed = false, installing: String?
    let token = center.addObserver(forName: fuUpdateReply, object: nil, queue: .main) { n in
        let text = n.userInfo?["message"] as? String ?? ""
        let state = n.userInfo?["state"] as? String ?? ""
        MainActor.assumeIsolated {
            print(text)
            heard = true
            if state == "installing" { installing = n.userInfo?["version"] as? String }
            if state == "error" { failed = true }
            if state != "progress" { finished = true }
        }
    }
    // Sent again every second until the first reply: an app just started may not listen yet (measured on HoldQ
    // 2026-12-09: a request right after `start` was lost). The id makes the repeats one request for the app.
    let request = ["id": UUID().uuidString]
    var sent = Date.distantPast
    let answered = fuWait(180) {
        if !heard && Date().timeIntervalSince(sent) >= 1 {
            center.postNotificationName(fuUpdateRequest, object: nil, userInfo: request, deliverImmediately: true)
            sent = Date()
        }
        return finished
    }
    center.removeObserver(token)
    guard answered else { fuFail("No answer from Fully in 3 minutes.") }
    if failed { exit(1) }
    guard let installing else { exit(0) }
    // The bundle on disk carries the new version and a new process runs from it.
    let plist = fuAppBundle.bundleURL.appendingPathComponent("Contents/Info.plist")
    let updated = fuWait(120) {
        let v = (NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String) ?? before
        return v != before && fuRunning()
    }
    guard updated else { fuFail("The update to \(installing) did not finish in 2 minutes.") }
    print("Updated to \(installing); running.")
    exit(0)
}
