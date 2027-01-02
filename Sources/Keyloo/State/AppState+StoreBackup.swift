import AppKit
import Foundation
import KeylooCore

/// Snapshot of the local rolling backup file (`macros.backup.json`) for Backup Settings.
public struct RollingBackupStatus: Equatable, Sendable {
    public let url: URL
    public let exists: Bool
    public let lastModified: Date?

    public init(url: URL, exists: Bool, lastModified: Date?) {
        self.url = url
        self.exists = exists
        self.lastModified = lastModified
    }
}

@MainActor
extension AppState {
    internal func revealFileInFinder(_ url: URL) {
        onRevealFilesInFinder([url])
    }

    public func revealMacroStoreInFinder() {
        let fileURL = persistence.fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            revealFileInFinder(fileURL)
            return
        }

        let directoryURL = fileURL.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: directoryURL.path) {
            revealFileInFinder(directoryURL)
        } else {
            showToast("Macro library file has not been saved yet")
        }
    }

    public func revealRollingBackupInFinder() {
        let backupURL = persistence.rollingBackupURL
        guard FileManager.default.fileExists(atPath: backupURL.path) else {
            showToast("No rolling backup file exists yet")
            return
        }
        revealFileInFinder(backupURL)
    }

    @discardableResult
    public func copyMacroStorePath() -> Bool {
        let path = persistence.fileURL.path
        pasteboard.clearContents()
        guard pasteboard.setString(path, forType: .string) else {
            showToast("Failed to copy macro library path to clipboard")
            return false
        }
        showToast("Copied macro library path")
        return true
    }

    public func rollingBackupStatus(fileManager: FileManager = .default) -> RollingBackupStatus {
        let url = persistence.rollingBackupURL
        guard fileManager.fileExists(atPath: url.path) else {
            return RollingBackupStatus(url: url, exists: false, lastModified: nil)
        }
        let attributes = try? fileManager.attributesOfItem(atPath: url.path)
        let lastModified = attributes?[.modificationDate] as? Date
        return RollingBackupStatus(url: url, exists: true, lastModified: lastModified)
    }

    public static func resetDefaultsConfirmationMessage(
        activeMacroCount: Int,
        hasQuarantineBackup: Bool
    ) -> String {
        let macroLabel = activeMacroCount == 1 ? "1 active macro" : "\(activeMacroCount) active macros"
        let backupNote =
            hasQuarantineBackup
            ? " Your quarantined backup file will remain on disk."
            : ""
        return "This replaces \(macroLabel) with Keyloo's starter defaults, clears your undo history, "
            + "and overwrites macros.json on disk.\(backupNote)"
    }
}
