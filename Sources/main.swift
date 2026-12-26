// ClawdBar — a little Claude that lives in your menu bar and reacts to Claude Code.
// Mascot and animations: Claude Buddy / Touchbar Claude (MIT, Janelle Tan) — see Mascot.swift.
import AppKit
import Carbon.HIToolbox
import UserNotifications

// MARK: - State model

/// What ClawdBar shows. Each maps onto a scene of the ported Claude Buddy mascot (Mascot.swift).
enum Status: String, CaseIterable {
    case sleeping, idle, thinking, reading, searching, writing, running, browsing, delegating, building,
         coffee, waiting, done, commit, push, tests

    var label: String {
        switch self {
        case .sleeping: return "Zzz"
        case .idle: return "Ready"
        case .thinking: return "Thinking"
        case .reading: return "Reading"
        case .searching: return "Searching"
        case .writing: return "Writing"
        case .running: return "Running"
        case .browsing: return "Browsing"
        case .delegating: return "Delegating"
        case .building: return "Building"
        case .coffee: return "Coffee break"
        case .waiting: return "Needs you!"
        case .done: return "Done ✓"
        case .commit: return "Committed! 🎉"
        case .push: return "Pushed! 🚀"
        case .tests: return "Tests pass! ✅"
        }
    }

    var isWorking: Bool {
        [.thinking, .reading, .searching, .writing, .running, .browsing, .delegating, .building, .coffee].contains(self)
    }
    var isCelebration: Bool { [.done, .commit, .push, .tests].contains(self) }
    /// Scenes with a prop beside the mascot need a wider menu bar slot.
    var width: CGFloat {
        [.writing, .running, .browsing, .delegating, .searching, .building].contains(self) ? 56 : 34
    }
    /// Frames per second. Scenes that barely move look the same with fewer.
    var fps: Double {
        switch self {
        case .sleeping: return 4
        case .thinking, .reading, .coffee: return 10
        default: return 20
        }
    }

    static func from(tool: String) -> Status {
        switch Activity.from(tool: tool == "-" ? "" : tool) {
        case .read: return .reading
        case .search: return .searching
        case .write: return .writing
        case .command: return .running
        case .web: return .browsing
        case .agent: return .delegating
        case .think: return .thinking
        case .build: return .building
        }
    }

    /// The mascot scene for this status. `t` = seconds in this status, `workSecs` = length of the turn.
    func scene(t: Double, workSecs: Double) -> Scene {
        func work(_ a: Activity, _ w: Double = workSecs, _ tt: Double = t) -> Scene {
            Scene(mood: .working, t: tt, title: "", subtitle: "", activity: a, workSecs: w)
        }
        func done(_ c: Celebration) -> Scene {
            Scene(mood: .done, t: t, title: "", subtitle: "", celebration: c)
        }
        switch self {
        case .sleeping: return Scene(mood: .idle, t: t, title: "", subtitle: "", night: true)
        case .idle: return Scene(mood: .idle, t: t, title: "", subtitle: "")
        case .waiting: return Scene(mood: .waiting, t: t, title: "", subtitle: "")
        case .thinking: return work(.think)
        case .reading: return work(.read)
        case .searching: return work(.search)
        case .writing: return work(.write)
        case .running: return work(.command)
        case .browsing: return work(.web)
        case .delegating: return work(.agent)
        case .building: return work(.build)
        case .coffee: return work(.build, 11 * 60, 17.6 + fmod(t, 4.3))   // loop the sip of the coffee break
        case .done: return done(.normal)
        case .commit: return done(.commit)
        case .push: return done(.push)
        case .tests: return done(.tests)
        }
    }
}

struct Session {
    let id: String
    let state: String
    let since: Date
    let tool: String
    let project: String
    let host: String   // bundle id of the app running it, "orca:" prefix for Orca panes

