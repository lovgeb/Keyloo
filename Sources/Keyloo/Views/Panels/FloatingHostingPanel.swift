import AppKit
import SwiftUI

/// Shared floating `NSPanel` base class with lazy SwiftUI content mounting and teardown.
/// When hidden, `rootView` is replaced with an `EmptyView` matching `defaultSize` so
/// SwiftUI views drop `@ObservedObject` subscriptions and local event monitors in the background.
public class FloatingHostingPanel: NSPanel {
    public let defaultSize: NSSize
    private let hostingController: NSHostingController<AnyView>
    private let makePlaceholderContent: () -> AnyView
    public private(set) var isContentMounted: Bool = false

    public init(
        contentSize: NSSize,
        styleMask: NSWindow.StyleMask,
        sizingOptions: NSHostingSizingOptions = [],
        makePlaceholderContent: (() -> AnyView)? = nil
    ) {
        self.defaultSize = contentSize
        let placeholderBuilder =
            makePlaceholderContent ?? {
                AnyView(EmptyView().frame(width: contentSize.width, height: contentSize.height))
            }
        self.makePlaceholderContent = placeholderBuilder
        let controller = NSHostingController(rootView: placeholderBuilder())
        if !sizingOptions.isEmpty {
            controller.sizingOptions = sizingOptions
        }
        self.hostingController = controller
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

    public var hostedFittingSize: NSSize {
        hostingController.view.layoutSubtreeIfNeeded()
        return hostingController.view.fittingSize
    }

    public func layoutHostedViewIfNeeded(resizeToFittingSize: Bool = false) {
        hostingController.view.layoutSubtreeIfNeeded()
        if resizeToFittingSize {
            let fittingSize = hostingController.view.fittingSize
            if fittingSize.width > 0 && fittingSize.height > 0 {
                setContentSize(fittingSize)
            }
        }
    }

    public func hidePanel() {
        orderOut(nil)
        if isContentMounted {
            hostingController.rootView = makePlaceholderContent()
            isContentMounted = false
        }
    }
}
