import AppKit
import SwiftUI

/// Shared floating `NSPanel` base class with lazy SwiftUI content mounting and teardown.
/// When hidden, `rootView` is replaced with an `EmptyView` matching `defaultSize` so
/// SwiftUI views drop `@ObservedObject` subscriptions and local event monitors in the background.
public class FloatingHostingPanel: NSPanel {
    public let defaultSize: NSSize
    private let hostingController: NSHostingController<AnyView>
    public private(set) var isContentMounted: Bool = false

    public init(contentSize: NSSize, styleMask: NSWindow.StyleMask) {
        self.defaultSize = contentSize
        self.hostingController = NSHostingController(
            rootView: AnyView(EmptyView().frame(width: contentSize.width, height: contentSize.height))
        )
        super.init(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        contentViewController = hostingController
    }

    public func mountContentIfNeeded(_ makeContent: () -> AnyView) {
        if !isContentMounted {
            hostingController.rootView = makeContent()
            isContentMounted = true
        }
    }

    public func replaceMountedContent(_ makeContent: () -> AnyView) {
        hostingController.rootView = makeContent()
        isContentMounted = true
    }

    public func layoutHostedViewIfNeeded() {
        hostingController.view.layoutSubtreeIfNeeded()
    }

    public func hidePanel() {
        orderOut(nil)
        if isContentMounted {
            hostingController.rootView = AnyView(
                EmptyView().frame(width: defaultSize.width, height: defaultSize.height)
            )
            isContentMounted = false
        }
    }
}
