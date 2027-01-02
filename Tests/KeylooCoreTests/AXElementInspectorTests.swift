import ApplicationServices
import Foundation
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class MockAXNode {
    let id: String
    var attributes: [String: AnyObject]
    weak var parent: MockAXNode?
    var children: [MockAXNode] = []

    init(
        id: String,
        role: String,
        subrole: String? = nil,
        title: String? = nil,
        description: String? = nil,
        identifier: String? = nil,
        value: String? = nil
    ) {
        self.id = id
        var attrs: [String: AnyObject] = [
            kAXRoleAttribute: role as NSString
        ]
        if let subrole {
            attrs[kAXSubroleAttribute] = subrole as NSString
        }
        if let title {
            attrs[kAXTitleAttribute] = title as NSString
        }
        if let description {
            attrs[kAXDescriptionAttribute] = description as NSString
        }
        if let identifier {
            attrs[kAXIdentifierAttribute] = identifier as NSString
        }
        if let value {
            attrs[kAXValueAttribute] = value as NSString
        }
        self.attributes = attrs
    }

    func addChild(_ child: MockAXNode) {
        child.parent = self
        children.append(child)
    }
}

private final class MockAXProvider: AXAttributeProvider {
    typealias Element = MockAXNode

    var supportsBatching: Bool
    private(set) var singleAttributeCalls = 0
    private(set) var multiAttributeCalls = 0
    private(set) var elementCalls = 0
    private(set) var elementArrayCalls = 0
    private(set) var requestedAttributes: [String] = []
    private(set) var requestedAttributesByNodeID: [String: [String]] = [:]

    var totalIPCCalls: Int {
        singleAttributeCalls + multiAttributeCalls + elementCalls + elementArrayCalls
    }

    init(supportsBatching: Bool = true) {
        self.supportsBatching = supportsBatching
    }

    func isSameElement(_ lhs: MockAXNode, _ rhs: MockAXNode) -> Bool {
        lhs === rhs
    }

    func copyAttribute(_ element: MockAXNode, _ attribute: String) -> AnyObject? {
        singleAttributeCalls += 1
        requestedAttributes.append(attribute)
        requestedAttributesByNodeID[element.id, default: []].append(attribute)
        return element.attributes[attribute]
    }

    func copyMultipleAttributes(_ element: MockAXNode, _ attributes: [String]) -> [String: AnyObject]? {
        multiAttributeCalls += 1
        requestedAttributes.append(contentsOf: attributes)
        requestedAttributesByNodeID[element.id, default: []].append(contentsOf: attributes)
        guard supportsBatching else {
            return nil
        }

        var result: [String: AnyObject] = [:]
        result.reserveCapacity(attributes.count)
        for attribute in attributes {
            if attribute == kAXChildrenAttribute {
                if !element.children.isEmpty {
                    result[attribute] = element.children as AnyObject
                }
            } else if attribute == kAXParentAttribute {
                if let parent = element.parent {
                    result[attribute] = parent
                }
            } else if let value = element.attributes[attribute] {
                result[attribute] = value
            }
        }
        return result
    }

    func copyElement(_ element: MockAXNode, _ attribute: String) -> MockAXNode? {
        elementCalls += 1
        requestedAttributes.append(attribute)
        requestedAttributesByNodeID[element.id, default: []].append(attribute)
        if attribute == kAXParentAttribute {
            return element.parent
        }
        return nil
    }

    func copyElementArray(_ element: MockAXNode, _ attribute: String) -> [MockAXNode]? {
        elementArrayCalls += 1
        requestedAttributes.append(attribute)
        requestedAttributesByNodeID[element.id, default: []].append(attribute)
        if attribute == kAXChildrenAttribute {
            return element.children.isEmpty ? nil : element.children
        }
        return nil
    }
}