    var isOrca: Bool { host.hasPrefix("orca:") }
    var bundleID: String { isOrca ? String(host.dropFirst(5)) : host }
    var hostName: String {
        if isOrca { return "Orca" }
        switch bundleID {
        case "com.apple.Terminal": return "Terminal"
        case "com.googlecode.iterm2": return "iTerm"
        case "com.microsoft.VSCode": return "VS Code"
        case "com.mitchellh.ghostty": return "Ghostty"
        case "dev.warp.Warp-Stable": return "Warp"
        case "com.anthropic.claudefordesktop": return "Claude app"
        default:
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            }
            return "CLI"
        }
    }

    var mood: Status {
        switch state {
        case "working": return Status.from(tool: tool)
        case "thinking": return .thinking
        case "waiting": return .waiting
        case "done": return .done
        default: return .idle
        }
    }
    var priority: Int {
        switch state {
        case "waiting": return 5
        case "working": return 4
        case "thinking": return 3
        case "done": return 2
        default: return 1
        }
    }
}

let baseDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/clawdbar")
let sessionsDir = baseDir.appendingPathComponent("sessions")
let eventFile = baseDir.appendingPathComponent("event")
let requestsDir = baseDir.appendingPathComponent("requests")

/// A pending permission prompt the hook is waiting on us to answer.
struct PermissionAsk {
    let sessionID: String
    let tool: String
    let what: String
    let since: Date
}

func loadRequests() -> [PermissionAsk] {
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: requestsDir.path) else { return [] }
    var out: [PermissionAsk] = []
    for name in names where name.hasSuffix(".req") {
        let url = requestsDir.appendingPathComponent(name)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
        let lines = text.components(separatedBy: "\n")
        let since = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? Date()
        if Date().timeIntervalSince(since) > 90 { try? fm.removeItem(at: url); continue }  // hook gave up long ago
        out.append(PermissionAsk(sessionID: String(name.dropLast(4)),
                                 tool: lines.first ?? "?", what: lines.count > 1 ? lines[1] : "", since: since))
    }
    return out.sorted { $0.since > $1.since }
}

