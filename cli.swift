// The command line of Fully's CLI edition, the only way to set it: there is no window. Run as fully-cli (a symlink to
// Fully.app/Contents/MacOS/Fully) or as Fully with a command:
//
//   fully-cli status [--json]       version, running state, this terminal's Accessibility grant, macOS's own
//                                   double-click setting, Open at Login
//   fully-cli fill [APP_NAME]       fills the frontmost (or named) app's focused window to the screen's visible frame
//   fully-cli why                   says what a title-bar double-click where the pointer is would do, and for what reason
//   fully-cli login on|off          Open at Login (the window's switch)
//   fully-cli start | stop          start it in the background / quit it (the window's Quit)
//   fully-cli update                check for an update now and install it silently (the window's Check for Updates…)
//   fully-cli double-click-settings opens System Settings > Desktop & Dock at macOS's own double-click setting (the
//                                   window's button, shown while that setting is not None)
//   fully-cli --version | --help
//
// status and fill answer the same as the windowed Fully's fully-cli (github.com/geragarazagh/fully); status adds
// openAtLogin. The app itself is started with no command (double-click, `open`, the login agent) and runs in the background.

import AppKit
import ApplicationServices
import ServiceManagement

/// The app writes its pid here when its click tap has started; `status` compares it with the copy that runs. (Here, not in
/// main.swift: a global there has its value only once the lines above it have run, and the command line runs before.)
let watchingKey = "watching"   // nosemgrep (the name of a settings key, not a secret)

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

// Open at Login is a launchd agent (Contents/Library/LaunchAgents/<id>.login.plist in the bundle) that runs this binary
// with --background and KeepAlive {Crashed = true}, Apple's standard way to keep a background app alive: launchd starts it
// again within seconds after a crash (SIGSEGV, SIGBUS, SIGILL, SIGABRT, SIGTRAP), and only then; a clean quit (`stop`,
// Sparkle's install), a Force Quit (SIGKILL) and a logout's SIGTERM leave it down (measured on HoldQ 2026-12-09).
// launchd watches only what it started itself, so while the job is registered
// the running copy must be the job's own:
// - a copy started any other way (`open`, a double-click, Sparkle's relaunch after an update) exits and has launchd start
//   the job once it is gone; `launchctl kickstart` without -k does nothing when the job already runs, so there is one copy
//   either way. Not while it still runs: a job copy started beside a LaunchServices copy never gets Apple events
//   (measured 2026-12-09: terminate() false, a quit event -600, so `stop` and `login off` could not quit it cleanly);
// - the job's copy quits any other copy still running (an unwatched one started before `login on`).
private var fuJobLabel: String { "\(fuID).login" }
var fuIsJob: Bool { ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == fuJobLabel }

// Asks launchd to start the login job (with restart: stop the running copy first and start it again); false when the
// job is not loaded (Open at Login off, waiting for approval, or launchd refused it), and the caller then runs or starts
// an unwatched copy, as with Open at Login off.
@discardableResult func fuKickstart(restart: Bool = false) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    p.arguments = ["kickstart"] + (restart ? ["-k"] : []) + ["gui/\(getuid())/\(fuJobLabel)"]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
}

// The same, for a copy that is not the job's: a small shell waits for this process to end, then kickstarts the job, so
// the two copies never overlap (see above). False when the job is not loaded.
// Opened by hand it is opened once more after that: the job's copy asks for nothing (App.tryTap), and without the grant a
// double-click on the app in Finder ended in silence. With the grant the second opening does nothing. Only while the
// job's copy runs: opened without it, this would start over, again and again. The word it is opened with says the same: a
// second Fully.app in another folder is started anew by that opening, and opened itself again every two seconds.
private func fuKickstartAfterExit(byHand: Bool) -> Bool {
    let target = "gui/\(getuid())/\(fuJobLabel)"
    let probe = Process()
    probe.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    probe.arguments = ["print", target]
    probe.standardOutput = FileHandle.nullDevice
    probe.standardError = FileHandle.nullDevice
    do { try probe.run() } catch { return false }
    probe.waitUntilExit()
    guard probe.terminationStatus == 0 else { return false }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; /bin/launchctl kickstart \"$2\" && [ -n \"$3\" ] && /bin/sleep 2 && /bin/launchctl print \"$2\" | /usr/bin/grep -q 'state = running' && exec /usr/bin/open -g \"$3\" --args --opened-again",
                   "sh", String(getpid()), target, byHand ? fuAppBundle.bundlePath : ""]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return false }
    return true
}