final class AXElementInspectorTests: XCTestCase {
    func testBatchAttributeFetchAndFallbackProduceIdenticalTargetsAndScores() {
        let window = MockAXNode(id: "window", role: "AXWindow", title: "Settings")
        let toolbar = MockAXNode(id: "toolbar", role: "AXToolbar")
        let sibling1 = MockAXNode(id: "sib-1", role: "AXButton", title: "Back")
        let targetNode = MockAXNode(
            id: "target",
            role: "AXButton",
            subrole: "AXToggle",
            title: "Save",
            description: "Save changes",
            identifier: "save-btn",
            value: String(repeating: "x", count: 80)
        )
        let sibling2 = MockAXNode(id: "sib-2", role: "AXButton", description: "Cancel")

        window.addChild(toolbar)
        toolbar.addChild(sibling1)
        toolbar.addChild(targetNode)
        toolbar.addChild(sibling2)

        let batchedProvider = MockAXProvider(supportsBatching: true)
        let batchedTarget = AXElementInspector.buildTarget(
            from: targetNode,
            windowTitle: "Settings",
            knownRole: "AXButton",
            includeValuePreview: true,
            provider: batchedProvider
        )

        let fallbackProvider = MockAXProvider(supportsBatching: false)
        let fallbackTarget = AXElementInspector.buildTarget(
            from: targetNode,
            windowTitle: "Settings",
            knownRole: "AXButton",
            includeValuePreview: true,
            provider: fallbackProvider
        )

        XCTAssertEqual(batchedTarget, fallbackTarget)
        XCTAssertEqual(
            batchedTarget.matchScore(against: fallbackTarget), fallbackTarget.matchScore(against: batchedTarget))
        XCTAssertEqual(batchedTarget.valuePreview?.count, 64)
        XCTAssertEqual(batchedTarget.neighborTitles, ["Back", "Cancel"])
        XCTAssertEqual(batchedTarget.ancestorRoles, ["AXWindow", "AXToolbar"])
        XCTAssertEqual(batchedTarget.indexInParent, 1)

        // Batched read uses multi-attribute calls without per-attribute fallback for target/sibling attributes
        XCTAssertGreaterThan(batchedProvider.multiAttributeCalls, 0)
        XCTAssertLessThan(batchedProvider.totalIPCCalls, fallbackProvider.totalIPCCalls)
        XCTAssertGreaterThan(fallbackProvider.singleAttributeCalls, batchedProvider.singleAttributeCalls)
    }

    func testInspectIncludesValuePreviewWhileSearchOmitsValueAndRedundantRole() {
        let window = MockAXNode(id: "window", role: "AXWindow", title: "Editor")
        let control = MockAXNode(
            id: "control",
            role: "AXButton",
            identifier: "status-toggle",
            value: "Non-sensitive button state preview"
        )
        window.addChild(control)

        // Inspection path keeps valuePreview populated for non-sensitive controls
        let inspectProvider = MockAXProvider(supportsBatching: true)
        let recorded = AXElementInspector.buildTarget(
            from: control,
            windowTitle: "Editor",
            knownRole: "AXButton",
            includeValuePreview: true,
            provider: inspectProvider
        )
        XCTAssertEqual(recorded.valuePreview, "Non-sensitive button state preview")
        XCTAssertEqual(recorded.displayLabel, "status-toggle")
        XCTAssertTrue(inspectProvider.requestedAttributes.contains(kAXValueAttribute))

        // Playback search path omits kAXValueAttribute and skips re-querying kAXRoleAttribute in buildTarget
        let searchProvider = MockAXProvider(supportsBatching: true)
        let found = AXElementInspector.findElement(matching: recorded, in: window, provider: searchProvider)
        XCTAssertTrue(found === control)
        XCTAssertFalse(
            searchProvider.requestedAttributes.contains(kAXValueAttribute),
            "findElement should never fetch kAXValueAttribute since matchScore ignores valuePreview"
        )
        let controlRoleRequests = searchProvider.requestedAttributesByNodeID["control", default: []]
            .filter { $0 == kAXRoleAttribute }
        XCTAssertEqual(
            controlRoleRequests.count,
            1,
            "kAXRoleAttribute should only be fetched once in findElement and passed as knownRole to buildTarget"
        )
    }

