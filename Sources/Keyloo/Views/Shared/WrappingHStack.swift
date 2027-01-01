import SwiftUI

/// A horizontal flow layout compatible with macOS 13+ that arranges subviews left-to-right
/// and wraps overflowing items onto subsequent rows without clipping.
public struct WrappingHStack: Layout {
    public struct LayoutItem: Equatable, Sendable {
        public let index: Int
        public let origin: CGPoint
        public let size: CGSize

        public init(index: Int, origin: CGPoint, size: CGSize) {
            self.index = index
            self.origin = origin
            self.size = size
        }
    }

    public struct LayoutResult: Equatable, Sendable {
        public let size: CGSize
        public let rows: [[LayoutItem]]

        public init(size: CGSize, rows: [[LayoutItem]]) {
            self.size = size
            self.rows = rows
        }
    }

    public var horizontalSpacing: CGFloat
    public var verticalSpacing: CGFloat

    public init(horizontalSpacing: CGFloat = 8, verticalSpacing: CGFloat = 6) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    public static func computeLayout(
        sizes: [CGSize],
        maxWidth: CGFloat,
        horizontalSpacing: CGFloat = 8,
        verticalSpacing: CGFloat = 6
    ) -> LayoutResult {
        guard !sizes.isEmpty else {
            return LayoutResult(size: .zero, rows: [])
        }

        let effectiveMaxWidth = maxWidth.isFinite ? max(0, maxWidth) : CGFloat.infinity
        var rows: [[LayoutItem]] = []
        var pendingRow: [(index: Int, x: CGFloat, size: CGSize)] = []
        var currentRowWidth: CGFloat = 0
        var currentRowHeight: CGFloat = 0
        var currentY: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        func flushPendingRow() {
            guard !pendingRow.isEmpty else { return }
            let placed = pendingRow.map { entry in
                let centeredY = currentY + (currentRowHeight - entry.size.height) / 2
                return LayoutItem(
                    index: entry.index,
                    origin: CGPoint(x: entry.x, y: centeredY),
                    size: entry.size
                )
            }
            rows.append(placed)
            maxRowWidth = max(maxRowWidth, currentRowWidth)
            currentY += currentRowHeight + verticalSpacing
            pendingRow.removeAll(keepingCapacity: true)
            currentRowWidth = 0
            currentRowHeight = 0
        }

        for (index, rawSize) in sizes.enumerated() {
            let clampedWidth =
                effectiveMaxWidth.isFinite
                ? min(max(0, rawSize.width), effectiveMaxWidth)
                : max(0, rawSize.width)
            let clampedHeight = max(0, rawSize.height)
            let itemSize = CGSize(width: clampedWidth, height: clampedHeight)

            if !pendingRow.isEmpty && currentRowWidth + horizontalSpacing + clampedWidth > effectiveMaxWidth {
                flushPendingRow()
            }

            let originX = pendingRow.isEmpty ? 0 : currentRowWidth + horizontalSpacing
            pendingRow.append((index: index, x: originX, size: itemSize))
            currentRowWidth = originX + clampedWidth
            currentRowHeight = max(currentRowHeight, clampedHeight)
        }

        let totalHeight = currentY + currentRowHeight
        flushPendingRow()

        return LayoutResult(
            size: CGSize(width: maxRowWidth, height: totalHeight),
            rows: rows
        )
    }

    public func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let itemProposal = ProposedViewSize(
            width: maxWidth.isFinite ? max(0, maxWidth) : nil,
            height: nil
        )
        let sizes = subviews.map { $0.sizeThatFits(itemProposal) }
        return Self.computeLayout(
            sizes: sizes,
            maxWidth: maxWidth,
            horizontalSpacing: horizontalSpacing,
            verticalSpacing: verticalSpacing
        ).size
    }

    public func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard !subviews.isEmpty else { return }
        let maxWidth = max(0, bounds.width)
        let itemProposal = ProposedViewSize(width: maxWidth, height: nil)
        let sizes = subviews.map { $0.sizeThatFits(itemProposal) }
        let layout = Self.computeLayout(
            sizes: sizes,
            maxWidth: maxWidth,
            horizontalSpacing: horizontalSpacing,
            verticalSpacing: verticalSpacing
        )

        for row in layout.rows {
            for item in row {
                subviews[item.index].place(
                    at: CGPoint(x: bounds.minX + item.origin.x, y: bounds.minY + item.origin.y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: item.size.width, height: item.size.height)
                )
            }
        }
    }
}
