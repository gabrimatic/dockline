import AppKit
import ApplicationServices

/// The app icon under the pointer in the Dock.
struct DockItem: Equatable {
    let url: URL
    let title: String
    /// In Cocoa screen coordinates. A magnified Dock changes it while the pointer settles.
    var frame: CGRect
    let handle: WindowHandle

    static func == (a: DockItem, b: DockItem) -> Bool { a.url == b.url && a.title == b.title }
}

/// Hears which Dock icon is under the pointer from the Dock's own Accessibility notification. Nothing
/// polls and no input is watched, and clicks on the Dock stay the Dock's.
@MainActor
final class DockWatcher {
    private let log = AppFacts.log("dock")
    /// A new item, or nil when the pointer left the icons.
    var onHover: ((DockItem?) -> Void)?
    private var observer: AXObserver?
    private var dockPID: pid_t = 0
    /// macOS announces no launch of an app without a Dock icon, and the Dock is one, so the list of running
    /// apps is watched for it.
    private var running: NSKeyValueObservation?
    private var retry: Task<Void, Never>?
    private var list: AXUIElement?

    func start() {
        guard running == nil else { return }
        running = NSWorkspace.shared.observe(\.runningApplications, options: []) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.running != nil else { return }
                // The Dock restarts after a settings change or a crash.
                let pid = Self.dock?.processIdentifier
                if let pid, pid != self.dockPID { self.attach() }
            }
        }
        attach()
    }

    func stop() {
        running?.invalidate()
        running = nil
        retry?.cancel()
        detach()
    }

    private static var dock: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first { !$0.isTerminated }
    }

    private func detach() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode) }
        observer = nil
        list = nil
        dockPID = 0
    }

    /// Attaches, and tries again for a while when the Dock is not answering yet, as at login.
    private func attach() {
        retry?.cancel()
        guard !attachNow() else { return }
        retry = Task { [weak self] in
            for _ in 0..<15 {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                if self.attachNow() { return }
            }
        }
    }

    private func attachNow() -> Bool {
        detach()
        guard let dock = Self.dock else { return false }
        let pid = dock.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children) == .success,
              let first = (children as? [AXUIElement])?.first else {
            log.info("the Dock is not answering yet")
            return false
        }
        var created: AXObserver?
        let callback: AXObserverCallback = { _, element, _, refcon in
            guard let refcon else { return }
            let watcher = Unmanaged<DockWatcher>.fromOpaque(refcon).takeUnretainedValue()
            nonisolated(unsafe) let element = element
            MainActor.assumeIsolated { watcher.selectionChanged(element) }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return false }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard AXObserverAddNotification(created, first, kAXSelectedChildrenChangedNotification as CFString, refcon) == .success else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
        list = first
        dockPID = pid
        log.info("watching the Dock")
        return true
    }

    private func selectionChanged(_ element: AXUIElement) {
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedChildrenAttribute as CFString, &selected) == .success,
              let item = (selected as? [AXUIElement])?.first else {
            onHover?(nil)
            return
        }
        onHover?(Self.read(item))
    }

    private static func value(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var raw: CFTypeRef?
        return AXUIElementCopyAttributeValue(item, name as CFString, &raw) == .success ? raw : nil
    }

    private static func read(_ item: AXUIElement) -> DockItem? {
        guard value(item, kAXSubroleAttribute) as? String == "AXApplicationDockItem",
              let url = value(item, kAXURLAttribute) as? URL ?? (value(item, kAXURLAttribute) as? String).flatMap(URL.init(string:)),
              let frame = frame(of: item) else { return nil }
        return DockItem(url: url, title: value(item, kAXTitleAttribute) as? String ?? "", frame: frame, handle: WindowHandle(item))
    }

    /// Where an icon is right now, in Cocoa screen coordinates.
    static func frame(of item: AXUIElement) -> CGRect? {
        guard let position = value(item, kAXPositionAttribute), let size = value(item, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent) else { return nil }
        let height = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: origin.x, y: height - origin.y - extent.height, width: extent.width, height: extent.height)
    }
}
