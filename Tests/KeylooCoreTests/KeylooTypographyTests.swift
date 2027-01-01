import Foundation
import Keyloo
import SwiftUI
import XCTest

final class KeylooTypographyTests: XCTestCase {
    func testThemeExposesAllSemanticTypographyRoles() {
        XCTAssertTrue(KeylooTheme.Typography.self == KeylooTypography.self)
        XCTAssertEqual(KeylooTheme.TypographyRole.allCases.count, 38)

        let staticTokenMap: [KeylooTypographyRole: Font] = [
            .macroTitle: KeylooTheme.Typography.macroTitle,
            .emptyStateTitle: KeylooTheme.Typography.emptyStateTitle,
            .searchInput: KeylooTheme.Typography.searchInput,
            .searchInputIcon: KeylooTheme.Typography.searchInputIcon,
            .sectionHeader: KeylooTheme.Typography.sectionHeader,
            .popoverTitle: KeylooTheme.Typography.popoverTitle,
            .body: KeylooTheme.Typography.body,
            .bodyMedium: KeylooTheme.Typography.bodyMedium,
            .bodySemibold: KeylooTheme.Typography.bodySemibold,
            .subheadline: KeylooTheme.Typography.subheadline,
            .callout: KeylooTheme.Typography.callout,
            .calloutMedium: KeylooTheme.Typography.calloutMedium,
            .calloutSemibold: KeylooTheme.Typography.calloutSemibold,
            .calloutMonospaced: KeylooTheme.Typography.calloutMonospaced,
            .calloutMonospacedSemibold: KeylooTheme.Typography.calloutMonospacedSemibold,
            .calloutRoundedSemibold: KeylooTheme.Typography.calloutRoundedSemibold,
            .footnote: KeylooTheme.Typography.footnote,
            .footnoteMedium: KeylooTheme.Typography.footnoteMedium,
            .footnoteSemibold: KeylooTheme.Typography.footnoteSemibold,
            .footnoteMonospaced: KeylooTheme.Typography.footnoteMonospaced,
            .footnoteMonospacedSemibold: KeylooTheme.Typography.footnoteMonospacedSemibold,
            .footnoteRoundedSemibold: KeylooTheme.Typography.footnoteRoundedSemibold,
            .footnoteRoundedBold: KeylooTheme.Typography.footnoteRoundedBold,
            .caption: KeylooTheme.Typography.caption,
            .captionMedium: KeylooTheme.Typography.captionMedium,
            .captionSemibold: KeylooTheme.Typography.captionSemibold,
            .captionBold: KeylooTheme.Typography.captionBold,
            .captionRoundedSemibold: KeylooTheme.Typography.captionRoundedSemibold,
            .caption2: KeylooTheme.Typography.caption2,
            .caption2Semibold: KeylooTheme.Typography.caption2Semibold,
            .caption2Bold: KeylooTheme.Typography.caption2Bold,
            .emptyStateIcon: KeylooTheme.Typography.emptyStateIcon,
            .cardIcon: KeylooTheme.Typography.cardIcon,
            .bannerIcon: KeylooTheme.Typography.bannerIcon,
            .rowIcon: KeylooTheme.Typography.rowIcon,
            .controlIcon: KeylooTheme.Typography.controlIcon,
            .smallIcon: KeylooTheme.Typography.smallIcon,
            .smallIconSemibold: KeylooTheme.Typography.smallIconSemibold
        ]

        XCTAssertEqual(staticTokenMap.count, KeylooTypographyRole.allCases.count)

        for role in KeylooTypographyRole.allCases {
            XCTAssertEqual(KeylooTheme.font(for: role), role.font)
            XCTAssertEqual(KeylooTypography.font(for: role), role.font)
            XCTAssertEqual(staticTokenMap[role], role.font)
        }
    }

