import AppKit
import SwiftUI

/// A popover-looking panel (arrow + brushed-aluminum body) that takes keyboard focus *without*
/// activating the app, so the user's frontmost window and the menu bar don't flicker.
final class PopoverPanel: NSPanel {
    private static let arrowHeight: CGFloat = 10
    private static let arrowWidth: CGFloat = 22
    private static let cornerRadius: CGFloat = 20

    private let bodyView = BodyView()
    private let hostingView: NSHostingView<AnyView>
    private let sizeBox = SizeBox()
    /// The SwiftUI content's natural size, reported by the content itself (not guessed by AppKit).
    private var contentSize = CGSize(width: 250, height: 200)
    private var anchor = NSPoint.zero
    private var clickMonitor: Any?

    var onClose: (() -> Void)?
    /// Shown on right-click or Control-click anywhere in the panel.
    var optionsMenu: NSMenu?

    private final class SizeBox { var onChange: ((CGSize) -> Void)? }

    init<Content: View>(rootView: Content) {
        let box = sizeBox
        hostingView = NSHostingView(rootView: AnyView(
            rootView
                .fixedSize()
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { box.onChange?($0) }
        ))
        hostingView.sizingOptions = []
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        appearance = NSAppearance(named: .aqua)

        contentView = bodyView

        hostingView.translatesAutoresizingMaskIntoConstraints = true
        bodyView.addSubview(hostingView)

        contentSize = hostingView.fittingSize
        sizeBox.onChange = { [weak self] size in
            guard let self, size.width > 1, size.height > 1, size != self.contentSize else { return }
            self.contentSize = size
            self.layoutAroundAnchor()
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    var isShown: Bool { isVisible }

    /// Shows the panel hanging below `point` (screen coordinates, bottom edge of the menu bar).
    func show(below point: NSPoint) {
        anchor = point
        layoutAroundAnchor()
        alphaValue = 0
        makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; animator().alphaValue = 1 }

        // Close on any click in another app (or the menu bar). Mouse-only global monitors need no permission.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] _ in self?.dismiss()
        }
    }

    func dismiss() {
        guard isVisible else { return }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        orderOut(nil)
        onClose?()
    }

    override func resignKey() {
        super.resignKey()
        // Focus moved elsewhere (e.g. ⌘-Tab). Checked async so transient key changes don't close it.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isKeyWindow else { return }
            self.dismiss()
        }
    }

    override func sendEvent(_ event: NSEvent) {
        // Handled here because the SwiftUI buttons' gestures swallow right-clicks.
        let isMenuClick = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        if isMenuClick, let optionsMenu, let contentView {
            NSMenu.popUpContextMenu(optionsMenu, with: event, for: contentView)
            return
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        // Esc is used as the "Back" remote button, so don't close here.
    }

    private func layoutAroundAnchor() {
        let content = contentSize
        let size = NSSize(width: content.width, height: content.height + Self.arrowHeight)

        let screen = NSScreen.screens.first { $0.frame.contains(anchor) || $0.frame.contains(NSPoint(x: anchor.x, y: anchor.y - 1)) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        var x = anchor.x - size.width / 2
        x = min(max(x, visible.minX + 6), visible.maxX - size.width - 6)
        // The top edge stays pinned under the menu bar; only the height changes with content.
        let frame = NSRect(x: x, y: anchor.y - size.height - 2, width: size.width, height: size.height)
        setFrame(frame, display: true)
        // Resizing can make the content report a new size, which lays everything out again from
        // inside setFrame. Don't overwrite that with the size this call started with.
        guard contentSize == content else { return }

        hostingView.frame = NSRect(x: 0, y: 0, width: content.width, height: content.height)
        let arrowX = min(max(anchor.x - x, Self.cornerRadius + Self.arrowWidth / 2),
                         size.width - Self.cornerRadius - Self.arrowWidth / 2)
        bodyView.arrowX = arrowX
        bodyView.display()
        invalidateShadow()  // the shadow follows the drawn shape
    }

    /// Draws the remote's body, including the arrow pointing at the menu bar.
    private final class BodyView: NSView {
        var arrowX: CGFloat = 0

        override func draw(_ dirtyRect: NSRect) {
            let body = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - arrowHeight)
            let path = NSBezierPath(roundedRect: body, xRadius: cornerRadius, yRadius: cornerRadius)
            let arrow = NSBezierPath()
            let top = bounds.height
            let base = body.maxY
            arrow.move(to: NSPoint(x: arrowX - arrowWidth / 2, y: base))
            arrow.curve(to: NSPoint(x: arrowX, y: top),
                        controlPoint1: NSPoint(x: arrowX - arrowWidth / 4, y: base),
                        controlPoint2: NSPoint(x: arrowX - 3, y: top))
            arrow.curve(to: NSPoint(x: arrowX + arrowWidth / 2, y: base),
                        controlPoint1: NSPoint(x: arrowX + 3, y: top),
                        controlPoint2: NSPoint(x: arrowX + arrowWidth / 4, y: base))
            arrow.close()
            RemoteStyle.bodyTop.setFill()
            arrow.fill()
            NSGradient(starting: RemoteStyle.bodyTop, ending: RemoteStyle.bodyBottom)?.draw(in: path, angle: -90)
        }
    }
}
