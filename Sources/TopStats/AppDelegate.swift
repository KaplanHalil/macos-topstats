import AppKit
import Combine
import SwiftUI

/// The status bar hosting view lets every click fall through to the
/// NSStatusBarButton, which keeps native highlight and accessibility.
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let sampler = Sampler()
    private let state = PanelState()
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var frames: [Tab: CGRect] = [:]
    private var keyMonitor: Any?
    private var lastClose: (tab: Tab, time: TimeInterval)?
    private var defaultsObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.register()
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--snapshot"), index + 1 < arguments.count {
            sampler.start(interval: 0.5)
            let seconds = arguments.firstIndex(of: "--seconds").flatMap { Double(arguments[safe: $0 + 1] ?? "") } ?? 8
            Snapshot.run(into: URL(fileURLWithPath: arguments[index + 1]), sampler: sampler, state: state, seconds: seconds)
            return
        }
        // `open -a TopStats --args --enable-login-item` turns on Open at login
        // without opening the panel (handy for scripted installs).
        if arguments.contains("--enable-login-item"), LaunchAtLogin.isAvailable {
            LaunchAtLogin.set(true)
        }
        setUpStatusItem()
        setUpPopover()
        sampler.start(interval: Settings.intervalValue)

        var interval = Settings.intervalValue
        defaultsObserver = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    let current = Settings.intervalValue
                    if current != interval {
                        interval = current
                        self?.sampler.start(interval: current)
                    }
                }
            }
    }

    // MARK: Status item

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: 120)
        statusItem.autosaveName = "TopStats"
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.setAccessibilityLabel("TopStats")

        let bar = BarView(
            sampler: sampler,
            state: state,
            onWidth: { [weak self] width in
                guard width > 0 else { return }
                self?.statusItem.length = ceil(width)
            },
            onFrames: { [weak self] frames in self?.frames = frames }
        )
        let hosting = PassthroughHostingView(rootView: bar)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: button.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: button.bottomAnchor),
        ])
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            openActivityMonitor()
            return
        }
        let tab = segment(at: clickX(in: sender, event: event)) ?? state.tab

        if popover.isShown {
            if tab == state.tab && !state.showingSettings {
                popover.performClose(nil)
            } else {
                state.showingSettings = false
                state.tab = tab
                popover.positioningRect = anchorRect(for: tab, in: sender)
            }
            return
        }
        // A transient popover closes on mouse-down, before this action runs on
        // mouse-up; clicking the open segment again should simply close it.
        if let last = lastClose, last.tab == tab, ProcessInfo.processInfo.systemUptime - last.time < 0.3 {
            return
        }
        state.showingSettings = false
        state.tab = tab
        showPopover(relativeTo: anchorRect(for: tab, in: sender), of: sender)
    }

    /// Horizontal click position inside the status button.
    ///
    /// On recent macOS versions the status item's event can report a
    /// `locationInWindow` that doesn't match the button's window (a click on
    /// CPU came through as x=188, inside GPU), so derive the position from
    /// the pointer's screen location and the button's on-screen frame.
    private func clickX(in button: NSStatusBarButton, event: NSEvent) -> CGFloat {
        if let window = button.window {
            let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
            let x = NSEvent.mouseLocation.x - rect.minX
            if x >= -2 && x <= rect.width + 2 { return x }
        }
        return button.convert(event.locationInWindow, from: nil).x
    }

    /// The segment under `x`, or the nearest one when the click lands in a gap.
    private func segment(at x: CGFloat) -> Tab? {
        if let hit = frames.first(where: { $0.value.minX <= x && x <= $0.value.maxX }) { return hit.key }
        return frames.min { distance($0.value, x) < distance($1.value, x) }?.key
    }

    private func distance(_ r: CGRect, _ x: CGFloat) -> CGFloat {
        x < r.minX ? r.minX - x : x > r.maxX ? x - r.maxX : 0
    }

    private func anchorRect(for tab: Tab, in button: NSView) -> NSRect {
        guard let frame = frames[tab] else { return button.bounds }
        return NSRect(x: frame.minX, y: button.bounds.minY, width: frame.width, height: button.bounds.height)
    }

    // MARK: Popover

    private func setUpPopover() {
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let actions = PanelActions(
            openActivityMonitor: { [weak self] in self?.openActivityMonitor() },
            quit: { NSApp.terminate(nil) }
        )
        let controller = NSHostingController(rootView: PanelView(sampler: sampler, state: state, actions: actions))
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
    }

    private func showPopover(relativeTo rect: NSRect, of view: NSView) {
        sampler.panelVisible = true
        state.isOpen = true
        NSApp.activate()
        popover.show(relativeTo: rect, of: view, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        installKeyMonitor()
    }

    func popoverDidClose(_ notification: Notification) {
        lastClose = (state.tab, ProcessInfo.processInfo.systemUptime)
        sampler.panelVisible = false
        state.isOpen = false
        state.showingSettings = false
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Keyboard shortcuts while the panel is open, matching the Omarchy
    /// widget: ←/→ or h/l switch tabs, 1–4 jump, r refreshes, s settings.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated { self.handleKey(event) ? nil : event }
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard popover.isShown else { return false }
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty == false {
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "q" {
                NSApp.terminate(nil)
                return true
            }
            return false
        }
        let tabs = availableTabs
        switch event.keyCode {
        case 53: popover.performClose(nil); return true // esc
        case 123: step(-1, in: tabs); return true // ←
        case 124: step(1, in: tabs); return true // →
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "h": step(-1, in: tabs)
        case "l": step(1, in: tabs)
        case "r": sampler.refreshProcesses()
        case "s": state.showingSettings.toggle()
        case let key? where Int(key).map({ (1...tabs.count).contains($0) }) == true:
            state.showingSettings = false
            state.tab = tabs[Int(key)! - 1]
        default: return false
        }
        repositionPopover()
        return true
    }

    private var availableTabs: [Tab] {
        Tab.allCases.filter { tab in
            switch tab {
            case .gpu: return Settings.gpuEnabled && sampler.gpu != nil
            case .network: return UserDefaults.standard.bool(forKey: Settings.showNetwork)
            default: return true
            }
        }
    }

    private func step(_ delta: Int, in tabs: [Tab]) {
        state.showingSettings = false
        let index = tabs.firstIndex(of: state.tab) ?? 0
        state.tab = tabs[(index + delta + tabs.count) % tabs.count]
    }

    private func repositionPopover() {
        guard let button = statusItem.button else { return }
        popover.positioningRect = anchorRect(for: state.tab, in: button)
    }

    private func openActivityMonitor() {
        popover.performClose(nil)
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