    func testBuildTargetNeverRequestsValueForSensitiveInputRoles() {
        let sensitiveRoles = [
            "AXSecureTextField",
            "AXTextField",
            "AXTextArea",
            "AXComboBox",
            "AXSearchField"
        ]

        for role in sensitiveRoles {
            let window = MockAXNode(id: "window-\(role)", role: "AXWindow", title: "Login")
            let input = MockAXNode(
                id: "input-\(role)",
                role: role,
                identifier: "field-\(role)",
                value: "s3cr3t-password-value"
            )
            window.addChild(input)

            let provider = MockAXProvider(supportsBatching: true)
            let target = AXElementInspector.buildTarget(
                from: input,
                windowTitle: "Login",
                knownRole: role,
                includeValuePreview: true,
                provider: provider
            )

            XCTAssertNil(
                target.valuePreview,
                "buildTarget should not capture valuePreview for sensitive role \(role)"
            )
            XCTAssertFalse(
                provider.requestedAttributes.contains(kAXValueAttribute),
                "buildTarget should never request kAXValueAttribute for sensitive role \(role)"
            )
            XCTAssertEqual(target.identifier, "field-\(role)")
        }
    }

    func testBuildTargetClearsValuePreviewForSensitiveSubroleOrUnknownSensitiveRole() {
        let secureSubroleNode = MockAXNode(
            id: "secure-subrole",
            role: "AXGroup",
            subrole: "AXSecureTextField",
            value: "subrole-secret"
        )
        let subroleProvider = MockAXProvider(supportsBatching: true)
        let subroleTarget = AXElementInspector.buildTarget(
            from: secureSubroleNode,
            windowTitle: "Auth",
            knownRole: "AXGroup",
            includeValuePreview: true,
            provider: subroleProvider
        )
        XCTAssertNil(subroleTarget.valuePreview)
        XCTAssertEqual(subroleTarget.subrole, "AXSecureTextField")
        XCTAssertEqual(subroleTarget.displayLabel, "Group")

        let unknownRoleNode = MockAXNode(
            id: "unknown-role-secure",
            role: "AXSecureTextField",
            value: "password-123"
        )
        let unknownRoleProvider = MockAXProvider(supportsBatching: true)
        let unknownRoleTarget = AXElementInspector.buildTarget(
            from: unknownRoleNode,
            windowTitle: "Auth",
            knownRole: nil,
            includeValuePreview: true,
            provider: unknownRoleProvider
        )
        XCTAssertNil(unknownRoleTarget.valuePreview)
        XCTAssertEqual(unknownRoleTarget.role, "AXSecureTextField")
        XCTAssertEqual(unknownRoleTarget.displayLabel, "SecureTextField")
    }

    func testCollectNeighborsBreaksEarlyAfterSixNeighbors() {
        let container = MockAXNode(id: "container", role: "AXGroup")
        let candidate = MockAXNode(id: "btn-0", role: "AXButton", title: "Candidate")
        container.addChild(candidate)

        // Add an unlabeled sibling, an empty-title sibling (must not fall back to description per original semantics),
        // a description-only sibling, and 97 titled siblings.
        container.addChild(MockAXNode(id: "unlabeled", role: "AXButton"))
        container.addChild(MockAXNode(id: "empty-title", role: "AXButton", title: "", description: "Ignored Desc"))
        container.addChild(MockAXNode(id: "desc-only", role: "AXButton", description: "From Description"))
        for idx in 1...97 {
            container.addChild(MockAXNode(id: "sib-\(idx)", role: "AXButton", title: "Sibling \(idx)"))
        }

        let provider = MockAXProvider(supportsBatching: true)
        let neighbors = AXElementInspector.collectNeighbors(
            for: candidate,
            in: container.children,
            elementIndex: 0,
            provider: provider
        )

        XCTAssertEqual(
            neighbors,
            ["From Description", "Sibling 1", "Sibling 2", "Sibling 3", "Sibling 4", "Sibling 5"]
        )
        // Only the 8 siblings before hitting 6 valid labels
        // (unlabeled, empty-title, desc-only, sib-1..sib-5) should be queried
        XCTAssertEqual(provider.multiAttributeCalls, 8)
        XCTAssertEqual(provider.totalIPCCalls, 8)
        XCTAssertNil(provider.requestedAttributesByNodeID["sib-6"])
        XCTAssertNil(provider.requestedAttributesByNodeID["sib-97"])
    }

