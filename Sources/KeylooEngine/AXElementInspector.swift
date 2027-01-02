import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import KeylooCore

public struct AXInspectResult {
    public var app: AppReference?
    public var pid: pid_t?
    public var windowFrame: CGRect?
    public var windowTitle: String?
    public var elementTarget: AXElementTarget?
    public var menuPath: [String]?
    public var menuBarItemTitle: String?
    public var dockItemName: String?
    public var dockTargetBundleID: String?

    public init(
        app: AppReference? = nil,
        pid: pid_t? = nil,
        windowFrame: CGRect? = nil,
        windowTitle: String? = nil,
        elementTarget: AXElementTarget? = nil,
        menuPath: [String]? = nil,
        menuBarItemTitle: String? = nil,
        dockItemName: String? = nil,
        dockTargetBundleID: String? = nil
    ) {
        self.app = app
        self.pid = pid
        self.windowFrame = windowFrame
        self.windowTitle = windowTitle
        self.elementTarget = elementTarget
        self.menuPath = menuPath
        self.menuBarItemTitle = menuBarItemTitle
        self.dockItemName = dockItemName
        self.dockTargetBundleID = dockTargetBundleID
    }
}

protocol AXAttributeProvider {
    associatedtype Element

    func isSameElement(_ lhs: Element, _ rhs: Element) -> Bool
    func copyAttribute(_ element: Element, _ attribute: String) -> AnyObject?
    /// Attempts to fetch `attributes` in a single batched Accessibility IPC call.
    /// Returns `nil` when the target element/app rejects batching so callers fall back to `copyAttribute`.
    func copyMultipleAttributes(_ element: Element, _ attributes: [String]) -> [String: AnyObject]?
    func copyElement(_ element: Element, _ attribute: String) -> Element?
    func copyElementArray(_ element: Element, _ attribute: String) -> [Element]?
    func castElement(_ value: AnyObject) -> Element?
    func castElementArray(_ value: AnyObject) -> [Element]?
}

extension AXAttributeProvider {
    func castElement(_ value: AnyObject) -> Element? {
        value as? Element
    }

    func castElementArray(_ value: AnyObject) -> [Element]? {
        value as? [Element]
    }
}

struct SystemAXAttributeProvider: AXAttributeProvider, Sendable {
    typealias Element = AXUIElement

    func isSameElement(_ lhs: AXUIElement, _ rhs: AXUIElement) -> Bool {
        CFEqual(lhs, rhs)
    }

