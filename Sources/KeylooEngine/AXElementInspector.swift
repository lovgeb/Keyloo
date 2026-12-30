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

public enum AXElementInspector {
    private static let systemWide = AXUIElementCreateSystemWide()

    public static func inspectElement(at screenPoint: CGPoint) -> AXInspectResult {
        guard AXIsProcessTrusted() else {
            return AXInspectResult(app: frontmostAppReference(), pid: NSWorkspace.shared.frontmostApplication?.processIdentifier)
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

        let target = buildTarget(from: element, windowTitle: winTitle)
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

    public static func resizeFrontWindow(pid: pid_t, to size: CGSize) {
        guard let window = frontWindowElement(pid: pid) else { return }
        var mutableSize = size
        if let value = AXValueCreate(.cgSize, &mutableSize) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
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
        maxNodes: Int = 1200
    ) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let axApp = AXUIElementCreateApplication(pid)
        guard let root = copyElement(axApp, kAXFocusedWindowAttribute)
            ?? copyElement(axApp, kAXMainWindowAttribute)
            ?? Optional(axApp) else {
            return nil
        }

        var visited = 0
        var bestElement: AXUIElement?
        var bestScore = 0
        let winTitle = copyString(root, kAXTitleAttribute)

        var stack: [(element: AXUIElement, depth: Int, ancestors: [String], index: Int)] = [
            (root, 0, [], 0)
        ]

        while let current = stack.popLast(), visited < maxNodes {
            visited += 1
            let role = copyString(current.element, kAXRoleAttribute) ?? ""
            if role == target.role {
                let candidate = buildTarget(
                    from: current.element,
                    windowTitle: winTitle,
                    knownAncestors: current.ancestors,
                    knownIndex: current.index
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
            guard let children = copyElementArray(current.element, kAXChildrenAttribute), !children.isEmpty else { continue }
            var nextAncestors = current.ancestors
            if !role.isEmpty { nextAncestors.append(role) }

            for (idx, child) in children.enumerated().reversed() {
                stack.append((child, current.depth + 1, nextAncestors, idx))
            }
        }

        return bestScore >= 40 ? bestElement : nil
    }

    /// Traverses the app's AX menu bar along `menuPath` (e.g. `["File", "Save As..."]`) and presses it.
    public static func clickMenuItem(path: [String], in pid: pid_t) -> Bool {
        guard AXIsProcessTrusted(), let firstTitle = path.first else { return false }
        let axApp = AXUIElementCreateApplication(pid)
        guard let menuBar = copyElement(axApp, kAXMenuBarAttribute),
              let topItems = copyElementArray(menuBar, kAXChildrenAttribute) else {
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
                  let next = findMenuChild(named: segment, in: subItems) else {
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
              let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return false
        }
        let axDock = AXUIElementCreateApplication(dockApp.processIdentifier)
        guard let lists = copyElementArray(axDock, kAXChildrenAttribute) else { return false }
        for list in lists {
            guard let items = copyElementArray(list, kAXChildrenAttribute) else { continue }
            if let match = items.first(where: {
                let title = copyString($0, kAXTitleAttribute) ?? copyString($0, kAXDescriptionAttribute) ?? ""
                return title.localizedCaseInsensitiveCompare(name) == .orderedSame
            }) {
                return performPress(on: match)
            }
        }
        return false
    }

    // MARK: - Private Helpers

    private static func findMenuChild(named title: String, in items: [AXUIElement]) -> AXUIElement? {
        items.first { item in
            let itemTitle = copyString(item, kAXTitleAttribute)
                ?? copyString(item, kAXDescriptionAttribute)
                ?? ""
            return itemTitle.localizedCaseInsensitiveCompare(title) == .orderedSame
        }
    }

    private static func buildMenuPath(from leaf: AXUIElement) -> [String] {
        var path: [String] = []
        var current: AXUIElement? = leaf
        var hops = 0
        while let el = current, hops < 12 {
            hops += 1
            let role = copyString(el, kAXRoleAttribute) ?? ""
            if role == "AXMenuItem" || role == "AXMenuBarItem" {
                if let title = copyString(el, kAXTitleAttribute), !title.isEmpty {
                    path.insert(title, at: 0)
                }
            }
            if role == "AXMenuBar" || role == "AXApplication" {
                break
            }
            current = copyElement(el, kAXParentAttribute)
        }
        return path
    }

    private static func buildTarget(
        from element: AXUIElement,
        windowTitle: String?,
        knownAncestors: [String]? = nil,
        knownIndex: Int? = nil
    ) -> AXElementTarget {
        let role = copyString(element, kAXRoleAttribute) ?? ""
        let subrole = copyString(element, kAXSubroleAttribute)
        let title = copyString(element, kAXTitleAttribute)
        let desc = copyString(element, kAXDescriptionAttribute)
        let identifier = copyString(element, kAXIdentifierAttribute)
        let rawValue = copyAttribute(element, kAXValueAttribute)
        let valuePreview = (rawValue as? String).map { String($0.prefix(64)) }

        let ancestors: [String]
        if let knownAncestors = knownAncestors {
            ancestors = knownAncestors
        } else {
            var collected: [String] = []
            var parent = copyElement(element, kAXParentAttribute)
            var hops = 0
            while let p = parent, hops < 8 {
                hops += 1
                let pr = copyString(p, kAXRoleAttribute) ?? ""
                if !pr.isEmpty { collected.insert(pr, at: 0) }
                if pr == "AXWindow" || pr == "AXApplication" { break }
                parent = copyElement(p, kAXParentAttribute)
            }
            ancestors = collected
        }

        var indexInParent = knownIndex
        var neighbors: [String] = []
        if let parent = copyElement(element, kAXParentAttribute),
           let siblings = copyElementArray(parent, kAXChildrenAttribute) {
            if indexInParent == nil {
                indexInParent = siblings.firstIndex(where: { CFEqual($0, element) })
            }
            for sibling in siblings where !CFEqual(sibling, element) {
                if let st = copyString(sibling, kAXTitleAttribute) ?? copyString(sibling, kAXDescriptionAttribute),
                   !st.isEmpty,
                   neighbors.count < 6 {
                    neighbors.append(st)
                }
            }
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

    private static func frame(of element: AXUIElement) -> CGRect? {
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard let posVal = copyAttribute(element, kAXPositionAttribute),
              CFGetTypeID(posVal as CFTypeRef) == AXValueGetTypeID(),
              AXValueGetValue(posVal as! AXValue, .cgPoint, &pos),
              let sizeVal = copyAttribute(element, kAXSizeAttribute),
              CFGetTypeID(sizeVal as CFTypeRef) == AXValueGetTypeID(),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: pos, size: size)
    }

    private static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func copyString(_ element: AXUIElement, _ attribute: String) -> String? {
        copyAttribute(element, attribute) as? String
    }

    private static func copyElement(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copyAttribute(element, attribute) else { return nil }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func copyElementArray(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
        copyAttribute(element, attribute) as? [AXUIElement]
    }
}
