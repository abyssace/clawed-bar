// ClawdBar — a tiny pixel Claude that lives in your menu bar and reacts to Claude Code.
// Inspired by Claude Buddy (github.com/SyedAliAsghar-512/claude-buddy).
import AppKit
import Carbon.HIToolbox
import UserNotifications

// MARK: - State model

enum Mood: String, CaseIterable {
    case sleeping, idle, thinking, reading, writing, running, browsing, delegating, waiting, done, party

    var label: String {
        switch self {
        case .sleeping: return "Zzz"
        case .idle: return "Ready"
        case .thinking: return "Thinking"
        case .reading: return "Reading"
        case .writing: return "Writing"
        case .running: return "Running"
        case .browsing: return "Browsing"
        case .delegating: return "Delegating"
        case .waiting: return "Needs you!"
        case .done: return "Done ✓"
        case .party: return "Shipped! 🎉"
        }
    }

    static func from(tool: String) -> Mood {
        switch tool {
        case "Read", "Grep", "Glob", "LS", "NotebookRead": return .reading
        case "Edit", "Write", "MultiEdit", "NotebookEdit": return .writing
        case "Bash", "BashOutput", "KillShell", "Monitor": return .running
        case "WebFetch", "WebSearch": return .browsing
        case "Task", "Agent", "Workflow", "SendMessage": return .delegating
        default: return tool.hasPrefix("mcp__") ? .browsing : .running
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

    var mood: Mood {
        switch state {
        case "working": return Mood.from(tool: tool)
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

// MARK: - Pixel mascot

let orange = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)   // Claude coral
let dark = NSColor(srgbRed: 0.12, green: 0.10, blue: 0.09, alpha: 1)
let red = NSColor.systemRed
let gold = NSColor.systemYellow
let blue = NSColor.systemTeal

/// Draws one frame on an 18x12 pixel grid (y grows upward).
struct Sprite {
    static let cols = 18, rows = 12
    static let px: CGFloat = 1.5

    var pixels: [(Int, Int, NSColor)] = []
    mutating func p(_ x: Int, _ y: Int, _ c: NSColor) { pixels.append((x, y, c)) }
    mutating func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: NSColor) {
        for i in x..<(x + w) { for j in y..<(y + h) { p(i, j, c) } }
    }

    func image() -> NSImage {
        let size = NSSize(width: CGFloat(Sprite.cols) * Sprite.px, height: CGFloat(Sprite.rows) * Sprite.px)
        let img = NSImage(size: size, flipped: false) { _ in
            for (x, y, c) in pixels where x >= 0 && x < Sprite.cols && y >= 0 && y < Sprite.rows {
                c.setFill()
                NSRect(x: CGFloat(x) * Sprite.px, y: CGFloat(y) * Sprite.px,
                       width: Sprite.px, height: Sprite.px).fill()
            }
            return true
        }
        img.isTemplate = false
        return img
    }
}

enum Eyes { case open, closed, happy, wide, left, right, up }

func drawClawd(_ s: inout Sprite, dy: Int = 0, eyes: Eyes = .open,
               leftArm: Int = 0, rightArm: Int = 0, legPhase: Int = -1) {
    let bx = 4, by = 2 + dy   // body origin (10 wide x 6 tall)
    // legs (4 stubby legs)
    let legXs = [bx + 1, bx + 3, bx + 6, bx + 8]
    for (i, lx) in legXs.enumerated() {
        let lifted = legPhase >= 0 && (i % 2 == legPhase % 2)
        s.rect(lx, by - 2 + (lifted ? 1 : 0), 1, lifted ? 1 : 2, orange)
    }
    // body
    s.rect(bx, by, 10, 6, orange)
    // arms / claws (stick out from the sides, can move up/down)
    s.rect(bx - 2, by + 2 + leftArm, 2, 2, orange)
    s.rect(bx + 10, by + 2 + rightArm, 2, 2, orange)
    // eyes
    let ey = by + 3
    let l = bx + 2, r = bx + 7
    switch eyes {
    case .open:   s.rect(l, ey, 1, 2, dark); s.rect(r, ey, 1, 2, dark)
    case .closed: s.rect(l, ey, 2, 1, dark); s.rect(r - 1, ey, 2, 1, dark)
    case .happy:  s.p(l, ey + 1, dark); s.p(l + 1, ey + 2, dark); s.p(l + 2, ey + 1, dark)
                  s.p(r - 1, ey + 1, dark); s.p(r, ey + 2, dark); s.p(r + 1, ey + 1, dark)
    case .wide:   s.rect(l, ey, 2, 2, dark); s.rect(r - 1, ey, 2, 2, dark)
    case .left:   s.rect(l - 1, ey, 1, 2, dark); s.rect(r - 1, ey, 1, 2, dark)
    case .right:  s.rect(l + 1, ey, 1, 2, dark); s.rect(r + 1, ey, 1, 2, dark)
    case .up:     s.rect(l, ey + 1, 1, 2, dark); s.rect(r, ey + 1, 1, 2, dark)
    }
}

func frame(for mood: Mood, tick: Int) -> NSImage {
    var s = Sprite()
    switch mood {
    case .sleeping:
        let breathe = (tick / 8) % 2
        drawClawd(&s, dy: 0, eyes: .closed, leftArm: -1, rightArm: -1)
        if breathe == 1 { s.rect(5, 8, 8, 1, .clear) }
        let z = (tick / 4) % 4
        s.p(14 + z / 2, 8 + z, blue.withAlphaComponent(1 - CGFloat(z) * 0.2))
    case .idle:
        let blink = tick % 30 == 0 || tick % 30 == 1
        let sway = (tick / 10) % 2
        drawClawd(&s, eyes: blink ? .closed : .open, leftArm: sway, rightArm: 1 - sway)
    case .thinking:
        let look: Eyes = ((tick / 6) % 3 == 0) ? .left : ((tick / 6) % 3 == 1 ? .up : .right)
        drawClawd(&s, eyes: look, leftArm: 0, rightArm: 2)   // claw on chin
        let dots = (tick / 3) % 4
        for i in 0..<dots { s.p(13 + i * 2, 10, gold) }
    case .reading:
        let scan: Eyes = (tick / 3) % 2 == 0 ? .left : .right
        drawClawd(&s, eyes: scan, leftArm: 1, rightArm: 1)
        s.rect(6, 0, 6, 2, .white)                          // a little page
    case .writing:
        let t = tick % 4
        drawClawd(&s, dy: t == 1 ? 1 : 0, eyes: .open,
                  leftArm: t < 2 ? -1 : 0, rightArm: t < 2 ? 0 : -1)
        s.rect(0, 0, 18, 1, NSColor.gray)                   // keyboard
        s.p(2 + (tick * 3) % 14, 0, .white)
    case .running:
        let t = tick % 2
        drawClawd(&s, dy: t, eyes: .right, leftArm: t, rightArm: 1 - t, legPhase: t)
        s.p(1, 3 + (tick % 3), .gray); s.p(0, 5 - (tick % 3), .gray)   // speed lines
    case .browsing:
        drawClawd(&s, eyes: .up, leftArm: 2, rightArm: 0)
        let a = tick % 8                                    // orbiting "globe"
        let ox = [14, 15, 16, 16, 16, 15, 14, 14][a], oy = [10, 11, 10, 9, 8, 7, 8, 9][a]
        s.p(ox, oy, blue)
    case .delegating:
        drawClawd(&s, eyes: .right, leftArm: 0, rightArm: 1)
        let hop = (tick / 2) % 2                            // a mini helper
        s.rect(15, 2 + hop, 3, 2, orange); s.p(15, 1 + hop, orange); s.p(17, 1 + hop, orange)
        s.p(16, 3 + hop, dark)
    case .waiting:
        let hop = [0, 1, 2, 1][tick % 4]
        drawClawd(&s, dy: hop, eyes: .wide, leftArm: 2, rightArm: 2)
        if (tick / 2) % 2 == 0 { s.rect(16, 6, 1, 4, red); s.p(16, 4, red) }   // "!"
    case .done:
        let hop = [0, 2, 3, 2, 0, 0, 0, 0][tick % 8]
        drawClawd(&s, dy: hop, eyes: .happy, leftArm: 2, rightArm: 2)
        if hop > 1 { s.p(1, 10, gold); s.p(16, 11, gold) }
    case .party:
        let hop = [0, 2, 3, 2][tick % 4]
        drawClawd(&s, dy: hop, eyes: .happy, leftArm: 2, rightArm: 2, legPhase: tick % 2)
        let colors: [NSColor] = [gold, red, blue, .systemGreen, .systemPink]
        for i in 0..<5 { s.p((tick * 3 + i * 4) % 18, 11 - ((tick + i * 2) % 4), colors[i]) }
    }
    return s.image()
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var tick = 0
    var mood: Mood = .sleeping
    var sessions: [Session] = []
    var requests: [PermissionAsk] = []
    var hotKeys: [EventHotKeyRef?] = []
    var notified: Set<String> = []          // "sessionID|since" already announced
    var notificationsOn: Bool {
        get { UserDefaults.standard.object(forKey: "notify") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notify") }
    }
    var preview: Mood?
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
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        lastEventStamp = (try? String(contentsOf: eventFile, encoding: .utf8)) ?? ""
        refresh()
        registerHotKeys()
        setUpNotifications()
        Timer.scheduledTimer(withTimeInterval: 0.125, repeats: true) { [weak self] _ in self?.animate() }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        sessions = loadSessions()
        requests = loadRequests()
        let now = Date()

        // git push / commit celebration
        if let ev = try? String(contentsOf: eventFile, encoding: .utf8), ev != lastEventStamp {
            lastEventStamp = ev; partyUntil = now.addingTimeInterval(4)
        }

        // Bounce through "done" for a few seconds, then settle on idle.
        if let top = sessions.first {
            var m = top.mood
            if m == .done && now.timeIntervalSince(top.since) > 6 { m = .idle }
            if m == .idle && now.timeIntervalSince(top.since) > 15 * 60 { m = .sleeping }
            mood = m
        } else {
            mood = .sleeping
        }
        if !requests.isEmpty { mood = .waiting }
        if now < partyUntil && mood != .waiting { mood = .party }

        // Attention: flash the button when a session newly needs you.
        announceNeeds()
        lastSeenStates = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.state) })
    }

    func animate() {
        tick += 1
        let shown = (preview != nil && Date() < previewUntil) ? preview! : mood
        if Date() >= previewUntil { preview = nil }
        guard let button = item.button else { return }
        button.image = frame(for: shown, tick: tick)
        button.title = showText ? " " + statusText(for: shown) : ""
    }

    func statusText(for m: Mood) -> String {
        if preview == nil, let ask = requests.first { return "Allow \(shortTool(ask.tool))? ⌃⌥Y/N" }
        guard preview == nil, let top = sessions.first, m != .sleeping else { return m.label }
        let secs = Int(Date().timeIntervalSince(top.since))
        let elapsed = secs < 60 ? "\(secs)s" : "\(secs / 60)m"
        switch m {
        case .reading, .writing, .running, .browsing, .delegating:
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
        for m in Mood.allCases {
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
        guard let raw = sender.representedObject as? String, let m = Mood(rawValue: raw) else { return }
        preview = m; previewUntil = Date().addingTimeInterval(5)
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