    func testRootElementWithoutParentCollectsZeroNeighborsAndPreservesIndexInParent() {
        let root = MockAXNode(
            id: "root",
            role: "AXWindow",
            title: "Main Window",
            identifier: "main-win"
        )

        // With explicit knownIndex
        let providerWithIndex = MockAXProvider(supportsBatching: true)
        let targetWithIndex = AXElementInspector.buildTarget(
            from: root,
            windowTitle: "Main Window",
            knownRole: "AXWindow",
            includeValuePreview: true,
            knownIndex: 0,
            provider: providerWithIndex
        )
        XCTAssertEqual(targetWithIndex.indexInParent, 0)
        XCTAssertTrue(targetWithIndex.neighborTitles.isEmpty)

        // Without knownIndex
        let providerWithoutIndex = MockAXProvider(supportsBatching: true)
        let targetWithoutIndex = AXElementInspector.buildTarget(
            from: root,
            windowTitle: "Main Window",
            knownRole: "AXWindow",
            includeValuePreview: true,
            knownIndex: nil,
            provider: providerWithoutIndex
        )
        XCTAssertNil(targetWithoutIndex.indexInParent)
        XCTAssertTrue(targetWithoutIndex.neighborTitles.isEmpty)

        // Searching when root itself matches target.role
        let searchTarget = AXElementTarget(
            role: "AXWindow",
            title: "Main Window",
            identifier: "main-win",
            indexInParent: 0,
            neighborTitles: ["Unused"]
        )
        let searchProvider = MockAXProvider(supportsBatching: true)
        let found = AXElementInspector.findElement(matching: searchTarget, in: root, provider: searchProvider)
        XCTAssertTrue(found === root)
        XCTAssertFalse(searchProvider.requestedAttributes.contains(kAXParentAttribute))
    }

    func testFindElementSkipsNeighborCollectionWhenTargetHasNoNeighborTitles() {
        let window = MockAXNode(id: "window", role: "AXWindow", title: "List")
        let group = MockAXNode(id: "group", role: "AXGroup")
        window.addChild(group)

        for idx in 0..<100 {
            let button = MockAXNode(
                id: "btn-\(idx)",
                role: "AXButton",
                title: idx == 99 ? "Submit" : "Item \(idx)",
                identifier: idx == 99 ? "submit-action" : "item-\(idx)"
            )
            group.addChild(button)
        }

        let targetWithoutNeighbors = AXElementTarget(
            role: "AXButton",
            title: "Submit",
            identifier: "submit-action",
            ancestorRoles: ["AXWindow", "AXGroup"],
            indexInParent: 99,
            neighborTitles: []
        )

        let provider = MockAXProvider(supportsBatching: true)
        let found = AXElementInspector.findElement(matching: targetWithoutNeighbors, in: window, provider: provider)
        XCTAssertTrue(found === group.children[99])

        // 102 batched DFS role+children reads (window + group + 100 buttons) + 100 candidate attribute reads,
        // zero separate child-array queries, zero sibling label fetches, zero parent queries
        XCTAssertEqual(provider.multiAttributeCalls, 202)
        XCTAssertEqual(provider.elementArrayCalls, 0)
        XCTAssertEqual(provider.totalIPCCalls, 203)
        XCTAssertFalse(provider.requestedAttributes.contains(kAXParentAttribute))
        XCTAssertFalse(provider.requestedAttributes.contains(kAXValueAttribute))
    }

