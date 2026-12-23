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
        NSApp.activate(ignoringOtherApps: true)
        let move = alert.runModal() == .alertFirstButtonReturn
        NSApp.setActivationPolicy(.accessory)
        guard move else { return false }
        do {
            let target = try install(from: here)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.arguments = ["--restarted"]
            NSWorkspace.shared.openApplication(at: target, configuration: configuration) { _, _ in
                Task { @MainActor in NSApp.terminate(nil) }
            }
            return true
        } catch {
            let failed = NSAlert(error: error)
            failed.messageText = "\(AppFacts.name) could not be moved"
            failed.informativeText = "Drag it to the Applications folder in Finder, then open it from there. (\(error.localizedDescription))"
            failed.runModal()
            return false
        }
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
