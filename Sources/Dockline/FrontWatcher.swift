import AppKit
import ApplicationServices

/// Follows the window in front, and has the keeper take its picture: when it arrives, once Stage Manager
/// has settled, and every few seconds while someone is working in it. It keeps the order windows were used
/// in, for the switcher. Everything else is events: with nobody at the Mac its timer finds nothing to do.
@MainActor
final class FrontWatcher {
    /// Stage Manager's move into the centre takes about this long.
    static let settle: Duration = .milliseconds(650)
    static let refresh: TimeInterval = 6
    /// Without input for this long, the picture in hand is still right.
    static let idle: TimeInterval = 20

    private var tokens: [NSObjectProtocol] = []
    private var distributedTokens: [NSObjectProtocol] = []
    private var observer: AXObserver?
    private var observedPID: pid_t = 0
    /// The app in front is telling us when its front window changes.
    private var observing = false
    private var timer: Timer?
    private var settling: Task<Void, Never>?
    /// Why nobody can see the windows now. Each reason ends on its own: a display can wake to a locked screen.
    private enum Away: Hashable { case displayAsleep, otherUser, screenLocked }
    private var away: Set<Away> = []
    /// Window ids, most recently used first.
    private(set) var recent: [CGWindowID] = []
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private var running = false

    func start() {
        guard !running else { return }
        running = true
        // Nothing was heard while this was stopped, so the state is read, not remembered.
        away = Self.screenIsLocked ? [.screenLocked] : []
        let center = NSWorkspace.shared.notificationCenter
        tokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { self?.frontChanged(pid) }
        })
        for (name, reason, begins) in [(NSWorkspace.screensDidSleepNotification, Away.displayAsleep, true),
                                       (NSWorkspace.screensDidWakeNotification, .displayAsleep, false),
                                       (NSWorkspace.sessionDidResignActiveNotification, .otherUser, true),
                                       (NSWorkspace.sessionDidBecomeActiveNotification, .otherUser, false)] {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.set(reason, begins) }
            })
        }
        let distributed = DistributedNotificationCenter.default()
        for (name, begins) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            distributedTokens.append(distributed.addObserver(forName: NSNotification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.set(.screenLocked, begins) }
            })
        }
        let timer = Timer(timeInterval: Self.refresh, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        frontChanged(NSWorkspace.shared.frontmostApplication?.processIdentifier)
    }

    func stop() {
        guard running else { return }
        running = false
        tokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        tokens.removeAll()
        distributedTokens.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        distributedTokens.removeAll()
        timer?.invalidate()
        timer = nil
        settling?.cancel()
        detach()
    }

    private static var screenIsLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private func set(_ reason: Away, _ begins: Bool) {
        if begins { away.insert(reason) } else { away.remove(reason) }
        if away.isEmpty { look() }
    }

    private func frontChanged(_ pid: pid_t?) {
        guard let pid, pid != ownPID else { return }
        if pid != observedPID { attach(pid) }
        look()
    }

    private func attach(_ pid: pid_t) {
        detach()
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let watcher = Unmanaged<FrontWatcher>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.look() }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        let app = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        AXUIElementSetMessagingTimeout(app, 0.25)
        var heard = true
        for name in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification] {
            let result = AXObserverAddNotification(created, app, name as CFString, refcon)
            if result != .success, result != .notificationAlreadyRegistered { heard = false; break }
        }
        // An app that is still starting may not answer yet: the timer tries again.
        observing = heard
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
        observedPID = pid
    }

    private func detach() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode) }
        observer = nil
        observedPID = 0
    }

    private func tick() {
        guard away.isEmpty, CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < Self.idle else { return }
        if !observing, observedPID != 0 { attach(observedPID) }
        Task { await keepFront() }
    }

    /// The front window changed: wait for Stage Manager, then take its picture.
    private func look() {
        guard away.isEmpty else { return }
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: Self.settle)
            guard !Task.isCancelled else { return }
            await self?.keepFront()
            Keeper.shared.dropClosedWindows()
        }
    }

    private func keepFront() async {
        guard observedPID != 0 else { return }
        let pid = observedPID
        let front = await Task.detached(priority: .utility) { Self.focused(pid) }.value
        guard let front else { return }
        recent.removeAll { $0 == front.id }
        recent.insert(front.id, at: 0)
        if recent.count > 200 { recent.removeLast(recent.count - 200) }
        await Keeper.shared.keep(front)
    }

    private nonisolated static func focused(_ pid: pid_t) -> WindowInfo? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var raw: CFTypeRef?
        let windows = WindowIndex.windows(of: pid)
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &raw) == .success, let raw,
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return windows.first { !$0.info.elsewhere }?.info }
        let focused = unsafeDowncast(raw, to: AXUIElement.self)
        return windows.first { $0.handle.map { CFEqual($0.element, focused) } ?? false }?.info
    }
}
