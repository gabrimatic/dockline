import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let log = AppFacts.log("app")
    private let settings = AppSettings.shared
    private var statusItem: NSStatusItem?
    private let front = FrontWatcher()
    private let dock = DockWatcher()
    private lazy var preview = DockPreview(settings: settings)
    private lazy var switcher = Switcher(settings: settings, front: front)

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Relocate.offerIfNeeded() { return }
        Shell.start(self, access: [
            .accessibility("To see which Dock icon the pointer is on, list an app’s windows and bring one forward."),
            .screenRecording("To take the pictures of your windows. They stay in memory on this Mac."),
        ])
        switcher.onOpen = { [weak self] in self?.preview.hide(animated: false) }
        dock.onHover = { [weak self] item in self?.preview.hover(item) }
        settings.onChange = { [weak self] in self?.applyState() }
        settings.onMenuBarIconChange = { [weak self] in self?.applyStatusItem() }
        AccessCenter.shared.onChange = { [weak self] in self?.applyState() }
        applyStatusItem()
        applyState()
        Shell.showAtLaunch()
        log.info("launched, ready: \(AccessCenter.shared.ready, privacy: .public), menu bar icon: \(self.settings.showMenuBarIcon, privacy: .public)")
    }

    private var trusted: Bool { AccessCenter.shared["accessibility"]?.isAllowed ?? false }

    /// Shows the menu bar icon only when the setting is on. Everything it offers is also in Settings.
    private func applyStatusItem() {
        if settings.showMenuBarIcon {
            guard statusItem == nil else { return updateIcon() }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.autosaveName = "Dockline"
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
            updateIcon()
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    /// Runs the watchers only when they can work and are wanted.
    private func applyState() {
        let on = trusted && !settings.isPaused
        if on { front.start() } else { front.stop() }
        if on, settings.dockPreviews { dock.start() } else { dock.stop(); preview.hide() }
        if on, settings.switcher { switcher.start() } else { switcher.stop() }
        updateIcon()
    }

    private var stateLine: String {
        if !trusted { return "Needs your permission" }
        if settings.paused { return "Paused" }
        if settings.focusPaused { return "Paused by Focus" }
        return AccessCenter.shared.ready ? "On" : "On, without pictures"
    }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        button.image = BrandMark.menuBarImage(description: "Dockline")
        button.appearsDisabled = settings.isPaused || !trusted
        button.toolTip = settings.isPaused || !trusted ? "Dockline: \(stateLine)" : "Dockline"
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Shell.reopen()
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        // Dockline changes nothing outside itself; this only takes its panels and watchers down cleanly.
        preview.hide(animated: false)
        switcher.stop()
        dock.stop()
        front.stop()
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        AccessCenter.shared.refresh()
        menu.removeAllItems()
        menu.addItem(.header(state: stateLine))
        if let needed = NSMenuItem.accessNeeded() { menu.addItem(needed) }
        menu.addItem(.separator())
        menu.addItem(ActionItem("Pause Dockline", symbol: "pause.circle", on: settings.paused) { [settings] in settings.paused.toggle() })
        NSMenuItem.standardEnd().forEach(menu.addItem)
    }

    /// The Dock icon shows while a window is open, and offers the same switch.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(ActionItem("Pause Dockline", on: settings.paused) { [settings] in settings.paused.toggle() })
        return menu
    }
}

extension AppDelegate: ShellHost {
    var tagline: String { "Every window, sharp, from your Dock." }
    var welcomeLine: String { "Rest the pointer on a Dock icon to see every window of that app, sharp and one click away." }
    var welcomeScene: AnyView { AnyView(DockScene()) }
    var onboardingDone: Bool {
        get { settings.onboardingDone }
        set { settings.onboardingDone = newValue }
    }
    var pause: PauseSwitch? { PauseSwitch(isOn: { [settings] in settings.paused }, toggle: { [settings] in settings.paused.toggle() }) }

    var tips: [Tip] {
        [Tip(what: "See an app’s windows", how: "Rest the pointer on its Dock icon"),
         Tip(what: "Bring a window forward", how: "Click its card"),
         Tip(what: "Close, minimize, full screen", how: "Point at a card"),
         Tip(what: "Switch windows", how: "Hold Option, press Tab"),
         Tip(what: "In the switcher", how: "Arrows move, W closes, M minimizes, H hides, Q quits")]
    }

    var pages: [SettingsPage] {
        [SettingsPage("previews", "Dock Previews", symbol: "dock.rectangle", isOn: { AppSettings.shared.dockPreviews }) { PreviewsPane() },
         SettingsPage("switcher", "Window Switcher", symbol: "rectangle.on.rectangle", isOn: { AppSettings.shared.switcher }) { SwitcherPane() },
         SettingsPage("general", "General", symbol: "gearshape", section: "") { GeneralPane() },
         .permissions(note: "Dockline makes no network requests. Window pictures stay in memory, and password managers are never captured. macOS asks again about once a month whether Dockline may keep taking them: choose Allow."),
         .about]
    }
}