func loadSessions() -> [Session] {
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: sessionsDir.path) else { return [] }
    let now = Date()
    var out: [Session] = []
    for name in names where !name.hasSuffix(".tmp") && !name.hasPrefix(".") {
        let url = sessionsDir.appendingPathComponent(name)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
        let p = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
        guard p.count >= 2, let t = Double(p[1]) else { continue }
        let since = Date(timeIntervalSince1970: t)
        // Sessions silent for 6h are considered dead (e.g. terminal was killed).
        if now.timeIntervalSince(since) > 6 * 3600 { try? fm.removeItem(at: url); continue }
        out.append(Session(id: name, state: p[0], since: since,
                           tool: p.count > 2 ? p[2] : "-", project: p.count > 3 ? p[3] : "-",
                           host: p.count > 4 ? p[4] : "unknown"))
    }
    return out.sorted { ($0.priority, $0.since) > ($1.priority, $1.since) }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let mascot = MascotView()
    var mascotWidth: CGFloat = 0     // room kept for it in the button
    var frameTimer: Timer?           // nil while the display is off
    var lastCopy = Date.distantPast  // last refresh of the copies on other displays
    var mood: Status = .sleeping
    var shown: Status = .sleeping
    var shownSince = Date()          // when the displayed status last changed (drives the animation clock)
    var turnStart: Date?             // when Claude started working on the current prompt (coffee, tiredness)
    var celebration: Status = .done  // which celebration the last event asked for
    var sessions: [Session] = []
    var requests: [PermissionAsk] = []
    var hotKeys: [EventHotKeyRef?] = []
    var notified: Set<String> = []          // "sessionID|since" already announced
    var notificationsOn: Bool {
        get { UserDefaults.standard.object(forKey: "notify") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notify") }
    }
    var preview: Status?
    var previewUntil = Date.distantPast
    var partyUntil = Date.distantPast
    var lastEventStamp = ""
    var lastSeenStates: [String: String] = [:]
    var showText: Bool {
        get { UserDefaults.standard.object(forKey: "showText") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showText") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        try? FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        item.button?.imagePosition = .imageLeft
        item.button?.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        item.button?.addSubview(mascot)
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        lastEventStamp = (try? String(contentsOf: eventFile, encoding: .utf8)) ?? ""
        refresh()
        registerHotKeys()
        setUpNotifications()
        animate()
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }.tolerance = 0.1
    }

    func refresh() {
        sessions = loadSessions()
        requests = loadRequests()
        let now = Date()

        // git push / commit celebration
        if let ev = try? String(contentsOf: eventFile, encoding: .utf8), ev != lastEventStamp {
            lastEventStamp = ev
            celebration = Status(rawValue: String(ev.split(separator: " ").first ?? "")) ?? .done
            partyUntil = now.addingTimeInterval(7)
        }

        // Bounce through "done" for a few seconds, then settle on idle.
        if let top = sessions.first {
            var m = top.mood
            if m == .done && now.timeIntervalSince(top.since) > 7 { m = .idle }
            let hour = Calendar.current.component(.hour, from: now)
            if m == .idle && (now.timeIntervalSince(top.since) > 15 * 60 || hour >= 23 || hour < 6) { m = .sleeping }
            mood = m
        } else {
            mood = .sleeping
        }
        if !requests.isEmpty { mood = .waiting }
        if now < partyUntil && mood != .waiting { mood = celebration }
        if mood.isWorking { if turnStart == nil { turnStart = now } }
        else if mood != .waiting { turnStart = nil }

        // Attention: flash the button when a session newly needs you.
        announceNeeds()
        lastSeenStates = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.state) })

        // Nobody sees the mascot while the display is off, so it stops moving until the display is back.
        let displayOff = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        if displayOff != (frameTimer == nil) { setFrameRate(displayOff ? 0 : shown.fps) }
    }

    func setFrameRate(_ fps: Double) {
        frameTimer?.invalidate()
        frameTimer = nil
        guard fps > 0 else { return }
        frameTimer = Timer.scheduledTimer(withTimeInterval: 1 / fps, repeats: true) { [weak self] _ in self?.animate() }
        frameTimer?.tolerance = 0.1 / fps
    }

    func animate() {
        let now = Date()
        if now >= previewUntil { preview = nil }
        let next = preview ?? mood
        if next != shown {
            if next.fps != shown.fps { setFrameRate(next.fps) }
            shown = next; shownSince = now
        }
        guard let button = item.button, let cell = button.cell as? NSButtonCell else { return }
        // Changing the button is the expensive part, so only touch it when something is different.
        // An empty image keeps the mascot's place beside the text.
        if mascotWidth != shown.width {
            mascotWidth = shown.width
            button.image = NSImage(size: NSSize(width: mascotWidth, height: 22), flipped: false) { _ in true }
        }
        let text = showText ? " " + statusText(for: shown) : ""
        if button.title != text { button.title = text }
        let slot = button.backingAlignedRect(cell.imageRect(forBounds: button.bounds), options: .alignAllEdgesNearest)
        if mascot.frame != slot { mascot.frame = slot }
        let work = turnStart.map { now.timeIntervalSince($0) } ?? 0
        mascot.show(shown.scene(t: now.timeIntervalSince(shownSince), workSecs: work))
        // Other displays show a copy that only follows when the whole button is redrawn: 5 times a second is plenty.
        if NSScreen.screens.count > 1, now.timeIntervalSince(lastCopy) >= 0.2 { lastCopy = now; button.needsDisplay = true }
    }

    func statusText(for m: Status) -> String {
        if preview == nil, let ask = requests.first { return "Allow \(shortTool(ask.tool))? ⌃⌥Y/N" }
        guard preview == nil, let top = sessions.first, m != .sleeping else { return m.label }
        let secs = Int(Date().timeIntervalSince(top.since))
        let elapsed = secs < 60 ? "\(secs)s" : "\(secs / 60)m"
        switch m {
        case .reading, .searching, .writing, .running, .browsing, .delegating, .building:
            return "\(shortTool(top.tool)) \(elapsed)"
        case .thinking: return "Thinking \(elapsed)"
        default: return m.label
        }
    }

    func shortTool(_ t: String) -> String {
        if t.hasPrefix("mcp__") { return String(t.split(separator: "_").last ?? "MCP") }
        return t
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let header = NSMenuItem(title: "ClawdBar — \(mood.label) · \(sessions.count) session\(sessions.count == 1 ? "" : "s")", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        for ask in requests {
            let proj = sessions.first { $0.id == ask.sessionID }?.project ?? "session"
            let q = NSMenuItem(title: "⚠︎ \(proj) wants to use \(shortTool(ask.tool))", action: nil, keyEquivalent: "")
            q.isEnabled = false
            menu.addItem(q)
            if !ask.what.isEmpty {
                let w = NSMenuItem(title: "    " + (ask.what.count > 70 ? String(ask.what.prefix(70)) + "…" : ask.what),
                                   action: nil, keyEquivalent: "")
                w.isEnabled = false; w.toolTip = ask.what
                menu.addItem(w)
            }
            for (title, answer) in [("✓ Allow", "allow"), ("✕ Deny", "deny"), ("Answer in terminal…", "terminal")] {
                let i = NSMenuItem(title: "    " + title, action: #selector(answerRequest(_:)), keyEquivalent: "")
                i.target = self; i.representedObject = [ask.sessionID, answer]
                menu.addItem(i)
            }
            menu.addItem(.separator())
        }
        if sessions.isEmpty {
            let i = NSMenuItem(title: "No Claude Code sessions", action: nil, keyEquivalent: ""); i.isEnabled = false
            menu.addItem(i)
        }
        for s in sessions {
            let ago = Int(Date().timeIntervalSince(s.since))
            let agoText = ago < 60 ? "\(ago)s ago" : (ago < 3600 ? "\(ago / 60)m ago" : "\(ago / 3600)h ago")
            let detail = s.state == "working" ? "\(s.mood.label) · \(shortTool(s.tool))" : s.mood.label
            let i = NSMenuItem(title: "[\(s.hostName)] \(s.project)  —  \(detail)  (\(agoText))",
                               action: #selector(jump(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = s.bundleID
            i.toolTip = "Click to bring this session's app to the front"
            menu.addItem(i)
        }
        menu.addItem(.separator())
        let text = NSMenuItem(title: "Show status text", action: #selector(toggleText), keyEquivalent: "t")
        text.target = self; text.state = showText ? .on : .off
        menu.addItem(text)

        let notif = NSMenuItem(title: "Notify when Claude needs you", action: #selector(toggleNotifications), keyEquivalent: "")
        notif.target = self; notif.state = notificationsOn ? .on : .off
        menu.addItem(notif)

        let login = NSMenuItem(title: "Open at login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self; login.state = opensAtLogin ? .on : .off
        menu.addItem(login)

        let previewItem = NSMenuItem(title: "Preview animation", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for m in Status.allCases {
            let i = NSMenuItem(title: m.label, action: #selector(previewMood(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = m.rawValue
            sub.addItem(i)
        }
        previewItem.submenu = sub
        menu.addItem(previewItem)

        let clear = NSMenuItem(title: "Forget stale sessions", action: #selector(clearSessions), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit ClawdBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    /// Bring the app hosting a session (Orca, Terminal, iTerm, VS Code...) to the front.
    @objc func jump(_ sender: NSMenuItem) {
        guard let bid = sender.representedObject as? String,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first else { return }
        app.activate()
    }

    // MARK: notifications

    func setUpNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let allow = UNNotificationAction(identifier: "allow", title: "✓ Allow", options: [])
        let deny = UNNotificationAction(identifier: "deny", title: "✕ Deny", options: [.destructive])
        let ask = UNNotificationCategory(identifier: "ask", actions: [allow, deny], intentIdentifiers: [], options: [])
        let plain = UNNotificationCategory(identifier: "plain", actions: [], intentIdentifiers: [], options: [])
        center.setNotificationCategories([ask, plain])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Post one notification each time a session starts needing you.
    func announceNeeds() {
        var stillNeeded: Set<String> = []
        for s in sessions where s.state == "waiting" {
            let key = "\(s.id)|\(Int(s.since.timeIntervalSince1970))"
            stillNeeded.insert(key)
            if notified.contains(key) { continue }
            let ask = requests.first { $0.sessionID == s.id }
            // The hook writes the request file right after the state; give it a moment.
            if ask == nil && Date().timeIntervalSince(s.since) < 1.5 { continue }
            notified.insert(key)
            NSSound(named: "Tink")?.play()
            guard notificationsOn else { continue }
            let c = UNMutableNotificationContent()
            c.title = "Claude needs you · \(s.project)"
            c.subtitle = "[\(s.hostName)]"
            if let ask {
                c.body = "Allow \(shortTool(ask.tool))?" + (ask.what.isEmpty ? "" : "\n\(ask.what)")
                c.categoryIdentifier = "ask"
            } else {
                c.body = "Claude is asking you a question."
                c.categoryIdentifier = "plain"
            }
            c.userInfo = ["session": s.id]
            c.sound = nil   // we already played Tink
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: s.id, content: c, trigger: nil))
        }
        // Clear banners for requests that were answered (here, in the terminal, or by hotkey).
        let gone = notified.subtracting(stillNeeded)
        if !gone.isEmpty {
            let ids = gone.compactMap { $0.split(separator: "|").first.map(String.init) }
            let activeIDs = Set(stillNeeded.compactMap { $0.split(separator: "|").first.map(String.init) })
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids.filter { !activeIDs.contains($0) })
            notified = notified.intersection(stillNeeded)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let sid = response.notification.request.content.userInfo["session"] as? String ?? ""
        DispatchQueue.main.async {
            switch response.actionIdentifier {
            case "allow", "deny": self.answer(sessionID: sid, with: response.actionIdentifier)
            default:  // clicked the banner itself: jump to that session's app
                if let s = self.sessions.first(where: { $0.id == sid }),
                   let app = NSRunningApplication.runningApplications(withBundleIdentifier: s.bundleID).first {
                    app.activate()
                }
            }
            done()
        }
    }

    // MARK: open at login (a LaunchAgent that runs `open -a ClawdBar.app` when you log in)

    let launchAgent = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/local.clawdbar.plist")

    var opensAtLogin: Bool { FileManager.default.fileExists(atPath: launchAgent.path) }

    @objc func toggleLogin() {
        if opensAtLogin {
            try? FileManager.default.removeItem(at: launchAgent)
        } else {
            let plist: [String: Any] = [
                "Label": "local.clawdbar",
                "ProgramArguments": ["/usr/bin/open", "-a", Bundle.main.bundlePath],
                "RunAtLoad": true,
            ]
            try? FileManager.default.createDirectory(at: launchAgent.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            (plist as NSDictionary).write(to: launchAgent, atomically: true)
        }
    }

    @objc func toggleNotifications() { notificationsOn.toggle() }

    @objc func answerRequest(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        answer(sessionID: pair[0], with: pair[1])
    }

    /// "allow" / "deny" are handed to the waiting hook; "terminal" withdraws the request
    /// so Claude Code shows its normal dialog, and brings that session's app forward.
    func answer(sessionID: String, with answer: String) {
        let req = requestsDir.appendingPathComponent(sessionID + ".req")
        guard FileManager.default.fileExists(atPath: req.path) else { refresh(); return }
        if answer == "terminal" {
            try? FileManager.default.removeItem(at: req)
            if let s = sessions.first(where: { $0.id == sessionID }),
               let app = NSRunningApplication.runningApplications(withBundleIdentifier: s.bundleID).first {
                app.activate()
            }
        } else {
            let tmp = requestsDir.appendingPathComponent(sessionID + ".answer.tmp")
            try? answer.write(to: tmp, atomically: true, encoding: .utf8)
            _ = try? FileManager.default.replaceItemAt(requestsDir.appendingPathComponent(sessionID + ".answer"),
                                                     withItemAt: tmp)
            if answer == "allow" { preview = .done; previewUntil = Date().addingTimeInterval(1.5) }
        }
        refresh()
    }

    // MARK: global hotkeys (⌃⌥Y allow, ⌃⌥N deny the newest request) — no Accessibility permission needed

    func registerHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            DispatchQueue.main.async { delegate.hotKey(hk.id) }
            return noErr
        }, 1, &spec, nil, nil)
        let mods = UInt32(controlKey | optionKey)
        for (id, key) in [(UInt32(1), kVK_ANSI_Y), (UInt32(2), kVK_ANSI_N)] {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), mods, EventHotKeyID(signature: OSType(0x434C4157), id: id),
                                GetApplicationEventTarget(), 0, &ref)
            hotKeys.append(ref)
        }
    }

    func hotKey(_ id: UInt32) {
        refresh()
        guard let ask = requests.first else { NSSound.beep(); return }
        answer(sessionID: ask.sessionID, with: id == 1 ? "allow" : "deny")
    }

    @objc func toggleText() { showText.toggle() }

    @objc func previewMood(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = Status(rawValue: raw) else { return }
        preview = m; previewUntil = Date().addingTimeInterval(m.isCelebration ? 8 : 6)
    }

    @objc func clearSessions() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: sessionsDir.path)) ?? [] {
            try? fm.removeItem(at: sessionsDir.appendingPathComponent(name))
        }
        refresh()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