    func testHundredSiblingContainerBoundsIPCCallsWithSiblingMemoization() {
        let window = MockAXNode(id: "window", role: "AXWindow", title: "Toolbar")
        let group = MockAXNode(id: "group", role: "AXGroup")
        window.addChild(group)

        for idx in 0..<100 {
            let button = MockAXNode(
                id: "btn-\(idx)",
                role: "AXButton",
                title: idx == 99 ? "Target Button" : "Button \(idx)",
                description: "Action \(idx)",
                identifier: idx == 99 ? "target-btn" : "btn-\(idx)",
                value: "value-\(idx)"
            )
            group.addChild(button)
        }

        let targetNode = group.children[99]
        let inspectProvider = MockAXProvider(supportsBatching: true)
        let recordedTarget = AXElementInspector.buildTarget(
            from: targetNode,
            windowTitle: "Toolbar",
            knownRole: "AXButton",
            includeValuePreview: true,
            provider: inspectProvider
        )
        XCTAssertEqual(
            recordedTarget.neighborTitles,
            ["Button 0", "Button 1", "Button 2", "Button 3", "Button 4", "Button 5"]
        )

        // Search across all 100 matching-role siblings (target is at index 99, visited last by DFS).
        let searchProvider = MockAXProvider(supportsBatching: true)
        let found = AXElementInspector.findElement(matching: recordedTarget, in: window, provider: searchProvider)
        XCTAssertTrue(found === targetNode)

        // Verify matchScore equivalence between search candidate and recorded target
        let candidateProvider = MockAXProvider(supportsBatching: true)
        let searchCandidate = AXElementInspector.buildTarget(
            from: targetNode,
            windowTitle: "Toolbar",
            knownRole: "AXButton",
            includeValuePreview: false,
            includeNeighbors: true,
            knownAncestors: ["AXWindow", "AXGroup"],
            knownIndex: 99,
            knownSiblings: group.children,
            parentID: 1,
            siblingLabelCache: SiblingLabelCache(),
            provider: candidateProvider
        )
        XCTAssertEqual(
            recordedTarget.matchScore(against: searchCandidate),
            recordedTarget.matchScore(against: recordedTarget)
        )

        // Verify IPC bounds:
        // - 0 kAXParentAttribute IPCs (siblings reused from DFS stack)
        // - 0 kAXValueAttribute IPCs (valuePreview skipped during search)
        // - 0 separate kAXChildrenAttribute element-array calls (batched with kAXRoleAttribute in DFS)
        // - 102 batched DFS reads + 100 batched candidate attribute reads + 7 memoized sibling label reads
        //   = 209 multi-attribute calls
        XCTAssertFalse(searchProvider.requestedAttributes.contains(kAXParentAttribute))
        XCTAssertFalse(searchProvider.requestedAttributes.contains(kAXValueAttribute))
        XCTAssertEqual(searchProvider.elementArrayCalls, 0)
        XCTAssertEqual(
            searchProvider.multiAttributeCalls,
            209,
            "Expected 102 batched DFS reads + 100 candidate attribute batches + 7 memoized sibling label batches"
        )
        XCTAssertLessThan(
            searchProvider.totalIPCCalls,
            250,
            "Total IPCs across 100 matching siblings should stay tightly bounded with batched DFS"
        )
    }

    func testBatchedDFSReducesIPCCallsComparedToFallbackWithIdenticalResult() {
        let window = MockAXNode(id: "window", role: "AXWindow", title: "Workspace")
        let container = MockAXNode(id: "container", role: "AXGroup")
        window.addChild(container)

        for idx in 0..<100 {
            let role = idx == 99 ? "AXButton" : "AXStaticText"
            let node = MockAXNode(
                id: "node-\(idx)",
                role: role,
                title: idx == 99 ? "Confirm" : "Label \(idx)",
                identifier: idx == 99 ? "confirm-btn" : "label-\(idx)"
            )
            container.addChild(node)
        }

        let target = AXElementTarget(
            role: "AXButton",
            title: "Confirm",
            identifier: "confirm-btn",
            ancestorRoles: ["AXWindow", "AXGroup"],
            indexInParent: 99,
            windowTitle: "Workspace"
        )

        let batchedProvider = MockAXProvider(supportsBatching: true)
        let batchedMatch = AXElementInspector.findElement(matching: target, in: window, provider: batchedProvider)

        let fallbackProvider = MockAXProvider(supportsBatching: false)
        let fallbackMatch = AXElementInspector.findElement(matching: target, in: window, provider: fallbackProvider)

        XCTAssertTrue(batchedMatch === container.children[99])
        XCTAssertTrue(fallbackMatch === container.children[99])
        XCTAssertEqual(batchedProvider.elementArrayCalls, 0)
        XCTAssertGreaterThan(fallbackProvider.elementArrayCalls, 0)
        XCTAssertLessThan(
            batchedProvider.totalIPCCalls,
            fallbackProvider.totalIPCCalls,
            "Batched DFS should cut per-node role+children IPC calls roughly in half compared to sequential fallback"
        )
    }

