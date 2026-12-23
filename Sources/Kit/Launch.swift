import AppKit
import Darwin

/// Starting, restarting and ending the app cleanly.
@MainActor
enum Launch {
    private static let restartArgument = "--restarted"
    private static var termination: DispatchSourceSignal?

    /// One instance only: a second launch hands over to the running copy, which shows its window, and
    /// ends. A copy started by `restart` waits for the old one to go instead.
    static func handOverIfRunning() {
        let own = ProcessInfo.processInfo.processIdentifier
        func other() -> NSRunningApplication? {
            NSRunningApplication.runningApplications(withBundleIdentifier: AppFacts.bundleID)
                .first { $0.processIdentifier != own && !$0.isTerminated && kill($0.processIdentifier, 0) == 0 }
        }
        guard var running = other() else { return }
        if CommandLine.arguments.contains(restartArgument) {
            for _ in 0..<50 {
                usleep(100_000)
                guard let still = other() else { return }
                running = still
            }
        }
        if let url = running.bundleURL { NSWorkspace.shared.open(url) }
        exit(0)
    }

    /// A plain `kill` skips `applicationWillTerminate`; this turns it into a normal quit.
    static func quitOnTerminate() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        termination = source
    }

    /// Launch leaves freed heap behind; this hands it back once everything has settled.
    static func returnMemorySoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    static func restart() { carryOn(from: Bundle.main.bundleURL) }

    /// Starts the app at `url` and ends this copy. The new one waits for this one to go before it does
    /// anything, so macOS reports it as started only after that: this copy must not wait for the report.
    static func carryOn(from url: URL, failed: (@MainActor (Error) -> Void)? = nil) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = [restartArgument]
        let leaving = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { NSApp.terminate(nil) }
        }
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            guard let error else { return }
            leaving.cancel()
            Task { @MainActor in failed?(error) }
        }
    }

    /// Running a Shortcuts action makes the system open the app in the background, and that arrives as a
    /// reopen too. Nobody opened the app then, so no window shows for it. True while the Apple event
    /// being handled came from `linkd`, the system service that runs App Intents.
    static var reopenedByIntentService: Bool {
        let senderPID: AEKeyword = 0x7370_6964 // 'spid', keySenderPIDAttr
        guard let pid = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: senderPID)?.int32Value, pid > 0 else { return false }
        var name = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &name, UInt32(name.count)) > 0 else { return false }
        return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) == "linkd"
    }
}
