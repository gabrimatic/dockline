import AppKit
import ApplicationServices

/// One real window of an app. `size` is the window's true size from Accessibility. Stage Manager shrinks
/// a window in its strip for the window server too, so the two only agree when the window is full size.
struct WindowInfo: Identifiable, Equatable, Sendable {
    let id: CGWindowID
    let pid: pid_t
    let title: String
    let size: CGSize
    let minimized: Bool
    /// Stage Manager has it in the strip: no capture can see it at full size now.
    let parked: Bool
    /// It lives on another Space, where Accessibility cannot reach it.
    let elsewhere: Bool
}

/// The Accessibility handle of a window, for acting on it.
final class WindowHandle: @unchecked Sendable {
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element }
}

typealias FoundWindow = (info: WindowInfo, handle: WindowHandle?)

/// Finds an app's real windows: no helpers, tab strips or tooltips.
enum WindowIndex {
    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    /// Private but long stable. Loaded at runtime: without it, no Accessibility window matches, and
    /// only the window server's titled windows show, as icon cards with no controls.
    private static let getWindow: GetWindow? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
        .map { unsafeBitCast($0, to: GetWindow.self) }
    static let minimumSide: CGFloat = 120
    /// A window this much narrower on the server than it really is sits in the strip.
    static let parkedShare: CGFloat = 0.7

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }

    private static func size(of element: AXUIElement) -> CGSize? {
        guard let raw = value(element, kAXSizeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        // The type was checked above.
        return AXValueGetValue(unsafeDowncast(raw, to: AXValue.self), .cgSize, &size) ? size : nil
    }

    /// The windows of one app, asked off the main thread, since a busy app can take its timeout to answer.
    /// Dockline's own are asked on it: macOS answers a question about this process on the spot, and AppKit
    /// may only be asked there.
    static func find(_ pid: pid_t, server: [WindowServer.Entry]? = nil) async -> [FoundWindow] {
        if pid == getpid() { return await MainActor.run { windows(of: pid, server: server) } }
        return await Task.detached(priority: .userInitiated) { windows(of: pid, server: server) }.value
    }

    static func windows(of pid: pid_t, server: [WindowServer.Entry]? = nil) -> [FoundWindow] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        let server = server ?? WindowServer.windows()[pid] ?? []
        let elements = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        var standard: [FoundWindow] = [], dialogs: [FoundWindow] = []
        for element in elements {
            var id: CGWindowID = 0
            guard let getWindow, getWindow(element, &id) == .success, id != 0, let size = size(of: element),
                  size.width >= minimumSide, size.height >= minimumSide else { continue }
            let subrole = value(element, kAXSubroleAttribute) as? String
            let title = value(element, kAXTitleAttribute) as? String ?? ""
            let minimized = value(element, kAXMinimizedAttribute) as? Bool ?? false
            let bounds = server.first { $0.id == id }?.bounds
            let parked = !minimized && (bounds.map { $0.width < size.width * parkedShare } ?? false)
            let info = WindowInfo(id: id, pid: pid, title: title, size: size, minimized: minimized, parked: parked, elsewhere: false)
            if subrole == (kAXStandardWindowSubrole as String) {
                standard.append((info, WindowHandle(element)))
            } else if subrole == (kAXDialogSubrole as String), !title.isEmpty {
                dialogs.append((info, WindowHandle(element)))
            }
        }
        // A panel-only app such as a player still has a window; apps with real windows keep only those.
        var result = standard.isEmpty ? dialogs : standard
        // Windows on other Spaces are not in Accessibility, but they have a server title. A background
        // tab looks the same there and belongs to no Space.
        let known = Set(result.map(\.info.id))
        for window in server where !known.contains(window.id) && !window.onScreen && !window.title.isEmpty
            && window.bounds.width >= 200 && window.bounds.height >= 150 && WindowServer.isInSpace(window.id) {
            result.append((WindowInfo(id: window.id, pid: pid, title: window.title, size: window.bounds.size,
                                      minimized: false, parked: false, elsewhere: true), nil))
        }
        return result
    }

    /// The windows of many apps at once. Apps answer side by side, so one that is busy holds up only itself.
    static func windows(of pids: [pid_t]) async -> [FoundWindow] {
        let server = WindowServer.windows()
        return await withTaskGroup(of: (Int, [FoundWindow]).self) { group in
            for (index, pid) in pids.enumerated() {
                // An app the server lists no window for has none.
                guard let own = server[pid], own.contains(where: { $0.bounds.width >= minimumSide && $0.bounds.height >= 40 }) else { continue }
                group.addTask(priority: .userInitiated) { (index, await find(pid, server: own)) }
            }
            var all: [(Int, [FoundWindow])] = []
            for await found in group { all.append(found) }
            return all.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
    }

    // MARK: Acting on a window

    @MainActor static func focus(_ info: WindowInfo, handle: WindowHandle?) {
        guard let app = NSRunningApplication(processIdentifier: info.pid) else { return }
        if app.isHidden { app.unhide() }
        if let element = handle?.element, info.minimized {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        let direct = WindowServer.bringForward(info.id, pid: info.pid)
        if let element = handle?.element {
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        }
        if !direct { app.activate() }
    }

    @MainActor static func close(_ handle: WindowHandle?) {
        guard let element = handle?.element, let raw = value(element, kAXCloseButtonAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return }
        AXUIElementPerformAction(unsafeDowncast(raw, to: AXUIElement.self), kAXPressAction as CFString)
    }

    @MainActor static func setMinimized(_ on: Bool, _ handle: WindowHandle?) {
        guard let element = handle?.element else { return }
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, on ? kCFBooleanTrue : kCFBooleanFalse)
    }

    @MainActor static func toggleFullScreen(_ handle: WindowHandle?) {
        guard let element = handle?.element else { return }
        let on = value(element, "AXFullScreen") as? Bool ?? false
        AXUIElementSetAttributeValue(element, "AXFullScreen" as CFString, on ? kCFBooleanFalse : kCFBooleanTrue)
    }
}
