import ApplicationServices
import Foundation
import KeylooCore
@testable import KeylooEngine
import XCTest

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
            if let value = element.attributes[attribute] {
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
        XCTAssertEqual(batchedTarget.matchScore(against: fallbackTarget), fallbackTarget.matchScore(against: batchedTarget))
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
        let field = MockAXNode(
            id: "field",
            role: "AXTextField",
            identifier: "search-input",
            value: "Sensitive or long text value preview"
        )
        window.addChild(field)

        // Inspection path keeps valuePreview populated (e.g. for displayLabel)
        let inspectProvider = MockAXProvider(supportsBatching: true)
        let recorded = AXElementInspector.buildTarget(
            from: field,
            windowTitle: "Editor",
            knownRole: "AXTextField",
            includeValuePreview: true,
            provider: inspectProvider
        )
        XCTAssertEqual(recorded.valuePreview, "Sensitive or long text value preview")
        XCTAssertEqual(recorded.displayLabel, "search-input")
        XCTAssertTrue(inspectProvider.requestedAttributes.contains(kAXValueAttribute))

        // Playback search path omits kAXValueAttribute and skips re-querying kAXRoleAttribute in buildTarget
        let searchProvider = MockAXProvider(supportsBatching: true)
        let found = AXElementInspector.findElement(matching: recorded, in: window, provider: searchProvider)
        XCTAssertTrue(found === field)
        XCTAssertFalse(
            searchProvider.requestedAttributes.contains(kAXValueAttribute),
            "findElement should never fetch kAXValueAttribute since matchScore ignores valuePreview"
        )
        let fieldRoleRequests = searchProvider.requestedAttributesByNodeID["field", default: []]
            .filter { $0 == kAXRoleAttribute }
        XCTAssertEqual(
            fieldRoleRequests.count,
            1,
            "kAXRoleAttribute should only be fetched once in findElement and passed as knownRole to buildTarget"
        )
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
        // Only the 8 siblings before hitting 6 valid labels (unlabeled, empty-title, desc-only, sib-1..sib-5) should be queried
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

        // Exactly 1 batched candidate attribute call per button (100 total), zero sibling label fetches, zero parent queries
        XCTAssertEqual(provider.multiAttributeCalls, 100)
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
        // - 100 batched candidate attribute reads + at most 7 memoized sibling label reads = 107 multi-attribute calls
        //   (compared to >10,000 sequential IPCs before batching, early exit, and sibling memoization)
        XCTAssertFalse(searchProvider.requestedAttributes.contains(kAXParentAttribute))
        XCTAssertFalse(searchProvider.requestedAttributes.contains(kAXValueAttribute))
        XCTAssertEqual(
            searchProvider.multiAttributeCalls,
            107,
            "Expected 100 candidate attribute batches + 7 memoized sibling label batches across 100 siblings"
        )
        XCTAssertLessThan(
            searchProvider.totalIPCCalls,
            400,
            "Total IPCs across 100 matching siblings should stay bounded O(N) instead of O(N^2)"
        )
    }
}