    func copyAttribute(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    func copyMultipleAttributes(_ element: AXUIElement, _ attributes: [String]) -> [String: AnyObject]? {
        guard !attributes.isEmpty else { return [:] }
        var cfValues: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(
            element,
            attributes as CFArray,
            AXCopyMultipleAttributeOptions(rawValue: 0),
            &cfValues
        )
        guard error == .success, let values = cfValues else {
            return nil
        }

        let nsValues = values as NSArray
        guard nsValues.count == attributes.count else {
            return nil
        }

        var result: [String: AnyObject] = [:]
        result.reserveCapacity(attributes.count)
        for (index, attribute) in attributes.enumerated() {
            let rawValue = nsValues[index] as AnyObject
            if rawValue is NSNull {
                continue
            }
            if CFGetTypeID(rawValue as CFTypeRef) == AXValueGetTypeID() {
                let axValue = unsafeBitCast(rawValue, to: AXValue.self)
                if AXValueGetType(axValue) == .axError {
                    continue
                }
            }
            result[attribute] = rawValue
        }
        return result
    }

    func copyElement(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copyAttribute(element, attribute) else { return nil }
        return castElement(value)
    }

    func copyElementArray(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
        guard let value = copyAttribute(element, attribute) else { return nil }
        return castElementArray(value)
    }

    func castElement(_ value: AnyObject) -> AXUIElement? {
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    func castElementArray(_ value: AnyObject) -> [AXUIElement]? {
        value as? [AXUIElement]
    }
}

final class SiblingLabelCache {
    private var labelsByParent: [Int: [Int: String?]] = [:]

    func label(
        forSiblingAt siblingIndex: Int,
        parentID: Int?,
        fetch: () -> String?
    ) -> String? {
        guard let parentID else {
            return fetch()
        }
        if let parentLabels = labelsByParent[parentID],
            let cached = parentLabels[siblingIndex]
        {
            return cached
        }
        let resolved = fetch()
        labelsByParent[parentID, default: [:]][siblingIndex] = resolved
        return resolved
    }
}

public enum AXElementInspector {
    static let maxNeighborCount = 6

    static let sensitiveValueRoles: Set<String> = [
        "AXSecureTextField",
        "AXTextField",
        "AXTextArea",
        "AXComboBox",
        "AXSearchField"
    ]

    static let sensitiveValueSubroles: Set<String> = [
        "AXSecureTextField",
        "AXSearchField"
    ]

    static func isSensitiveValueElement(role: String?, subrole: String? = nil) -> Bool {
        if let role, sensitiveValueRoles.contains(role) {
            return true
        }
        if let subrole, sensitiveValueSubroles.contains(subrole) {
            return true
        }
        return false
    }

    private static let systemWide = AXUIElementCreateSystemWide()
    private static let systemProvider = SystemAXAttributeProvider()

    public static func inspectElement(at screenPoint: CGPoint) -> AXInspectResult {
        guard AXIsProcessTrusted() else {
            return AXInspectResult(
                app: frontmostAppReference(), pid: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        }

        var hitElement: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(systemWide, Float(screenPoint.x), Float(screenPoint.y), &hitElement)

        guard err == .success, let element = hitElement else {
            let front = NSWorkspace.shared.frontmostApplication
            return AXInspectResult(
                app: front.map(appReference(from:)),
                pid: front?.processIdentifier,
                windowFrame: front.flatMap { frontWindowFrame(pid: $0.processIdentifier) }
            )
        }

        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        let runningApp = NSRunningApplication(processIdentifier: pid)
        let appRef = runningApp.map(appReference(from:))

        let role = copyString(element, kAXRoleAttribute) ?? ""
        let title = copyString(element, kAXTitleAttribute)

        // Dock item detection
        if runningApp?.bundleIdentifier == "com.apple.dock" && role == "AXDockItem" {
            let dockName = title ?? copyString(element, kAXDescriptionAttribute) ?? "Dock Item"
            var targetBundleID: String?
            if let urlValue = copyAttribute(element, kAXURLAttribute) as? URL {
                targetBundleID = Bundle(url: urlValue)?.bundleIdentifier
            }
            return AXInspectResult(
                app: appRef,
                pid: pid,
                dockItemName: dockName,
                dockTargetBundleID: targetBundleID
            )
        }

        // Menu item / menu bar item detection
        if role == "AXMenuItem" {
            let path = buildMenuPath(from: element)
            if !path.isEmpty {
                return AXInspectResult(
                    app: appRef,
                    pid: pid,
                    menuPath: path
                )
            }
        }

        if role == "AXMenuBarItem" {
            let barTitle = title ?? copyString(element, kAXDescriptionAttribute) ?? "Menu"
            return AXInspectResult(
                app: appRef,
                pid: pid,
                menuBarItemTitle: barTitle
            )
        }

        let windowElement = copyElement(element, kAXWindowAttribute) ?? (pid > 0 ? frontWindowElement(pid: pid) : nil)
        let winFrame = windowElement.flatMap { frame(of: $0) }
        let winTitle = windowElement.flatMap { copyString($0, kAXTitleAttribute) }

        let target = buildTarget(
            from: element,
            windowTitle: winTitle,
            knownRole: role,
            includeValuePreview: true,
            provider: systemProvider
        )
        return AXInspectResult(
            app: appRef,
            pid: pid,
            windowFrame: winFrame,
            windowTitle: winTitle,
            elementTarget: target
        )
    }

    public static func frontmostAppReference() -> AppReference? {
        NSWorkspace.shared.frontmostApplication.map(appReference(from:))
    }

    public static func appReference(from app: NSRunningApplication) -> AppReference {
        AppReference(
            bundleID: app.bundleIdentifier ?? app.localizedName ?? "unknown",
            name: app.localizedName ?? app.bundleIdentifier ?? "App"
        )
    }

    public static func frontWindowElement(pid: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let axApp = AXUIElementCreateApplication(pid)
        return copyElement(axApp, kAXFocusedWindowAttribute) ?? copyElement(axApp, kAXMainWindowAttribute)
    }

    public static func frontWindowFrame(pid: pid_t) -> CGRect? {
        frontWindowElement(pid: pid).flatMap { frame(of: $0) }
    }

    public static func frontWindowTitle(pid: pid_t) -> String? {
        guard AXIsProcessTrusted(), let window = frontWindowElement(pid: pid) else { return nil }
        guard let title = copyString(window, kAXTitleAttribute),
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }
        return title
    }

    public static func windows(pid: pid_t) -> [AXUIElement] {
        guard AXIsProcessTrusted() else { return [] }
        let axApp = AXUIElementCreateApplication(pid)
        return windows(for: axApp, provider: systemProvider)
    }

    static func windows<Provider: AXAttributeProvider>(
        for appElement: Provider.Element,
        provider: Provider
    ) -> [Provider.Element] {
        var result = provider.copyElementArray(appElement, kAXWindowsAttribute) ?? []
        if let focused = provider.copyElement(appElement, kAXFocusedWindowAttribute),
            !result.contains(where: { provider.isSameElement($0, focused) })
        {
            result.insert(focused, at: 0)
        }
        if let main = provider.copyElement(appElement, kAXMainWindowAttribute),
            !result.contains(where: { provider.isSameElement($0, main) })
        {
            result.append(main)
        }
        return result
    }

    static func matchWindowIndex(
        forTitle query: String,
        in titles: [String?]
    ) -> Int? {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return nil }

        // Pass 1: exact case-insensitive match has priority.
        for (index, rawTitle) in titles.enumerated() {
            guard let title = rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                !title.isEmpty
            else { continue }
            if title.localizedCaseInsensitiveCompare(trimmedQuery) == .orderedSame {
                return index
            }
        }

        // Pass 2: case-insensitive substring match.
        for (index, rawTitle) in titles.enumerated() {
            guard let title = rawTitle, !title.isEmpty else { continue }
            if title.localizedCaseInsensitiveContains(trimmedQuery) {
                return index
            }
        }

        return nil
    }

    static func findWindow<Provider: AXAttributeProvider>(
        matchingTitle title: String,
        in appElement: Provider.Element,
        provider: Provider
    ) -> Provider.Element? {
        let candidates = windows(for: appElement, provider: provider)
        guard !candidates.isEmpty else { return nil }
        let titles = candidates.map { window in
            provider.copyAttribute(window, kAXTitleAttribute) as? String
        }
        guard let matchedIndex = matchWindowIndex(forTitle: title, in: titles) else {
            return nil
        }
        return candidates[matchedIndex]
    }

    public static func findWindow(pid: pid_t, matchingTitle title: String) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let axApp = AXUIElementCreateApplication(pid)
        return findWindow(matchingTitle: title, in: axApp, provider: systemProvider)
    }