// Called when the binary runs as the app (no command): settles which copy runs, as above.
@MainActor func joinLoginJob() {
    if fuIsJob {
        let others = fuOthers()
        others.forEach { $0.terminate() }
        if !fuWait(5, { others.allSatisfy(\.isTerminated) }) { others.forEach { $0.forceTerminate() } }
    } else if fuLogin.status == .enabled, fuKickstartAfterExit(byHand: CommandLine.arguments.count == 1) {
        exit(0)
    }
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

/// What Fully lacks, said the same by every command.
private let needsAccess = "Fully needs Accessibility: System Settings > Privacy & Security > Accessibility, on macOS 27 «Device Control and Data Access»"
private let needsNone = "Fully needs it off: System Settings > Desktop & Dock, title bar double-click, No Action; on macOS 13-15 Do Nothing"

/// A fill, or a look into an Electron page, has another app's accessibility switches changed for a moment: ^C then would
/// leave them so. The command ends by itself within seconds.
private func holdSignals() { for s in [SIGINT, SIGTERM, SIGHUP] { signal(s, SIG_IGN) } }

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

/// The copy that runs now wrote its pid when its click tap started, which takes Fully's own grant.
private func fuWatching() -> Bool {
    CFPreferencesAppSynchronize(fuID as CFString)
    let tap = CFPreferencesCopyAppValue(watchingKey as CFString, fuID as CFString) as? Int
    return tap != nil && fuOthers().contains { Int($0.processIdentifier) == tap }
}

/// Only when something stands in the way of the double-click.
private func printWhatIsMissing() {
    if !fuRunning() { print("running: no (\(fullyCliName) start)") } else if !fuWatching() { print("watching: no (\(needsAccess))") }
    let raw = macOSDoubleClick()
    if raw != "None" { print("macOSDoubleClick: \(raw) (\(needsNone))") }
}

/// macOS's own title-bar double-click; no value acts as Zoom.
private func macOSDoubleClick() -> String {
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
    return CFPreferencesCopyAppValue("AppleActionOnDoubleClick" as CFString, kCFPreferencesAnyApplication) as? String ?? "Maximize"
}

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
           \(fullyCliName) why                    says what a double-click where the pointer is would do, and why
           \(fullyCliName) login on|off           turns Open at Login on or off
           \(fullyCliName) start | stop           starts Fully in the background / quits it
           \(fullyCliName) update                 checks for an update now and installs it silently
           \(fullyCliName) double-click-settings  opens macOS's own title-bar double-click setting (Fully needs No Action; on macOS 13-15 Do Nothing)
           \(fullyCliName) --version | --help
    """
    let guiFlags: Set<String> = ["--login", "--background", "--relaunched", "--opened-again", "--has-access", "--probe", "--fill", "--scan"]
    // Typed in a terminal the bare binary, or a word it does not know (`Fully stauts`), started a second Fully beside the
    // running one, credited to the terminal.
    guard let cmd = rest.first else {
        if named || !fullyAnswersForItself() { print(usage); exit(0) }
        return false
    }
    let tail = Array(rest.dropFirst())
    switch cmd {
    case "--help", "-h":
        print(usage); exit(0)
    case "--version", "-V":
        let n = fuAppBundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Fully"
        print("\(n) \(fuVersion)"); exit(0)
    case "status", "fill", "why", "login", "start", "stop", "update", "double-click-settings":
        break
    default:
        if named || !guiFlags.contains(cmd) && (cmd.hasPrefix("--") || !fullyAnswersForItself()) { fuFail(usage) }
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
        let watching = fuWatching()
        let raw = macOSDoubleClick()
        let ok = raw == "None"
        let login = fuLogin.status == .enabled
        if json {
            fuJSON([
                "version": fuVersion,
                "running": running,
                "watching": watching,
                "terminalAccessibility": access,
                "macOSDoubleClick": raw,
                "macOSDoubleClickReady": ok,
                "openAtLogin": login,
            ])
        }
        print("version: \(fuVersion)")
        print("running: \(running ? "yes" : "no")")
        print("watching: \(watching ? "yes" : "no")\(running && !watching ? " (\(needsAccess))" : "")")
        print("terminalAccessibility: \(access ? "yes" : "no") (this terminal's grant, for fill and why; Fully's own shows in watching)")
        print("macOSDoubleClick: \(raw)\(ok ? " (ok)" : " (\(needsNone))")")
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
        if (attr(win, "AXFullScreen") as? Bool) == true { fuFail("\(app.localizedName ?? "The window") is in full screen.") }
        if (attr(win, kAXMinimizedAttribute) as? Bool) == true { fuFail("The window is minimized.") }
        if ((attr(win, kAXChildrenAttribute) as? [AXUIElement]) ?? []).contains(where: { role($0) == "AXSheet" }) { fuFail("A sheet is open in the window.") }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
        guard let movable = settable(win, kAXPositionAttribute) else { fuFail("\(app.localizedName ?? "The app") does not answer.") }
        guard movable else { fuFail("The window can’t be moved.") }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        holdSignals()
        let r = fill(win, at: center)
        guard let goal = r.goal, let after = r.after else { fuFail("\(app.localizedName ?? "The app") does not answer.") }
        // Left as it was, and not because it stood where a fill puts it.
        if after == r.before, after != goal, hypot(after.minX - centred(after.size, in: goal).minX, after.minY - centred(after.size, in: goal).minY) > 1.5, abs(after.height - goal.height) > 1 || abs(after.width - goal.width) > 1 {
            fuFail("\(app.localizedName ?? "The app") did not take the new size.")
        }
        print("\(app.localizedName ?? "Window"): \(fmtRect(r.before)) -> \(fmtRect(r.after))")
        exit(0)

    case "login":
        guard tail.count == 1, let on = ["on": true, "off": false][tail[0]] else { fuFail(usage) }
        let ran = fuRunning()
        // Refused by macOS after the running copy was quit for it: that copy is started again, or nothing would be at work.
        func back() { if ran && !fuRunning() { fuOpen(["--background"]) } }
        do {
            if on {
                if fuLogin.status == .requiresApproval {
                    fuFail("Open at Login waits for approval: System Settings > General > Login Items & Extensions, turn Fully on.")
                }
                // The job starts its own copy at once (RunAtLoad). A copy already running is quit first so the two never
                // overlap: after an overlap LaunchServices answered every later `open` with error -600 (measured on
                // HoldQ 2026-12-09). Already on: nothing is quit, the job's copy is the running one.
                if fuLogin.status != .enabled && fuRunning() {
                    fuOthers().forEach { $0.terminate() }
                    guard fuWait(10, { !fuRunning() }) else { fuFail("\("Fully") did not quit; Open at Login left off.") }
                }
                try fuLogin.register()
            } else if fuLogin.status != .notRegistered {
                // Removing the job makes launchd kill the copy it runs at once, by signal, with no quit path (measured on
                // HoldQ 2026-12-09). Open at Login off asks for no quit, so a running copy is quit cleanly first, as
                // `stop` does, and started again after, unwatched as any start with Open at Login off.
                let wasRunning = fuRunning()
                if wasRunning {
                    fuOthers().forEach { $0.terminate() }
                    guard fuWait(10, { !fuRunning() }) else { fuFail("\("Fully") did not quit; Open at Login left on.") }
                }
                try fuLogin.unregister()
                if wasRunning { fuOpen(["--background"]) }
            }
        } catch {
            back()
            fuFail("Open at Login could not be turned \(on ? "on" : "off"): \(error.localizedDescription)")
        }
        let now = fuLogin.status == .enabled
        guard now == on else {
            back()
            if on && fuLogin.status == .requiresApproval {
                fuFail("Open at Login waits for approval: System Settings > General > Login Items & Extensions, turn Fully on.")
            }
            fuFail("Open at Login is still \(now ? "on" : "off").")
        }
        print("openAtLogin: \(on ? "yes" : "no")")
        // The login job's copy never asks for anything: what it lacks is said here.
        if on { _ = fuWait(10, fuRunning) && fuWait(3, fuWatching); printWhatIsMissing() }
        exit(0)

    case "start":
        guard tail.isEmpty else { fuFail(usage) }
        // Opened as by a double-click (no --background): without the Accessibility grant macOS asks for it, as the
        // windowed Fully does when its window opens.
        let up = fuRunning()
        let byJob = !up && fuLogin.status == .enabled && fuKickstart()
        if !up && !byJob { fuOpen([]) }
        guard fuWait(10, fuRunning) else { fuFail("Fully did not start.") }
        // The login job's copy starts as at login, where nothing is asked; opened again, it asks (App.askAccess, nothing
        // once the grant is there).
        if up || byJob { fuOpen([]) }
        print("running: yes")
        // «running: yes» alone read as «it works» while no double-click did anything.
        _ = fuWait(3, fuWatching)
        printWhatIsMissing()
        exit(0)

    case "stop":
        guard tail.isEmpty else { fuFail(usage) }
        fuOthers().forEach { $0.terminate() }
        if !fuWait(5, { !fuRunning() }) { fuOthers().forEach { $0.forceTerminate() } }
        guard fuWait(5, { !fuRunning() }) else { fuFail("Fully did not quit.") }
        print("running: no")
        if macOSDoubleClick() == "None" { print("macOSDoubleClick: None (a title-bar double-click does nothing while Fully is not running)") }
        exit(0)

    case "update":
        guard tail.isEmpty else { fuFail(usage) }
        fuUpdate()

    case "double-click-settings":
        guard tail.isEmpty else { fuFail(usage) }
        // Desktop & Dock, «Window title bar double-click action» (on macOS 13-15 «Double-click a window's title bar to»).
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!)
        exit(0)

    // The app's own check of a double-click, without the click: for a window that doesn't fill, or one that fills where it
    // should not. What it prints holds roles and sizes, never a title or a text, so it can go into a report as it is.
    case "why":
        guard tail.isEmpty else { fuFail(usage) }
        guard AXIsProcessTrusted() else {
            fuFail("No Accessibility permission for the terminal running \(fullyCliName).")
        }
        FileHandle.standardError.write(Data("Put the pointer where you double-click. Looking in 3 seconds…\n".utf8))
        sleep(3)
        guard let p = CGEvent(source: nil)?.location else { fuFail("Could not read the pointer's place.") }
        var v = judge(p)
        if v.needsWebTree { holdSignals(); v = judgeWithPage(p, v) }
        var pid: pid_t = 0
        if let w = v.window { AXUIElementGetPid(w, &pid) }
        let app = NSRunningApplication(processIdentifier: pid)
        print("app: \(app?.localizedName ?? "none")\(app?.bundleIdentifier.map { " (\($0))" } ?? "")")
        print("point: \(Int(p.x)),\(Int(p.y)), window \(fmtRect(v.window.flatMap(axFrame)))")
        print("double-click: \(v.fill ? "fills" : "does nothing")")
        print("reason: \(v.why)")
        // The verdict is this command's own: whether a double-click is watched at all is another matter.
        printWhatIsMissing()
        print("under the pointer: \(v.chain.joined(separator: " < "))")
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
    let request = ["id": UUID().uuidString]
    let token = center.addObserver(forName: fuUpdateReply, object: nil, queue: .main) { n in
        guard n.userInfo?["id"] as? String == request["id"] else { return }   // another command's replies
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
    // 2026-12-09: a request right after `start` was lost). The id makes the repeats one request for the app, and
    // the app answers only a request that carries one.
    var sent = Date.distantPast
    let answered = fuWait(180) {
        if !heard && Date().timeIntervalSince(sent) >= 1 {
            center.postNotificationName(fuUpdateRequest, object: nil, userInfo: request, deliverImmediately: true)
            sent = Date()
        }
        return finished
    }
    defer { center.removeObserver(token) }
    guard answered else { fuFail("No answer from Fully in 3 minutes.") }
    if failed { exit(1) }
    guard let installing else { exit(0) }
    // The bundle on disk carries the new version and a new process runs from it.
    let plist = fuAppBundle.bundleURL.appendingPathComponent("Contents/Info.plist")
    let updated = fuWait(120) {
        let v = (NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String) ?? before
        return failed || v != before && fuRunning()
    }
    if failed { exit(1) }   // the installer's own words are printed above
    guard updated else { fuFail("The update to \(installing) did not finish in 2 minutes.") }
    print("Updated to \(installing); running.")
    exit(0)
}