    func testLeafNodeAtMaxDepthSkipsChildrenAttributeLookup() {
        let root = MockAXNode(id: "root", role: "AXWindow", title: "Depth Test")
        let level1 = MockAXNode(id: "level-1", role: "AXGroup")
        let level2 = MockAXNode(id: "level-2", role: "AXGroup")
        let level3 = MockAXNode(id: "level-3", role: "AXButton", title: "Too Deep")
        root.addChild(level1)
        level1.addChild(level2)
        level2.addChild(level3)

        let target = AXElementTarget(role: "AXButton", title: "Too Deep")
        let provider = MockAXProvider(supportsBatching: true)
        let found = AXElementInspector.findElement(
            matching: target,
            in: root,
            maxDepth: 2,
            provider: provider
        )

        XCTAssertNil(found)
        XCTAssertEqual(provider.requestedAttributesByNodeID["level-2"], [kAXRoleAttribute])
        XCTAssertNil(provider.requestedAttributesByNodeID["level-3"])
    }

    func testFindElementStopsImmediatelyWhenShouldAbortTriggersMidTraversal() {
        let window = MockAXNode(id: "window", role: "AXWindow", title: "Abort Test")
        let group = MockAXNode(id: "group", role: "AXGroup")
        window.addChild(group)

        for idx in 0..<60 {
            let child = MockAXNode(
                id: "item-\(idx)",
                role: idx == 59 ? "AXButton" : "AXStaticText",
                title: idx == 59 ? "Final" : "Item \(idx)",
                identifier: idx == 59 ? "final-btn" : "item-\(idx)"
            )
            group.addChild(child)
        }

        let target = AXElementTarget(
            role: "AXButton",
            title: "Final",
            identifier: "final-btn"
        )

        let provider = MockAXProvider(supportsBatching: true)
        let found = AXElementInspector.findElement(
            matching: target,
            in: window,
            shouldAbort: { provider.multiAttributeCalls >= 5 },
            provider: provider
        )

        XCTAssertNil(found)
        XCTAssertEqual(
            provider.multiAttributeCalls,
            5,
            "Traversal should halt immediately once shouldAbort becomes true"
        )
        XCTAssertNil(provider.requestedAttributesByNodeID["item-59"])
    }

    func testBuildTargetWithKnownSiblingsAndNilIndexResolvesIndexAndNeighborsWithoutParentFetch() {
        let window = MockAXNode(id: "window", role: "AXWindow", title: "Settings")
        let toolbar = MockAXNode(id: "toolbar", role: "AXToolbar")
        let sibling1 = MockAXNode(id: "sib-1", role: "AXButton", title: "Back")
        let targetNode = MockAXNode(id: "target", role: "AXButton", title: "Save")
        let sibling2 = MockAXNode(id: "sib-2", role: "AXButton", description: "Cancel")

        window.addChild(toolbar)
        toolbar.addChild(sibling1)
        toolbar.addChild(targetNode)
        toolbar.addChild(sibling2)

        let provider = MockAXProvider(supportsBatching: true)
        let target = AXElementInspector.buildTarget(
            from: targetNode,
            windowTitle: "Settings",
            knownRole: "AXButton",
            includeValuePreview: false,
            includeNeighbors: true,
            knownAncestors: ["AXWindow", "AXToolbar"],
            knownIndex: nil,
            knownSiblings: toolbar.children,
            provider: provider
        )

        XCTAssertEqual(target.indexInParent, 1)
        XCTAssertEqual(target.neighborTitles, ["Back", "Cancel"])
        XCTAssertEqual(provider.elementCalls, 0)
        XCTAssertEqual(provider.elementArrayCalls, 0)
        XCTAssertFalse(provider.requestedAttributes.contains(kAXParentAttribute))
        XCTAssertFalse(provider.requestedAttributes.contains(kAXChildrenAttribute))
    }

    func testBuildTargetWithKnownIndexAndNoNeighborsSkipsParentAndChildrenFetch() {
        let window = MockAXNode(id: "window", role: "AXWindow", title: "Settings")
        let toolbar = MockAXNode(id: "toolbar", role: "AXToolbar")
        let sibling1 = MockAXNode(id: "sib-1", role: "AXButton", title: "Back")
        let targetNode = MockAXNode(id: "target", role: "AXButton", title: "Save")
        let sibling2 = MockAXNode(id: "sib-2", role: "AXButton", description: "Cancel")

        window.addChild(toolbar)
        toolbar.addChild(sibling1)
        toolbar.addChild(targetNode)
        toolbar.addChild(sibling2)

        let provider = MockAXProvider(supportsBatching: true)
        let target = AXElementInspector.buildTarget(
            from: targetNode,
            windowTitle: "Settings",
            knownRole: "AXButton",
            includeValuePreview: false,
            includeNeighbors: false,
            knownAncestors: ["AXWindow", "AXToolbar"],
            knownIndex: 1,
            knownSiblings: nil,
            provider: provider
        )

        XCTAssertEqual(target.indexInParent, 1)
        XCTAssertTrue(target.neighborTitles.isEmpty)
        XCTAssertEqual(provider.elementCalls, 0)
        XCTAssertEqual(provider.elementArrayCalls, 0)
        XCTAssertFalse(provider.requestedAttributes.contains(kAXParentAttribute))
        XCTAssertFalse(provider.requestedAttributes.contains(kAXChildrenAttribute))
    }

