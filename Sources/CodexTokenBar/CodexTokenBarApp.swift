import AppKit
import Combine
import SwiftUI

@main
@MainActor
enum CodexTokenBarMain {
    private static let appDelegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = appDelegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = TokenUsageStore()
    private let popover = NSPopover()
    private var fallbackWindow: NSWindow?

    private var statusItem: NSStatusItem?
    private var cancellables: Set<AnyCancellable> = []
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let contentView = DashboardView(store: store)
        popover.contentViewController = NSHostingController(rootView: contentView)
        popover.behavior = .transient
        popover.delegate = self

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item

        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.image = NSImage(systemSymbolName: "chart.line.uptrend.xyaxis", accessibilityDescription: "Codex tokens")
            button.title = ""
            button.imagePosition = .imageOnly
            button.toolTip = store.menuBarLabel
        }

        store.$sessions
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateStatusTitle(self.store.menuBarLabel)
            }
            .store(in: &cancellables)

        store.start()
        updateStatusTitle(store.menuBarLabel)
        presentFallbackWindow()
    }

    @objc
    private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else {
            return
        }

        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            schedulePopoverConstraint(anchorButton: button)
            installClickOutsideDismissMonitors()
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func installClickOutsideDismissMonitors() {
        removeClickOutsideDismissMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.popover.isShown else { return }
            self.popover.performClose(nil)
        }

        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.popover.isShown else { return event }

            if event.window === self.popover.contentViewController?.view.window {
                return event
            }
            if event.window === self.statusItem?.button?.window {
                return event
            }

            self.popover.performClose(nil)
            return event
        }
    }

    private func removeClickOutsideDismissMonitors() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
        if let monitor = localClickMonitor {
            NSEvent.removeMonitor(monitor)
            localClickMonitor = nil
        }
    }

    private func schedulePopoverConstraint(anchorButton: NSStatusBarButton) {
        constrainPopoverToVisibleScreen(anchorButton: anchorButton)

        DispatchQueue.main.async { [weak self] in
            self?.constrainPopoverToVisibleScreen(anchorButton: anchorButton)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.constrainPopoverToVisibleScreen(anchorButton: anchorButton)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.constrainPopoverToVisibleScreen(anchorButton: anchorButton)
        }
    }

    private func constrainPopoverToVisibleScreen(anchorButton: NSStatusBarButton) {
        guard let popoverWindow = popover.contentViewController?.view.window else {
            return
        }

        let screen = popoverWindow.screen ?? anchorButton.window?.screen ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else {
            return
        }

        var frame = popoverWindow.frame
        let horizontalPadding: CGFloat = 10
        let verticalPadding: CGFloat = 10

        let maxWidth = max(320, visibleFrame.width - (horizontalPadding * 2))
        let maxHeight = max(380, visibleFrame.height - (verticalPadding * 2))

        if frame.width > maxWidth {
            frame.size.width = maxWidth
        }
        if frame.height > maxHeight {
            frame.size.height = maxHeight
        }

        if frame.maxX > visibleFrame.maxX - horizontalPadding {
            frame.origin.x = visibleFrame.maxX - frame.width - horizontalPadding
        }
        if frame.minX < visibleFrame.minX + horizontalPadding {
            frame.origin.x = visibleFrame.minX + horizontalPadding
        }
        if frame.maxY > visibleFrame.maxY - verticalPadding {
            frame.origin.y = visibleFrame.maxY - frame.height - verticalPadding
        }
        if frame.minY < visibleFrame.minY + verticalPadding {
            frame.origin.y = visibleFrame.minY + verticalPadding
        }

        popoverWindow.setFrame(frame, display: true)
    }

    private func updateStatusTitle(_ label: String) {
        statusItem?.button?.toolTip = "CodexTokenBar: \(label)"
    }

    private func presentFallbackWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "CodexTokenBar"
        window.center()
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: DashboardView(store: store))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        fallbackWindow = window
    }
}

extension AppDelegate: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        removeClickOutsideDismissMonitors()
    }
}
