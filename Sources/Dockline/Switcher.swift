import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Option-Tab: every window on the Mac, most recently used first. Hold Option and press Tab to move,
/// let go to switch. It needs no input monitoring: the shortcut is a system hot key, and the panel takes
/// the keyboard only while it is open.
@MainActor
final class Switcher {
    private let settings: AppSettings
    private let front: FrontWatcher
    private let model = PreviewModel()
    private let panel = FloatingPanel()
    private var hosting: FirstClickHostingView<PreviewRoot>?
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var releaseTimer: Timer?
    private var opening = false
    /// Presses that came while the windows were still being read.
    private var pendingSteps = 0
    private var pointerAtOpen = CGPoint.zero
    private var screen: NSScreen?
    private var reloading: Task<Void, Never>?
    private var fading: Task<Void, Never>?
    private(set) var isOpen = false
    /// Told as the panel opens, so nothing else of Dockline's stays on screen with it.
    var onOpen: (() -> Void)?

    private static let carbonHandler: EventHandlerUPP = { _, event, _ in
        var id = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                          MemoryLayout<EventHotKeyID>.size, nil, &id)
        let backward = id.id == 2
        MainActor.assumeIsolated { Switcher.active?.pressed(backward: backward) }
        return noErr
    }
    private static weak var active: Switcher?
    private var hotKeys: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?

    init(settings: AppSettings, front: FrontWatcher) {
        self.settings = settings
        self.front = front
    }

    func start() {
        guard hotKeys.isEmpty else { return }
        Self.active = self
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        if handler == nil { InstallEventHandler(GetApplicationEventTarget(), Self.carbonHandler, 1, &spec, nil, &handler) }
        for (number, modifiers) in [(UInt32(1), UInt32(optionKey)), (UInt32(2), UInt32(optionKey | shiftKey))] {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x444B4C4E), id: number)
            let status = RegisterEventHotKey(UInt32(kVK_Tab), modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { hotKeys.append(ref) } else {
                AppFacts.log("switcher").error("Option-Tab could not be registered (\(status)): another app has it")
            }
        }
    }

    func stop() {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys.removeAll()
        cancel()
    }

    private func pressed(backward: Bool) {
        if isOpen {
            model.moveSelection(by: backward ? -1 : 1)
        } else if opening {
            pendingSteps += backward ? -1 : 1
        } else {
            opening = true
            Task { await open(backward: backward) }
        }
    }

    /// Every window of every app with a Dock icon, the ones in use first.
    private func readWindows() async -> (cards: [PreviewCard], apps: [NSRunningApplication]) {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        let pids = apps.map(\.processIdentifier)
        let found = await Task.detached(priority: .userInitiated) { await WindowIndex.windows(of: pids) }.value
        let rank = Dictionary(front.recent.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let ordered = found.enumerated().sorted {
            (rank[$0.element.info.id] ?? Int.max, $0.offset) < (rank[$1.element.info.id] ?? Int.max, $1.offset)
        }.map(\.element)
        return (ordered.map { PreviewCard(info: $0.info, handle: $0.handle, image: Keeper.shared.picture($0.info.id)) }, apps)
    }

    private func open(backward: Bool) async {
        pendingSteps = 0
        defer { opening = false }
        let (cards, apps) = await readWindows()
        guard !cards.isEmpty else { return }
        let count = cards.count
        let start = (((backward ? -1 : 1) + pendingSteps) % count + count) % count
        // Let go already: a quick press means "the window before this one".
        guard NSEvent.modifierFlags.contains(.option) else {
            WindowIndex.focus(cards[start].info, handle: cards[start].handle)
            return
        }
        fading?.cancel()
        onOpen?()
        model.mode = .switcher
        model.edge = .center
        model.icons = Dictionary(apps.compactMap { app in app.icon.map { (app.processIdentifier, $0) } }, uniquingKeysWith: { first, _ in first })
        model.names = Dictionary(apps.map { ($0.processIdentifier, $0.localizedName ?? "") }, uniquingKeysWith: { first, _ in first })
        model.readDisplayOptions()
        model.hovered = nil
        screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        arrange(cards)
        model.selected = cards[start].id
        installHosting()
        place()
        panel.allowsKey = true
        panel.ignoresMouseEvents = false
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        isOpen = true
        pointerAtOpen = NSEvent.mouseLocation
        watchInput()
        // SwiftUI takes the new content on its next pass: size the panel after it.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isOpen else { return }
            self.place()
            withAnimation(self.model.reduceMotion ? .easeOut(duration: 0.08) : .spring(duration: 0.2, bounce: 0.1)) { self.model.appeared = true }
        }
        fillPictures(cards)
    }

    /// Takes a picture of every window on screen that has none yet, while the panel is up.
    private func fillPictures(_ cards: [PreviewCard]) {
        let missing = cards.filter { $0.image == nil && !$0.info.parked && !$0.info.minimized && !$0.info.elsewhere }.map(\.info)
        guard !missing.isEmpty else { return }
        Task { [weak self] in
            for info in missing {
                guard let self, self.isOpen else { return }
                if await Keeper.shared.keep(info), let image = Keeper.shared.picture(info.id) { self.model.update(info.id, image: image) }
            }
        }
    }

    private func arrange(_ cards: [PreviewCard]) {
        let area = screen?.visibleFrame.size ?? CGSize(width: 1_200, height: 800)
        model.arrange(cards, height: settings.previewSize.height * 0.8, limit: CGSize(width: area.width * 0.86, height: area.height * 0.84))
    }

    private func installHosting() {
        guard hosting == nil else { return }
        var h = PreviewHandlers()
        h.focus = { [weak self] card in self?.choose(card) }
        h.close = { [weak self] card in self?.act { WindowIndex.close(card.handle) } }
        h.minimize = { [weak self] card in self?.act { WindowIndex.setMinimized(!card.info.minimized, card.handle) } }
        h.fullScreen = { [weak self] card in
            self?.cancel()
            WindowIndex.focus(card.info, handle: card.handle)
            WindowIndex.toggleFullScreen(card.handle)
        }
        let view = FirstClickHostingView(rootView: PreviewRoot(model: model, handlers: h))
        view.sizingOptions = [.intrinsicContentSize]
        panel.contentView = view
        hosting = view
    }

    private func place() {
        guard let hosting, let screen else { return }
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        guard size.width > 20 else { return }
        let area = screen.visibleFrame
        panel.setFrame(CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height), display: true)
    }

    // MARK: Acting without leaving

    private var selectedCard: PreviewCard? { model.cards.first { $0.id == model.selected } }

    /// Does something to a window and shows what is left, with the selection on its neighbour.
    private func act(_ action: () -> Void) {
        action()
        reloading?.cancel()
        reloading = Task { [weak self] in
            // Past the close or minimize animation, and once more for an app that takes its time.
            for wait in [350, 700] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard let self, !Task.isCancelled, self.isOpen else { return }
                let before = self.model.cards.map(\.id), selected = self.model.selected
                let (cards, _) = await self.readWindows()
                guard !Task.isCancelled, self.isOpen else { return }
                guard !cards.isEmpty else { return self.cancel() }
                // The order stays as it was: nothing moves under the pointer.
                let place = Dictionary(before.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
                let sorted = cards.sorted { (place[$0.id] ?? Int.max) < (place[$1.id] ?? Int.max) }
                withAnimation(self.model.reduceMotion ? .easeOut(duration: 0.1) : .snappy(duration: 0.22, extraBounce: 0)) {
                    self.arrange(sorted)
                    if !sorted.contains(where: { $0.id == selected }) {
                        let index = before.firstIndex { $0 == selected } ?? 0
                        self.model.selected = sorted[min(index, sorted.count - 1)].id
                    }
                }
                DispatchQueue.main.async { [weak self] in self?.place() }
            }
        }
    }

    private func watchInput() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let code = Int(event.keyCode), typed = event.charactersIgnoringModifiers?.lowercased()
            MainActor.assumeIsolated { self?.key(code, typed) }
            return nil
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
        // Let go of Option: a short timer that only runs while the panel is open, so a release that
        // reaches no window still counts.
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        releaseTimer = timer
    }

    private func tick() {
        if !NSEvent.modifierFlags.contains(.option) { return chooseSelected() }
        // Pointing at a card selects it, once the pointer has really moved: a panel that opens under a
        // resting pointer must not change the choice.
        let pointer = NSEvent.mouseLocation
        if hypot(pointer.x - pointerAtOpen.x, pointer.y - pointerAtOpen.y) > 4, let hovered = model.hovered, hovered != lastHovered {
            model.selected = hovered
        }
        lastHovered = model.hovered
    }
    private var lastHovered: CGWindowID?

    private func key(_ code: Int, _ typed: String?) {
        switch code {
        case kVK_Escape: return cancel()
        case kVK_LeftArrow: return model.moveSelection(by: -1)
        case kVK_RightArrow: return model.moveSelection(by: 1)
        case kVK_UpArrow: return model.moveSelection(rows: -1)
        case kVK_DownArrow: return model.moveSelection(rows: 1)
        case kVK_Return, kVK_ANSI_KeypadEnter: return chooseSelected()
        default: break
        }
        guard let card = selectedCard else { return }
        let app = NSRunningApplication(processIdentifier: card.info.pid)
        switch typed {
        case "w": act { WindowIndex.close(card.handle) }
        case "m": act { WindowIndex.setMinimized(!card.info.minimized, card.handle) }
        case "h": act { app?.hide() }
        case "q": act { app?.terminate() }
        default: break
        }
    }

    private func chooseSelected() {
        if let card = selectedCard { choose(card) } else { cancel() }
    }

    private func choose(_ card: PreviewCard) {
        cancel()
        WindowIndex.focus(card.info, handle: card.handle)
    }

    func cancel() {
        releaseTimer?.invalidate()
        releaseTimer = nil
        reloading?.cancel()
        for monitor in [keyMonitor, clickMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
        keyMonitor = nil
        clickMonitor = nil
        lastHovered = nil
        guard isOpen else { return }
        isOpen = false
        // The keyboard goes back at once; the picture fades after it.
        panel.allowsKey = false
        panel.ignoresMouseEvents = true
        panel.resignKey()
        withAnimation(.easeOut(duration: 0.1)) { model.appeared = false }
        fading = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, !self.isOpen else { return }
            self.panel.orderOut(nil)
            self.panel.ignoresMouseEvents = false
            self.model.rows = []
        }
    }
}