    func testBuildTargetReusesFirstParentWhenResolvingSiblingsWithoutKnownAncestors() {
        let window = MockAXNode(id: "window", role: "AXWindow", title: "Settings")
        let toolbar = MockAXNode(id: "toolbar", role: "AXToolbar")
        let sibling1 = MockAXNode(id: "sib-1", role: "AXButton", title: "Back")
        let targetNode = MockAXNode(id: "target", role: "AXButton", title: "Save")
        let sibling2 = MockAXNode(id: "sib-2", role: "AXButton", description: "Cancel")

        window.addChild(toolbar)
        toolbar.addChild(sibling1)
        toolbar.addChild(targetNode)
        toolbar.addChild(sibling2)

        let provider = MockAXProvider(supportsBatching: true)
        let target = AXElementInspector.buildTarget(
            from: targetNode,
            windowTitle: "Settings",
            knownRole: "AXButton",
            includeValuePreview: false,
            includeNeighbors: true,
            knownAncestors: nil,
            knownIndex: nil,
            knownSiblings: nil,
            provider: provider
        )

        XCTAssertEqual(target.ancestorRoles, ["AXWindow", "AXToolbar"])
        XCTAssertEqual(target.indexInParent, 1)
        XCTAssertEqual(target.neighborTitles, ["Back", "Cancel"])
        let targetParentRequests = provider.requestedAttributesByNodeID["target", default: []]
            .filter { $0 == kAXParentAttribute }
        XCTAssertEqual(
            targetParentRequests.count,
            1,
            "buildTarget should reuse fetchedFirstParent instead of querying kAXParentAttribute twice on target"
        )
        XCTAssertEqual(provider.elementArrayCalls, 1)
    }

    func testFindMenuChildBatchedAndFallbackParityReducesIPC() {
        let items = [
            MockAXNode(id: "m1", role: "AXMenuItem", title: "New"),
            MockAXNode(id: "m2", role: "AXMenuItem", description: "Open Recent"),
            MockAXNode(id: "m3", role: "AXMenuItem", title: "Save As...")
        ]

        let batchedProvider = MockAXProvider(supportsBatching: true)
        let batchedMatch = AXElementInspector.findMenuChild(
            named: "open recent",
            in: items,
            provider: batchedProvider
        )

        let fallbackProvider = MockAXProvider(supportsBatching: false)
        let fallbackMatch = AXElementInspector.findMenuChild(
            named: "open recent",
            in: items,
            provider: fallbackProvider
        )

        XCTAssertTrue(batchedMatch === items[1])
        XCTAssertTrue(fallbackMatch === items[1])
        XCTAssertEqual(batchedProvider.singleAttributeCalls, 0)
        XCTAssertEqual(batchedProvider.multiAttributeCalls, 2)
        XCTAssertLessThan(batchedProvider.totalIPCCalls, fallbackProvider.totalIPCCalls)
    }