    @discardableResult
    public static func raiseWindow(_ window: AXUIElement) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let mainStatus = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        let raiseStatus = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        return raiseStatus == .success || mainStatus == .success
    }

    @discardableResult
    public static func focusWindow(pid: pid_t, matchingTitle title: String) -> Bool {
        guard let window = findWindow(pid: pid, matchingTitle: title) else { return false }
        return raiseWindow(window)
    }

    public static func windowFrame(pid: pid_t, matchingTitle title: String?) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let window = findWindow(pid: pid, matchingTitle: title) else { return nil }
            return frame(of: window)
        }
        return frontWindowFrame(pid: pid)
    }

    public static func resizeFrontWindow(pid: pid_t, to size: CGSize) {
        guard let window = frontWindowElement(pid: pid) else { return }
        var mutableSize = size
        if let value = AXValueCreate(.cgSize, &mutableSize) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
    }

    @discardableResult
    public static func setWindowFrame(_ window: AXUIElement, to rect: CGRect) -> Bool {
        guard AXIsProcessTrusted(),
            rect.origin.x.isFinite,
            rect.origin.y.isFinite,
            rect.size.width.isFinite,
            rect.size.height.isFinite,
            rect.size.width > 0,
            rect.size.height > 0
        else {
            return false
        }

        var position = rect.origin
        var size = rect.size
        var didSetPosition = false
        var didSetSize = false

        if let posValue = AXValueCreate(.cgPoint, &position) {
            let status = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
            didSetPosition = status == .success
        }
        if let sizeValue = AXValueCreate(.cgSize, &size) {
            let status = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
            didSetSize = status == .success
        }
        // Re-apply position after resize in case the window manager clamped origin during sizing.
        if let posValue = AXValueCreate(.cgPoint, &position) {
            let status = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
            didSetPosition = didSetPosition || status == .success
        }
        return didSetPosition || didSetSize
    }

    @discardableResult
    public static func setWindowFrame(pid: pid_t, matchingTitle title: String?, to rect: CGRect) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let targetWindow: AXUIElement?
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            targetWindow = findWindow(pid: pid, matchingTitle: title)
            if let targetWindow {
                _ = raiseWindow(targetWindow)
            }
        } else {
            targetWindow = frontWindowElement(pid: pid)
        }
        guard let window = targetWindow else { return false }
        return setWindowFrame(window, to: rect)
    }

    /// Converts an AppKit (bottom-left origin) rectangle to Accessibility (top-left origin) coordinates.
    static func axRect(fromAppKitRect rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Resolves the Accessibility-coordinate visible frame for the display containing `windowFrame`.
    static func visibleFrame(
        forWindowFrame windowFrame: CGRect?,
        screens: [(frame: CGRect, visibleFrame: CGRect)]
    ) -> CGRect {
        guard !screens.isEmpty else {
            return CGRect(x: 0, y: 25, width: 1_440, height: 875)
        }

        let primaryScreen =
            screens.first(where: { $0.frame.origin == .zero })
            ?? screens[0]
        let primaryHeight = primaryScreen.frame.maxY

        let axScreens = screens.map { screen in
            (
                frame: axRect(fromAppKitRect: screen.frame, primaryScreenHeight: primaryHeight),
                visibleFrame: axRect(fromAppKitRect: screen.visibleFrame, primaryScreenHeight: primaryHeight)
            )
        }

        guard let windowFrame,
            windowFrame.origin.x.isFinite,
            windowFrame.origin.y.isFinite,
            windowFrame.size.width.isFinite,
            windowFrame.size.height.isFinite
        else {
            return axScreens[0].visibleFrame
        }

        var bestVisibleFrame: CGRect?
        var bestIntersectionArea: CGFloat = 0
        for screen in axScreens {
            let intersection = screen.frame.intersection(windowFrame)
            if !intersection.isNull && !intersection.isEmpty {
                let area = intersection.width * intersection.height
                if area > bestIntersectionArea {
                    bestIntersectionArea = area
                    bestVisibleFrame = screen.visibleFrame
                }
            }
        }
        if let bestVisibleFrame {
            return bestVisibleFrame
        }

        let windowCenter = CGPoint(x: windowFrame.midX, y: windowFrame.midY)
        if let containing = axScreens.first(where: { $0.frame.contains(windowCenter) }) {
            return containing.visibleFrame
        }

        var closestVisibleFrame = axScreens[0].visibleFrame
        var closestDistanceSquared = CGFloat.greatestFiniteMagnitude
        for screen in axScreens {
            let dx = screen.frame.midX - windowCenter.x
            let dy = screen.frame.midY - windowCenter.y
            let distanceSquared = dx * dx + dy * dy
            if distanceSquared < closestDistanceSquared {
                closestDistanceSquared = distanceSquared
                closestVisibleFrame = screen.visibleFrame
            }
        }
        return closestVisibleFrame
    }

    public static func visibleFrame(forWindowFrame windowFrame: CGRect?) -> CGRect {
        let screens = NSScreen.screens.map { (frame: $0.frame, visibleFrame: $0.visibleFrame) }
        return visibleFrame(forWindowFrame: windowFrame, screens: screens)
    }

    public static func centerPoint(of element: AXUIElement) -> CGPoint? {
        guard let rect = frame(of: element) else { return nil }
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    @discardableResult
    public static func performPress(on element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    /// Bounded DFS element search matching `AXElementTarget` attributes.
    public static func findElement(
        matching target: AXElementTarget,
        in pid: pid_t,
        maxDepth: Int = 16,
        maxNodes: Int = 1200,
        shouldAbort: () -> Bool = { false }
    ) -> AXUIElement? {
        guard AXIsProcessTrusted(), !shouldAbort() else { return nil }
        let axApp = AXUIElementCreateApplication(pid)
        let root = copyElement(axApp, kAXFocusedWindowAttribute) ?? copyElement(axApp, kAXMainWindowAttribute) ?? axApp

        return findElement(
            matching: target,
            in: root,
            maxDepth: maxDepth,
            maxNodes: maxNodes,
            shouldAbort: shouldAbort,
            provider: systemProvider
        )
    }

    static func findElement<Provider: AXAttributeProvider>(
        matching target: AXElementTarget,
        in root: Provider.Element,
        maxDepth: Int = 16,
        maxNodes: Int = 1200,
        shouldAbort: () -> Bool = { false },
        provider: Provider
    ) -> Provider.Element? {
        if shouldAbort() {
            return nil
        }

        var visited = 0
        var bestElement: Provider.Element?
        var bestScore = 0
        let winTitle = provider.copyAttribute(root, kAXTitleAttribute) as? String
        let needsNeighbors = !target.neighborTitles.isEmpty
        let siblingLabelCache = needsNeighbors ? SiblingLabelCache() : nil
        var nextParentID = 0

        var stack:
            [(
                element: Provider.Element,
                depth: Int,
                ancestors: [String],
                index: Int,
                siblings: [Provider.Element],
                parentID: Int?
            )] = [
                (root, 0, [], 0, [], nil)
            ]

        while let current = stack.popLast(), visited < maxNodes {
            if shouldAbort() {
                return nil
            }
            visited += 1

            let role: String
            let batchedChildren: [Provider.Element]?
            let usedBatchedChildren: Bool

            if current.depth < maxDepth {
                if let batched = provider.copyMultipleAttributes(
                    current.element,
                    [kAXRoleAttribute, kAXChildrenAttribute]
                ) {
                    role = (batched[kAXRoleAttribute] as? String) ?? ""
                    batchedChildren = batched[kAXChildrenAttribute] as? [Provider.Element]
                    usedBatchedChildren = true
                } else {
                    role = (provider.copyAttribute(current.element, kAXRoleAttribute) as? String) ?? ""
                    batchedChildren = nil
                    usedBatchedChildren = false
                }
            } else {
                role = (provider.copyAttribute(current.element, kAXRoleAttribute) as? String) ?? ""
                batchedChildren = nil
                usedBatchedChildren = false
            }

            if role == target.role {
                let candidate = buildTarget(
                    from: current.element,
                    windowTitle: winTitle,
                    knownRole: role,
                    includeValuePreview: false,
                    includeNeighbors: needsNeighbors,
                    knownAncestors: current.ancestors,
                    knownIndex: current.index,
                    knownSiblings: current.siblings,
                    parentID: current.parentID,
                    siblingLabelCache: siblingLabelCache,
                    provider: provider
                )
                let score = target.matchScore(against: candidate)
                if score > bestScore {
                    bestScore = score
                    bestElement = current.element
                    if score >= 140 {
                        return current.element
                    }
                }
            }

            guard current.depth < maxDepth else { continue }
            let children: [Provider.Element]?
            if usedBatchedChildren {
                children = batchedChildren
            } else {
                children = provider.copyElementArray(current.element, kAXChildrenAttribute)
            }
            guard let children, !children.isEmpty else { continue }
            var nextAncestors = current.ancestors
            if !role.isEmpty { nextAncestors.append(role) }
            nextParentID += 1
            let currentParentID = nextParentID

            for (idx, child) in children.enumerated().reversed() {
                stack.append((child, current.depth + 1, nextAncestors, idx, children, currentParentID))
            }
        }

        return bestScore >= 40 ? bestElement : nil
    }

    /// Traverses the app's AX menu bar along `menuPath` (e.g. `["File", "Save As..."]`) and presses it.
    public static func clickMenuItem(path: [String], in pid: pid_t) -> Bool {
        guard AXIsProcessTrusted(), let firstTitle = path.first else { return false }
        let axApp = AXUIElementCreateApplication(pid)
        guard let menuBar = copyElement(axApp, kAXMenuBarAttribute),
            let topItems = copyElementArray(menuBar, kAXChildrenAttribute)
        else {
            return false
        }

        guard let topMatch = findMenuChild(named: firstTitle, in: topItems) else {
            return false
        }

        var currentItem = topMatch
        for segment in path.dropFirst() {
            guard let menus = copyElementArray(currentItem, kAXChildrenAttribute),
                let submenu = menus.first(where: { copyString($0, kAXRoleAttribute) == "AXMenu" }),
                let subItems = copyElementArray(submenu, kAXChildrenAttribute),
                let next = findMenuChild(named: segment, in: subItems)
            else {
                return false
            }
            currentItem = next
        }

        return performPress(on: currentItem)
    }

    /// Clicks a top-level status bar item by title inside a target app (or SystemUIServer).
    public static func clickMenuBarStatusItem(title: String, in pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let axApp = AXUIElementCreateApplication(pid)
        let extrasBar = copyElement(axApp, "AXExtrasMenuBar") ?? copyElement(axApp, kAXMenuBarAttribute)
        guard let bar = extrasBar, let items = copyElementArray(bar, kAXChildrenAttribute) else {
            return false
        }
        guard let match = findMenuChild(named: title, in: items) else { return false }
        return performPress(on: match)
    }

    /// Clicks a Dock icon by name.
    public static func clickDockItem(named name: String) -> Bool {
        guard AXIsProcessTrusted(),
            let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else {
            return false
        }
        let axDock = AXUIElementCreateApplication(dockApp.processIdentifier)
        guard let lists = copyElementArray(axDock, kAXChildrenAttribute) else { return false }
        for list in lists {
            guard let items = copyElementArray(list, kAXChildrenAttribute) else { continue }
            if let match = findMenuChild(named: name, in: items) {
                return performPress(on: match)
            }
        }
        return false
    }

    // MARK: - Private Helpers

    static func findMenuChild<Provider: AXAttributeProvider>(
        named title: String,
        in items: [Provider.Element],
        provider: Provider
    ) -> Provider.Element? {
        items.first { item in
            let itemTitle = fetchElementLabel(item, provider: provider) ?? ""
            return itemTitle.localizedCaseInsensitiveCompare(title) == .orderedSame
        }
    }

    private static func findMenuChild(named title: String, in items: [AXUIElement]) -> AXUIElement? {
        findMenuChild(named: title, in: items, provider: systemProvider)
    }

    static func buildMenuPath<Provider: AXAttributeProvider>(
        from leaf: Provider.Element,
        provider: Provider
    ) -> [String] {
        var path: [String] = []
        var current: Provider.Element? = leaf
        var hops = 0
        while let el = current, hops < 12 {
            hops += 1
            let role: String
            let title: String?
            let nextParent: Provider.Element?

            if let batched = provider.copyMultipleAttributes(
                el,
                [kAXRoleAttribute, kAXTitleAttribute, kAXParentAttribute]
            ) {
                role = stringValue(for: kAXRoleAttribute, in: batched) ?? ""
                title = stringValue(for: kAXTitleAttribute, in: batched)
                nextParent = elementValue(for: kAXParentAttribute, in: batched, provider: provider)
            } else {
                role = (provider.copyAttribute(el, kAXRoleAttribute) as? String) ?? ""
                title =
                    (role == "AXMenuItem" || role == "AXMenuBarItem")
                    ? (provider.copyAttribute(el, kAXTitleAttribute) as? String)
                    : nil
                nextParent =
                    (role == "AXMenuBar" || role == "AXApplication")
                    ? nil
                    : provider.copyElement(el, kAXParentAttribute)
            }

            if role == "AXMenuItem" || role == "AXMenuBarItem",
                let title,
                !title.isEmpty
            {
                path.insert(title, at: 0)
            }
            if role == "AXMenuBar" || role == "AXApplication" {
                break
            }
            current = nextParent
        }
        return path
    }

    private static func buildMenuPath(from leaf: AXUIElement) -> [String] {
        buildMenuPath(from: leaf, provider: systemProvider)
    }

    static func fetchAttributes<Provider: AXAttributeProvider>(
        _ attributes: [String],
        from element: Provider.Element,
        provider: Provider
    ) -> [String: AnyObject] {
        guard !attributes.isEmpty else { return [:] }
        if let batched = provider.copyMultipleAttributes(element, attributes) {
            return batched
        }

        var fallback: [String: AnyObject] = [:]
        fallback.reserveCapacity(attributes.count)
        for attribute in attributes {
            if let value = provider.copyAttribute(element, attribute) {
                fallback[attribute] = value
            }
        }
        return fallback
    }

    static func stringValue(
        for attribute: String,
        in attributes: [String: AnyObject]
    ) -> String? {
        attributes[attribute] as? String
    }

    static func elementValue<Provider: AXAttributeProvider>(
        for attribute: String,
        in attributes: [String: AnyObject],
        provider: Provider
    ) -> Provider.Element? {
        guard let raw = attributes[attribute] else { return nil }
        return provider.castElement(raw)
    }

    static func elementArrayValue<Provider: AXAttributeProvider>(
        for attribute: String,
        in attributes: [String: AnyObject],
        provider: Provider
    ) -> [Provider.Element]? {
        guard let raw = attributes[attribute] else { return nil }
        return provider.castElementArray(raw)
    }

    static func frameValue(from attributes: [String: AnyObject]) -> CGRect? {
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard let posVal = attributes[kAXPositionAttribute],
            CFGetTypeID(posVal as CFTypeRef) == AXValueGetTypeID(),
            let sizeVal = attributes[kAXSizeAttribute],
            CFGetTypeID(sizeVal as CFTypeRef) == AXValueGetTypeID()
        else {
            return nil
        }
        let posAX = unsafeBitCast(posVal, to: AXValue.self)
        let sizeAX = unsafeBitCast(sizeVal, to: AXValue.self)
        guard AXValueGetValue(posAX, .cgPoint, &pos),
            AXValueGetValue(sizeAX, .cgSize, &size)
        else {
            return nil
        }
        return CGRect(origin: pos, size: size)
    }

    static func fetchElementLabel<Provider: AXAttributeProvider>(
        _ element: Provider.Element,
        provider: Provider
    ) -> String? {
        let attributes = fetchAttributes(
            [kAXTitleAttribute, kAXDescriptionAttribute],
            from: element,
            provider: provider
        )
        if let title = attributes[kAXTitleAttribute] as? String {
            return title.isEmpty ? nil : title
        }
        if let desc = attributes[kAXDescriptionAttribute] as? String {
            return desc.isEmpty ? nil : desc
        }
        return nil
    }

    static func collectNeighbors<Provider: AXAttributeProvider>(
        for element: Provider.Element,
        in siblings: [Provider.Element],
        elementIndex: Int?,
        parentID: Int? = nil,
        siblingLabelCache: SiblingLabelCache? = nil,
        maxNeighbors: Int = maxNeighborCount,
        provider: Provider
    ) -> [String] {
        guard maxNeighbors > 0, !siblings.isEmpty else { return [] }
        var neighbors: [String] = []
        neighbors.reserveCapacity(min(maxNeighbors, siblings.count))

        for (siblingIndex, sibling) in siblings.enumerated() {
            if let elementIndex, siblingIndex == elementIndex {
                continue
            }
            if elementIndex == nil, provider.isSameElement(sibling, element) {
                continue
            }

            let label: String?
            if let cache = siblingLabelCache {
                label = cache.label(forSiblingAt: siblingIndex, parentID: parentID) {
                    fetchElementLabel(sibling, provider: provider)
                }
            } else {
                label = fetchElementLabel(sibling, provider: provider)
            }

            if let label, !label.isEmpty {
                neighbors.append(label)
                if neighbors.count == maxNeighbors {
                    break
                }
            }
        }

        return neighbors
    }

    static func buildTarget<Provider: AXAttributeProvider>(
        from element: Provider.Element,
        windowTitle: String?,
        knownRole: String? = nil,
        includeValuePreview: Bool = true,
        includeNeighbors: Bool = true,
        knownAncestors: [String]? = nil,
        knownIndex: Int? = nil,
        knownSiblings: [Provider.Element]? = nil,
        parentID: Int? = nil,
        siblingLabelCache: SiblingLabelCache? = nil,
        provider: Provider
    ) -> AXElementTarget {
        let shouldRequestValuePreview = includeValuePreview && !isSensitiveValueElement(role: knownRole)
        var requestedAttributes: [String] = []
        requestedAttributes.reserveCapacity(6)
        if knownRole == nil {
            requestedAttributes.append(kAXRoleAttribute)
        }
        requestedAttributes.append(kAXSubroleAttribute)
        requestedAttributes.append(kAXTitleAttribute)
        requestedAttributes.append(kAXDescriptionAttribute)
        requestedAttributes.append(kAXIdentifierAttribute)
        if shouldRequestValuePreview {
            requestedAttributes.append(kAXValueAttribute)
        }

        let attributes = fetchAttributes(requestedAttributes, from: element, provider: provider)
        let role = knownRole ?? (attributes[kAXRoleAttribute] as? String) ?? ""
        let subrole = attributes[kAXSubroleAttribute] as? String
        let title = attributes[kAXTitleAttribute] as? String
        let desc = attributes[kAXDescriptionAttribute] as? String
        let identifier = attributes[kAXIdentifierAttribute] as? String
        let valuePreview: String?
        if shouldRequestValuePreview && !isSensitiveValueElement(role: role, subrole: subrole) {
            valuePreview = (attributes[kAXValueAttribute] as? String).map { String($0.prefix(64)) }
        } else {
            valuePreview = nil
        }

        let ancestors: [String]
        var fetchedFirstParent: Provider.Element?
        var didFetchFirstParent = false
        if let knownAncestors = knownAncestors {
            ancestors = knownAncestors
        } else {
            var collected: [String] = []
            let firstParent = provider.copyElement(element, kAXParentAttribute)
            fetchedFirstParent = firstParent
            didFetchFirstParent = true
            var parent = firstParent
            var hops = 0
            while let p = parent, hops < 8 {
                hops += 1
                let pr: String
                let nextParent: Provider.Element?
                if let batched = provider.copyMultipleAttributes(p, [kAXRoleAttribute, kAXParentAttribute]) {
                    pr = stringValue(for: kAXRoleAttribute, in: batched) ?? ""
                    nextParent = elementValue(for: kAXParentAttribute, in: batched, provider: provider)
                } else {
                    pr = (provider.copyAttribute(p, kAXRoleAttribute) as? String) ?? ""
                    nextParent =
                        (pr == "AXWindow" || pr == "AXApplication")
                        ? nil
                        : provider.copyElement(p, kAXParentAttribute)
                }
                if !pr.isEmpty { collected.insert(pr, at: 0) }
                if pr == "AXWindow" || pr == "AXApplication" { break }
                parent = nextParent
            }
            ancestors = collected
        }

        let siblings: [Provider.Element]?
        if let knownSiblings {
            siblings = knownSiblings
        } else if knownIndex == nil || includeNeighbors {
            let parent =
                didFetchFirstParent
                ? fetchedFirstParent
                : provider.copyElement(element, kAXParentAttribute)
            siblings = parent.flatMap { provider.copyElementArray($0, kAXChildrenAttribute) }
        } else {
            siblings = nil
        }

        let indexInParent: Int?
        let neighbors: [String]
        if let siblings {
            let resolved = resolveIndexAndNeighbors(
                for: element,
                in: siblings,
                knownIndex: knownIndex,
                includeNeighbors: includeNeighbors,
                parentID: parentID,
                siblingLabelCache: siblingLabelCache,
                provider: provider
            )
            indexInParent = resolved.indexInParent
            neighbors = resolved.neighbors
        } else {
            indexInParent = knownIndex
            neighbors = []
        }

        return AXElementTarget(
            role: role,
            subrole: subrole,
            title: title,
            elementDescription: desc,
            identifier: identifier,
            valuePreview: valuePreview,
            ancestorRoles: ancestors,
            indexInParent: indexInParent,
            windowTitle: windowTitle,
            neighborTitles: neighbors
        )
    }

    private static func resolveIndexAndNeighbors<Provider: AXAttributeProvider>(
        for element: Provider.Element,
        in siblings: [Provider.Element],
        knownIndex: Int?,
        includeNeighbors: Bool,
        parentID: Int?,
        siblingLabelCache: SiblingLabelCache?,
        provider: Provider
    ) -> (indexInParent: Int?, neighbors: [String]) {
        let indexInParent = knownIndex ?? siblings.firstIndex(where: { provider.isSameElement($0, element) })
        let neighbors =
            includeNeighbors
            ? collectNeighbors(
                for: element,
                in: siblings,
                elementIndex: indexInParent,
                parentID: parentID,
                siblingLabelCache: siblingLabelCache,
                provider: provider
            )
            : []
        return (indexInParent, neighbors)
    }

    static func frame<Provider: AXAttributeProvider>(
        of element: Provider.Element,
        provider: Provider
    ) -> CGRect? {
        let attributes = fetchAttributes(
            [kAXPositionAttribute, kAXSizeAttribute],
            from: element,
            provider: provider
        )
        return frameValue(from: attributes)
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        frame(of: element, provider: systemProvider)
    }

    private static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        systemProvider.copyAttribute(element, attribute)
    }

    private static func copyString(_ element: AXUIElement, _ attribute: String) -> String? {
        copyAttribute(element, attribute) as? String
    }

    private static func copyElement(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        systemProvider.copyElement(element, attribute)
    }

    private static func copyElementArray(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
        systemProvider.copyElementArray(element, attribute)
    }
}
