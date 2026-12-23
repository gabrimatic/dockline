import AppKit
import ApplicationServices

/// The window server's private calls Dockline uses, loaded at run time. Each has a public way around it,
/// so a macOS without them loses precision and nothing else.
enum WindowServer {
    nonisolated(unsafe) private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static func load<T>(_ name: String, _ type: T.Type, from library: UnsafeMutableRawPointer? = skyLight) -> T? {
        dlsym(library, name).map { unsafeBitCast($0, to: type) }
    }

    private static let connection: Int32? = load("SLSMainConnectionID", (@convention(c) () -> Int32).self)?()
    private static let spacesForWindows = load("SLSCopySpacesForWindows", (@convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?).self)
    private static let setFront = load("_SLPSSetFrontProcessWithOptions",
                                       (@convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> CGError).self)
    private static let postEvent = load("SLPSPostEventRecordTo",
                                        (@convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError).self)
    private static let processForPID = load("GetProcessForPID", (@convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus).self,
                                            from: UnsafeMutableRawPointer(bitPattern: -2))

    /// Whether a window belongs to a Space. A background tab of a tabbed window has a title and a size
    /// like any window, and belongs to none. True when macOS cannot say.
    static func isInSpace(_ id: CGWindowID) -> Bool {
        guard let connection, let spacesForWindows else { return true }
        let spaces = spacesForWindows(connection, 0x7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue() as? [NSNumber]
        return !(spaces?.isEmpty ?? false)
    }

    /// Brings exactly this window forward with the keyboard, on whatever Space it is, and leaves the app's
    /// other windows where they are. Returns false when macOS has no such call.
    @MainActor static func bringForward(_ id: CGWindowID, pid: pid_t) -> Bool {
        guard let processForPID, let setFront, let postEvent else { return false }
        var psn = ProcessSerialNumber()
        guard processForPID(pid, &psn) == noErr, setFront(&psn, id, 0x200) == .success else { return false }
        // A click on the window's title bar, as the server records it: this is what makes the window key.
        var bytes = [UInt8](repeating: 0, count: 0xF8)
        bytes[0x04] = 0xF8
        bytes[0x3A] = 0x10
        for index in 0x20..<0x30 { bytes[index] = 0xFF }
        withUnsafeBytes(of: id) { raw in for (offset, byte) in raw.enumerated() { bytes[0x3C + offset] = byte } }
        for phase: UInt8 in [1, 2] {
            bytes[0x08] = phase
            _ = postEvent(&psn, &bytes)
        }
        return true
    }

    /// What the window server knows about one window.
    struct Entry: Sendable {
        let id: CGWindowID
        let bounds: CGRect
        let title: String
        let onScreen: Bool
    }

    /// Every ordinary window, by the process that owns it. One call for all apps.
    static func windows() -> [pid_t: [Entry]] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var result: [pid_t: [Entry]] = [:]
        for entry in list {
            guard entry[kCGWindowLayer as String] as? Int == 0, let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let id = entry[kCGWindowNumber as String] as? CGWindowID, let raw = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw) else { continue }
            result[pid, default: []].append(Entry(id: id, bounds: bounds, title: entry[kCGWindowName as String] as? String ?? "",
                                                  onScreen: entry[kCGWindowIsOnscreen as String] as? Bool ?? false))
        }
        return result
    }
}