    func testBuildMenuPathBatchedAndFallbackParityReducesIPC() {
        let menuBar = MockAXNode(id: "bar", role: "AXMenuBar")
        let fileMenu = MockAXNode(id: "file", role: "AXMenuBarItem", title: "File")
        let submenu = MockAXNode(id: "sub", role: "AXMenu")
        let exportItem = MockAXNode(id: "export", role: "AXMenuItem", title: "Export")
        let pdfMenu = MockAXNode(id: "pdfMenu", role: "AXMenu")
        let pdfItem = MockAXNode(id: "pdf", role: "AXMenuItem", title: "PDF...")

        menuBar.addChild(fileMenu)
        fileMenu.addChild(submenu)
        submenu.addChild(exportItem)
        exportItem.addChild(pdfMenu)
        pdfMenu.addChild(pdfItem)

        let batchedProvider = MockAXProvider(supportsBatching: true)
        let batchedPath = AXElementInspector.buildMenuPath(from: pdfItem, provider: batchedProvider)

        let fallbackProvider = MockAXProvider(supportsBatching: false)
        let fallbackPath = AXElementInspector.buildMenuPath(from: pdfItem, provider: fallbackProvider)

        XCTAssertEqual(batchedPath, ["File", "Export", "PDF..."])
        XCTAssertEqual(batchedPath, fallbackPath)
        XCTAssertEqual(batchedProvider.singleAttributeCalls, 0)
        XCTAssertEqual(batchedProvider.elementCalls, 0)
        XCTAssertEqual(batchedProvider.multiAttributeCalls, 6)
        XCTAssertLessThan(batchedProvider.totalIPCCalls * 2, fallbackProvider.totalIPCCalls)
    }

    func testBuildTargetAncestorWalkBatchedAndFallbackParityReducesIPC() {
        let window = MockAXNode(id: "win", role: "AXWindow", title: "Main")
        let split = MockAXNode(id: "split", role: "AXSplitGroup")
        let scroll = MockAXNode(id: "scroll", role: "AXScrollArea")
        let group = MockAXNode(id: "group", role: "AXGroup")
        let button = MockAXNode(id: "btn", role: "AXButton", title: "Apply")

        window.addChild(split)
        split.addChild(scroll)
        scroll.addChild(group)
        group.addChild(button)

        let batchedProvider = MockAXProvider(supportsBatching: true)
        let batchedTarget = AXElementInspector.buildTarget(
            from: button,
            windowTitle: "Main",
            knownRole: "AXButton",
            includeValuePreview: false,
            includeNeighbors: false,
            knownAncestors: nil,
            knownIndex: 0,
            knownSiblings: nil,
            provider: batchedProvider
        )

        let fallbackProvider = MockAXProvider(supportsBatching: false)
        let fallbackTarget = AXElementInspector.buildTarget(
            from: button,
            windowTitle: "Main",
            knownRole: "AXButton",
            includeValuePreview: false,
            includeNeighbors: false,
            knownAncestors: nil,
            knownIndex: 0,
            knownSiblings: nil,
            provider: fallbackProvider
        )

        XCTAssertEqual(batchedTarget.ancestorRoles, ["AXWindow", "AXSplitGroup", "AXScrollArea", "AXGroup"])
        XCTAssertEqual(batchedTarget, fallbackTarget)
        XCTAssertEqual(batchedProvider.singleAttributeCalls, 0)
        XCTAssertEqual(batchedProvider.elementCalls, 1)
        XCTAssertLessThan(batchedProvider.totalIPCCalls, fallbackProvider.totalIPCCalls)
    }

    func testFrameOfElementBatchedAndFallbackParityReducesIPC() throws {
        var origin = CGPoint(x: 40, y: 80)
        var size = CGSize(width: 320, height: 240)
        let posAX = try XCTUnwrap(AXValueCreate(.cgPoint, &origin))
        let sizeAX = try XCTUnwrap(AXValueCreate(.cgSize, &size))

        let node = MockAXNode(id: "box", role: "AXGroup")
        node.attributes[kAXPositionAttribute] = posAX
        node.attributes[kAXSizeAttribute] = sizeAX

        let batchedProvider = MockAXProvider(supportsBatching: true)
        let batchedRect = AXElementInspector.frame(of: node, provider: batchedProvider)

        let fallbackProvider = MockAXProvider(supportsBatching: false)
        let fallbackRect = AXElementInspector.frame(of: node, provider: fallbackProvider)

        XCTAssertEqual(batchedRect, CGRect(x: 40, y: 80, width: 320, height: 240))
        XCTAssertEqual(batchedRect, fallbackRect)
        XCTAssertEqual(batchedProvider.multiAttributeCalls, 1)
        XCTAssertEqual(batchedProvider.singleAttributeCalls, 0)
        XCTAssertEqual(fallbackProvider.singleAttributeCalls, 2)
    }
}
