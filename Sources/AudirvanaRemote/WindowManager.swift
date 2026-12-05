import AppKit
import SwiftUI

/// Owns the detached remote window's lifecycle. Built with AppKit directly rather than
/// SwiftUI's `openWindow`, which does not reliably fire from inside a MenuBarExtra popover.
final class WindowManager {
    static let shared = WindowManager()

    private var window: NSWindow?
    let layoutState = DetachedWindowLayoutState()

    private static let contentWidth: CGFloat = 272
    private static let maxContentWidth: CGFloat = 600
    /// Album art edge at the base width; it (and the window's height steps) grow in proportion
    /// to the width.
    private static let baseArtSize: CGFloat = 180

    /// Extra height the full layout needs at `width` because the album art is larger there.
    fileprivate func artDelta(forWidth width: CGFloat) -> CGFloat {
        Self.baseArtSize * (width / Self.contentWidth - 1)
    }

    private var currentArtDelta: CGFloat {
        guard let window else { return 0 }
        return artDelta(forWidth: window.frame.width)
    }

    var isDetachedWindowOpen: Bool { window != nil }

    func showDetachedWindow(controller: AudirvanaController) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // The layout state outlives the window, so reset it: a new window opens at the base width.
        layoutState.scale = 1
        layoutState.apply(height: DetachedWindowLayoutState.fullHeight)

        let hosting = NSHostingController(
            rootView: RemoteView(
                controller: controller,
                showsDetachButton: false,
                layoutState: layoutState,
                isResizeDriven: true
            )
        )
        // Auto-tracking would otherwise snap the window back to fit its content on every
        // frame, fighting any attempt to drag it smaller. We resize it explicitly instead.
        hosting.sizingOptions = []

        let newWindow = NSWindow(contentViewController: hosting)
        newWindow.title = "Audirvana Remote"
        newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        newWindow.isReleasedWhenClosed = false
        newWindow.level = .floating
        newWindow.collectionBehavior.insert(.fullScreenAuxiliary)
        // Lock width so only vertical dragging is possible. The max height allows extra
        // room beyond the "full" detent for the Album Tracks disclosure's expanded list,
        // which is resized into explicitly (see resizeForExpandedTracks) rather than being
        // one of the drag-snapped detents.
        newWindow.contentMinSize = NSSize(width: Self.contentWidth, height: DetachedWindowLayoutState.miniHeight)
        newWindow.contentMaxSize = NSSize(
            width: Self.maxContentWidth,
            height: DetachedWindowLayoutState.tracksExpandedHeight + artDelta(forWidth: Self.maxContentWidth)
        )
        newWindow.setContentSize(NSSize(width: Self.contentWidth, height: DetachedWindowLayoutState.fullHeight))
        newWindow.center()
        newWindow.delegate = WindowObserver.shared

        window = newWindow
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        AudirvanaController.updateRemoteVisibility()
    }

    func closeDetachedWindow() {
        window?.close()
    }

    func resizeDetachedWindow(toMinified minified: Bool) {
        let unscaled = minified ? DetachedWindowLayoutState.miniHeight : DetachedWindowLayoutState.fullHeight
        setContentHeight(minified ? unscaled : unscaled + currentArtDelta)
        layoutState.apply(height: unscaled)
    }

    /// Grows/shrinks the window to fit the Album Tracks disclosure's expanded list, independent
    /// of the drag-snapped detents (only meaningful while at the "full" detent).
    func resizeForExpandedTracks(_ expanded: Bool) {
        let target = expanded ? DetachedWindowLayoutState.tracksExpandedHeight : DetachedWindowLayoutState.fullHeight
        setContentHeight(target + currentArtDelta)
    }

    fileprivate func windowDidClose() {
        window = nil
        AudirvanaController.updateRemoteVisibility()
    }

    /// Snaps a live-drag's proposed height to the nearest discrete section detent.
    fileprivate func snappedContentHeight(forProposed proposed: CGFloat, atWidth width: CGFloat) -> CGFloat {
        let delta = artDelta(forWidth: width)
        let scaled = DetachedWindowLayoutState.detents.map {
            $0 == DetachedWindowLayoutState.miniHeight ? $0 : $0 + delta
        }
        return scaled.min(by: { abs($0 - proposed) < abs($1 - proposed) })
            ?? DetachedWindowLayoutState.fullHeight + delta
    }

    /// The size a live drag should settle on. A width-only drag keeps the current section layout
    /// and just grows/shrinks it with the album art; a drag that changes height snaps to the
    /// (width-scaled) detents.
    fileprivate func targetFrameSize(for window: NSWindow, proposed: NSSize) -> NSSize {
        let chrome = chromeHeight(for: window)
        if abs(proposed.height - window.frame.height) < 0.5 {
            guard !layoutState.isMinified else { return NSSize(width: proposed.width, height: window.frame.height) }
            let delta = artDelta(forWidth: proposed.width) - artDelta(forWidth: window.frame.width)
            return NSSize(width: proposed.width, height: window.frame.height + delta)
        }
        let snapped = snappedContentHeight(forProposed: proposed.height - chrome, atWidth: proposed.width)
        return NSSize(width: proposed.width, height: snapped + chrome)
    }

    fileprivate func chromeHeight(for window: NSWindow) -> CGFloat {
        window.frame.height - window.contentLayoutRect.height
    }

    fileprivate func didSettle(in window: NSWindow) {
        layoutState.scale = window.frame.width / Self.contentWidth
        let height = window.contentLayoutRect.height
        // Section thresholds are defined at the base width, so take the art growth back out
        // (the compact layout has no large art, but it's far below every threshold anyway).
        layoutState.apply(height: height - artDelta(forWidth: window.frame.width))
    }

    private func setContentHeight(_ target: CGFloat) {
        guard let window else { return }
        let currentFrame = window.frame
        let chrome = chromeHeight(for: window)
        let newHeight = target + chrome
        let top = currentFrame.maxY
        let newFrame = NSRect(
            x: currentFrame.minX,
            y: top - newHeight,
            width: currentFrame.width,
            height: newHeight
        )
        window.setFrame(newFrame, display: true, animate: true)
    }
}

private final class WindowObserver: NSObject, NSWindowDelegate {
    static let shared = WindowObserver()

    func windowWillClose(_ notification: Notification) {
        WindowManager.shared.windowDidClose()
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        WindowManager.shared.targetFrameSize(for: sender, proposed: frameSize)
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        WindowManager.shared.didSettle(in: window)
    }
}
