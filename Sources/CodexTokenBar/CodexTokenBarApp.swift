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
    private weak var lastAnchorButton: NSStatusBarButton?
    private var cancellables: Set<AnyCancellable> = []
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let contentView = CompactPopoverView(
            store: store,
            onOpenDashboard: { [weak self] in
                self?.openMainWindow()
                self?.popover.performClose(nil)
            }
        )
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
    }

    @objc
    private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else {
            return
        }

        if popover.isShown {
            popover.performClose(sender)
        } else {
            lastAnchorButton = button
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            alignPopoverToStatusButton(button)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.alignPopoverToStatusButton(button)
            }
            installClickOutsideDismissMonitors()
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

    private func alignPopoverToStatusButton(_ anchorButton: NSStatusBarButton) {
        guard let popoverWindow = popover.contentViewController?.view.window else {
            return
        }

        guard let buttonWindow = anchorButton.window else {
            return
        }

        let anchorRectInWindow = anchorButton.convert(anchorButton.bounds, to: nil)
        let anchorRectOnScreen = buttonWindow.convertToScreen(anchorRectInWindow)

        let screen = popoverWindow.screen ?? buttonWindow.screen ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else {
            return
        }

        var frame = popoverWindow.frame
        let horizontalPadding: CGFloat = 10
        let topAttachmentOffset: CGFloat = 1

        frame.origin.y = anchorRectOnScreen.minY - frame.height + topAttachmentOffset

        if frame.maxX > visibleFrame.maxX - horizontalPadding {
            frame.origin.x = visibleFrame.maxX - frame.width - horizontalPadding
        }
        if frame.minX < visibleFrame.minX + horizontalPadding {
            frame.origin.x = visibleFrame.minX + horizontalPadding
        }
        if frame.minY < visibleFrame.minY + 6 {
            frame.origin.y = visibleFrame.minY + 6
        }

        popoverWindow.setFrame(frame, display: true)
    }

    private func updateStatusTitle(_ label: String) {
        statusItem?.button?.toolTip = "CodexTokenBar: \(label)"
    }

    private func openMainWindow() {
        if let existing = fallbackWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 840),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "CodexTokenBar"
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentViewController = NSHostingController(rootView: DashboardView(store: store))

        if let visibleFrame = NSScreen.main?.visibleFrame {
            window.setFrame(visibleFrame, display: true)
        } else {
            window.center()
        }

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            window.toggleFullScreen(nil)
        }
        fallbackWindow = window
    }
}

extension AppDelegate: NSPopoverDelegate {
    func popoverDidShow(_ notification: Notification) {
        if let button = lastAnchorButton {
            alignPopoverToStatusButton(button)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        removeClickOutsideDismissMonitors()
        lastAnchorButton = nil
    }
}
