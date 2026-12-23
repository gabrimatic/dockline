import AppKit

/// An app opened from its disk image or the Downloads folder works until the image is ejected or the file
/// moves, and then loses its permissions and its login item. So the first open there offers to
/// move the app to Applications and carries on from the new place.
@MainActor
enum Relocate {
    /// True when the app moved: this copy is about to end and nothing else should start.
    static func offerIfNeeded() -> Bool {
        let here = Bundle.main.bundleURL.standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let temporary = ["/Volumes/", "/private/var/folders/", "\(home)/Downloads/", "\(home)/Desktop/"]
        guard temporary.contains(where: here.path.hasPrefix) || here.path.contains("/AppTranslocation/") else { return false }

        let alert = NSAlert()
        alert.messageText = "Move \(AppFacts.name) to Applications?"
        alert.informativeText = "\(AppFacts.name) keeps its permissions and opens at login only when it stays in one place."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        NSApp.setActivationPolicy(.regular)
        // The launch is still under way here, and macOS gives the front to nobody until it is done. The
        // question comes forward once it is up.
        let forward = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !NSApp.isActive || !alert.window.isKeyWindow else { return }
                NSApp.activate(ignoringOtherApps: true)
                alert.window.orderFrontRegardless()
                alert.window.makeKey()
            }
        }
        RunLoop.main.add(forward, forMode: .modalPanel)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { forward.invalidate() }
        let move = alert.runModal() == .alertFirstButtonReturn
        forward.invalidate()
        NSApp.setActivationPolicy(.accessory)
        guard move else { return false }
        do {
            Launch.carryOn(from: try install(from: here)) { apologize($0) }
            return true
        } catch {
            apologize(error)
            return false
        }
    }

    private static func apologize(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = "\(AppFacts.name) could not be moved"
        alert.informativeText = "Drag it to the Applications folder in Finder, then open it from there. (\(error.localizedDescription))"
        alert.runModal()
    }

    /// Copies next to the target first and swaps, so a failed copy never replaces a good one.
    private static func install(from source: URL) throws -> URL {
        let files = FileManager.default
        let shared = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let folder = files.isWritableFile(atPath: shared.path) ? shared : files.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        let staged = folder.appendingPathComponent(".\(source.lastPathComponent).installing", isDirectory: true)
        try? files.removeItem(at: staged)
        try files.copyItem(at: source, to: staged)
        if files.fileExists(atPath: target.path) {
            _ = try files.replaceItemAt(target, withItemAt: staged)
        } else {
            try files.moveItem(at: staged, to: target)
        }
        return target
    }
}
