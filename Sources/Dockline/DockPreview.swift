import AppKit
import SwiftUI

/// The panel over a Dock icon: every window of the app, sharp, one click from the front.
@MainActor
final class DockPreview {
        private let settings: AppSettings
    private let model = PreviewModel()
    private let panel = FloatingPanel()
    private var hosting: FirstClickHostingView<PreviewRoot>?
    private var item: DockItem?
    /// The icon the panel belongs to, kept while the pointer is on the panel.
    private var shown: DockItem?
    private var app: NSRunningApplication?
    private var showTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var liveTask: Task<Void, Never>?
    private var clickMonitor: Any?
    private var fading: Task<Void, Never>?
    private var settling: Task<Void, Never>?
    private var termination: NSObjectProtocol?
    private(set) var isVisible = false
    /// A picture this old is taken again while its card is on screen.
    static let liveEvery: Duration = .milliseconds(800)
    /// Long enough to cross from the icon to the panel.
    static let hideGrace: Duration = .milliseconds(320)
    /// From the icon's frame, which is taller than what it draws: this also covers the Dock's own name label.
    static let gap: CGFloat = -6
    static let switchDelay = 0.13

    init(settings: AppSettings) {
        self.settings = settings
        // The app under the panel quit, from the panel or on its own: there is nothing left to show.
        termination = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                if let self, self.isVisible, pid == self.model.subject { self.hide() }
            }
        }
    }

    /// The Dock's selection moved.
    func hover(_ item: DockItem?) {
        guard !settings.isPaused, settings.dockPreviews else { hide(); return }
        guard let item else {
            showTask?.cancel()
            self.item = nil
            return
        }
        guard item != self.item || !isVisible else { return }
        self.item = item
        showTask?.cancel()
        // With a panel up, a moment's wait lets the pointer cross a neighbour on its way there.
        let wait = isVisible ? Self.switchDelay : settings.hoverDelay.seconds
        showTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await self?.present(item)
        }
    }

    private func present(_ item: DockItem, refreshing: Bool = false) async {
        var item = item
        // A refresh keeps the panel where it is: nothing moves under the pointer.
        if !refreshing, let frame = DockWatcher.frame(of: item.handle.element) { item.frame = frame }
        let target = item.url.standardizedFileURL
        // An app that is not running has no windows. Passing over its icon on the way to the panel is
        // the same as leaving the icons.
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.standardizedFileURL == target }) else {
            self.item = nil
            return
        }
        let pid = app.processIdentifier
        let windows = await WindowIndex.find(pid)
        // While the windows were read the pointer may have moved on, or the panel may have closed.
        guard refreshing ? (isVisible && shown == item) : (!Task.isCancelled && self.item == item) else { return }
        self.app = app
        let moving = isVisible && shown != item
        shown = item
        let screen = NSScreen.screens.first { $0.frame.intersects(item.frame) } ?? NSScreen.main
        model.readDisplayOptions()
        model.edge = Self.dockEdge
        let cards = windows.map { PreviewCard(info: $0.info, handle: $0.handle, image: Keeper.shared.picture($0.info.id)) }
        let area = screen?.visibleFrame.size ?? CGSize(width: 1_200, height: 800)
        withAnimation(isVisible ? (model.reduceMotion ? .easeOut(duration: 0.1) : .snappy(duration: 0.24, extraBounce: 0)) : nil) {
            model.mode = .dock
            model.subject = pid
            model.appName = app.localizedName ?? item.title
            model.appIcon = app.icon
            model.icons = [pid: app.icon ?? NSImage()]
            model.names = [pid: model.appName]
            model.hovered = nil
            model.arrange(cards, height: settings.previewSize.height, limit: CGSize(width: area.width - 80, height: area.height - 120))
        }
        installHosting()
        if isVisible {
            // SwiftUI takes the new content on its next pass: size the panel after it.
            DispatchQueue.main.async { [weak self] in self?.place(item, on: screen, gliding: moving) }
        } else {
            fading?.cancel()
            place(item, on: screen)
            panel.orderFrontRegardless()
            isVisible = true
            watchClicks()
            followPointer()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isVisible else { return }
                self.place(item, on: screen)
                withAnimation(self.model.reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.3, bounce: 0.18)) { self.model.appeared = true }
            }
        }
        keepLive(windows.map(\.info))
        if !refreshing { settle(on: screen) }
    }

    /// A magnified Dock is still growing its icon when the panel shows. The panel follows until it rests, or
    /// until the pointer is on its way to the panel: nothing moves under it then.
    private func settle(on screen: NSScreen?) {
        settling?.cancel()
        settling = Task { [weak self] in
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(110))
                guard let self, !Task.isCancelled, self.isVisible, var item = self.shown,
                      let frame = DockWatcher.frame(of: item.handle.element) else { return }
                guard frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) else { return }
                if abs(frame.midX - item.frame.midX) < 1.5, abs(frame.maxY - item.frame.maxY) < 1.5 { continue }
                item.frame = frame
                self.shown = item
                self.place(item, on: screen, gliding: true)
            }
        }
    }

    private func installHosting() {
        guard hosting == nil else { return }
        let view = FirstClickHostingView(rootView: PreviewRoot(model: model, handlers: handlers()))
        view.sizingOptions = [.intrinsicContentSize]
        panel.contentView = view
        hosting = view
    }

    /// Which side of the screen the Dock is on, from its own setting. An icon near a corner is close to two
    /// edges, so its position alone cannot say.
    private static var dockEdge: PreviewModel.Edge {
        switch CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String {
        case "left": .left
        case "right": .right
        default: .bottom
        }
    }

    /// Above a bottom Dock, beside a side one, centred on the icon and fully on screen. Between two icons
    /// the panel glides instead of jumping.
    private func place(_ item: DockItem, on screen: NSScreen?, gliding: Bool = false) {
        guard let hosting, let screen else { return }
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        guard size.width > 20, size.height > 20 else { return }
        let area = screen.frame, icon = item.frame, pad = PreviewRoot.padding
        var origin: CGPoint
        switch model.edge {
        case .bottom, .center: origin = CGPoint(x: icon.midX - size.width / 2, y: icon.maxY + Self.gap - pad)
        case .left: origin = CGPoint(x: icon.maxX + Self.gap - pad, y: icon.midY - size.height / 2)
        case .right: origin = CGPoint(x: icon.minX - Self.gap - size.width + pad, y: icon.midY - size.height / 2)
        }
        origin.x = min(max(origin.x, area.minX - pad + 8), area.maxX - size.width + pad - 8)
        origin.y = min(max(origin.y, area.minY - pad + 8), area.maxY - size.height + pad - 8)
        let target = CGRect(origin: origin, size: size)
        guard gliding, !model.reduceMotion else {
            panel.setFrame(target, display: true)
            return
        }
        // The new size at once, centred where the panel was, and then the way over.
        let old = panel.frame
        var start = target
        if model.edge == .bottom { start.origin.x = old.midX - size.width / 2 } else { start.origin.y = old.midY - size.height / 2 }
        panel.setFrame(start, display: true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().setFrame(target, display: true)
        }
    }

    /// Windows that can be seen at full size stay current while their cards are up.
    private func keepLive(_ windows: [WindowInfo]) {
        liveTask?.cancel()
        let live = windows.filter { !$0.parked && !$0.minimized && !$0.elsewhere }
        guard !live.isEmpty else { return }
        liveTask = Task { [weak self] in
            var live = live
            while !Task.isCancelled, !live.isEmpty {
                // Nobody has touched the Mac for a while: the pictures up are still right.
                if CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < FrontWatcher.idle {
                    for window in live {
                        guard !Task.isCancelled else { return }
                        if await Keeper.shared.keep(window), let image = Keeper.shared.picture(window.id) {
                            self?.model.update(window.id, image: image)
                        } else {
                            // Closed, or out of reach: asking again every moment would only cost.
                            live.removeAll { $0.id == window.id }
                        }
                    }
                }
                try? await Task.sleep(for: Self.liveEvery)
            }
        }
    }

    /// The panel stays while the pointer is on it or on its icon. Position decides, not the Dock's word
    /// that the pointer left, which does not always come. This only runs with a panel open.
    private func followPointer() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            var awaySince: ContinuousClock.Instant?
            while !Task.isCancelled, let self, self.isVisible {
                let pointer = NSEvent.mouseLocation
                let onPanel = self.panel.frame.insetBy(dx: PreviewRoot.padding - 6, dy: PreviewRoot.padding - 6).contains(pointer)
                let onIcon = self.shown?.frame.insetBy(dx: -14, dy: -14).contains(pointer) ?? false
                if onPanel || onIcon {
                    awaySince = nil
                } else if let since = awaySince {
                    if since.duration(to: .now) >= Self.hideGrace { self.hide(); return }
                } else {
                    awaySince = .now
                }
                try? await Task.sleep(for: .milliseconds(90))
            }
        }
    }

    func hide(animated: Bool = true) {
        showTask?.cancel()
        hideTask?.cancel()
        liveTask?.cancel()
        settling?.cancel()
        item = nil
        guard isVisible else { return }
        isVisible = false
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        guard animated else { return finishHiding() }
        withAnimation(.easeIn(duration: 0.13)) { model.appeared = false }
        fading = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, !Task.isCancelled, !self.isVisible else { return }
            self.finishHiding()
        }
    }

    private func finishHiding() {
        model.appeared = false
        panel.orderOut(nil)
        model.rows = []
    }

    /// A click anywhere else, the Dock included, ends the preview.
    private func watchClicks() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }

    private func handlers() -> PreviewHandlers {
        var h = PreviewHandlers()
        h.focus = { [weak self] card in
            WindowIndex.focus(card.info, handle: card.handle)
            self?.hide()
        }
        h.close = { [weak self] card in
            self?.liveTask?.cancel()
            WindowIndex.close(card.handle)
            self?.refreshSoon()
        }
        h.minimize = { [weak self] card in
            // A picture taken while the window is flying to the Dock would replace the sharp one.
            self?.liveTask?.cancel()
            WindowIndex.setMinimized(!card.info.minimized, card.handle)
            self?.refreshSoon()
        }
        h.fullScreen = { [weak self] card in
            WindowIndex.focus(card.info, handle: card.handle)
            WindowIndex.toggleFullScreen(card.handle)
            self?.hide()
        }
        h.hideApp = { [weak self] in
            self?.app?.hide()
            self?.hide()
        }
        h.quitApp = { [weak self] in
            self?.app?.terminate()
            self?.hide()
        }
        h.openApp = { [weak self] in
            if let url = self?.app?.bundleURL { NSWorkspace.shared.open(url) }
            self?.hide()
        }
        return h
    }

    private func refreshSoon() {
        guard let shown else { return }
        Task { [weak self] in
            // Past the minimize animation.
            try? await Task.sleep(for: .milliseconds(750))
            guard let self, self.isVisible else { return }
            await self.present(shown, refreshing: true)
        }
    }
}