    func testTypographyRolesMapToDynamicTextStylesAndDesigns() {
        let monospacedRoles: Set<KeylooTypographyRole> = [
            .calloutMonospaced,
            .calloutMonospacedSemibold,
            .footnoteMonospaced,
            .footnoteMonospacedSemibold
        ]
        let roundedRoles: Set<KeylooTypographyRole> = [
            .calloutRoundedSemibold,
            .footnoteRoundedSemibold,
            .footnoteRoundedBold,
            .captionRoundedSemibold
        ]

        for role in KeylooTypographyRole.allCases {
            XCTAssertTrue(Font.TextStyle.allCases.contains(role.textStyle))
            if monospacedRoles.contains(role) {
                XCTAssertEqual(role.design, .monospaced)
            } else if roundedRoles.contains(role) {
                XCTAssertEqual(role.design, .rounded)
            } else {
                XCTAssertEqual(role.design, .default)
            }
        }

        XCTAssertEqual(KeylooTypographyRole.macroTitle.textStyle, .title2)
        XCTAssertEqual(KeylooTypographyRole.macroTitle.weight, .bold)
        XCTAssertEqual(KeylooTypographyRole.sectionHeader.textStyle, .headline)
        XCTAssertEqual(KeylooTypographyRole.body.textStyle, .body)
        XCTAssertEqual(KeylooTypographyRole.callout.textStyle, .callout)
        XCTAssertEqual(KeylooTypographyRole.footnote.textStyle, .footnote)
        XCTAssertEqual(KeylooTypographyRole.captionBold.textStyle, .caption)
        XCTAssertEqual(KeylooTypographyRole.captionBold.weight, .bold)
    }

    @MainActor
    func testSharedComponentsDefaultToSemanticTypography() {
        _ = StatusBadge("Active", tone: .accent)
        _ = SectionHeading("Macros")
        _ = LabeledFieldRow("Name") {
            Text("Value")
        }
    }

    func testViewsContainNoFixedSizeFontDeclarations() throws {
        let viewsDirectory = repositoryRootURL().appendingPathComponent("Sources/Keyloo/Views", isDirectory: true)
        let swiftFiles = try collectSwiftFiles(in: viewsDirectory)
        XCTAssertGreaterThanOrEqual(swiftFiles.count, 15)

        let forbiddenPatterns = [
            ".system(size:",
            "Font.custom(",
            "NSFont.systemFont(ofSize:",
            "NSFont.boldSystemFont(ofSize:",
            "NSFont.monospacedSystemFont(ofSize:"
        ]

        var violations: [String] = []
        for fileURL in swiftFiles {
            let contents = try String(contentsOf: fileURL, encoding: .utf8)
            let relativePath = relativePathFromRepositoryRoot(for: fileURL)
            for (index, rawLine) in contents.components(separatedBy: .newlines).enumerated() {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") {
                    continue
                }
                for pattern in forbiddenPatterns where trimmed.contains(pattern) {
                    violations.append("\(relativePath):\(index + 1) contains '\(pattern)'")
                }
            }
        }

        XCTAssertTrue(
            violations.isEmpty,
            "Found hardcoded fixed-size font declarations:\n\(violations.joined(separator: "\n"))"
        )
    }

    func testViewFontModifiersUseSemanticTokens() throws {
        let viewsDirectory = repositoryRootURL().appendingPathComponent("Sources/Keyloo/Views", isDirectory: true)
        let swiftFiles = try collectSwiftFiles(in: viewsDirectory)

        var violations: [String] = []
        for fileURL in swiftFiles where fileURL.lastPathComponent != "KeylooTypography.swift" {
            let contents = try String(contentsOf: fileURL, encoding: .utf8)
            let relativePath = relativePathFromRepositoryRoot(for: fileURL)
            for (index, rawLine) in contents.components(separatedBy: .newlines).enumerated() {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") {
                    continue
                }
                if trimmed.contains(".font(.") {
                    violations.append("\(relativePath):\(index + 1) uses raw SwiftUI font modifier: \(trimmed)")
                }
            }
        }

        XCTAssertTrue(
            violations.isEmpty,
            "Found non-tokenized .font(...) calls:\n\(violations.joined(separator: "\n"))"
        )
    }

    private func repositoryRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func relativePathFromRepositoryRoot(for fileURL: URL) -> String {
        let rootPath = repositoryRootURL().path + "/"
        if fileURL.path.hasPrefix(rootPath) {
            return String(fileURL.path.dropFirst(rootPath.count))
        }
        return fileURL.lastPathComponent
    }

    private func collectSwiftFiles(in directory: URL) throws -> [URL] {
        let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        guard let enumerator else {
            return []
        }

        var files: [URL] = []
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
            files.append(fileURL)
        }
        return files.sorted { $0.path < $1.path }
    }
}
