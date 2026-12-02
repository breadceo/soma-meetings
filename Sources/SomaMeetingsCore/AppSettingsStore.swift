import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public static let defaultCustomCommand = ""

    public var meetingIntelligenceEnabled: Bool
    public var customCommand: String
    public var modelPreset: String
    public var modelOverride: String
    public var timeoutSeconds: Int
    public var automaticAnalysisEnabled: Bool
    public var autoShowOverlayOnMeetingStart: Bool
    public var overlayOpacity: Double

    public init(
        meetingIntelligenceEnabled: Bool = false,
        customCommand: String = Self.defaultCustomCommand,
        modelPreset: String = "economy",
        modelOverride: String = "",
        timeoutSeconds: Int = 60,
        automaticAnalysisEnabled: Bool = true,
        autoShowOverlayOnMeetingStart: Bool = true,
        overlayOpacity: Double = 0.95
    ) {
        self.meetingIntelligenceEnabled = meetingIntelligenceEnabled
        self.customCommand = customCommand
        self.modelPreset = modelPreset
        self.modelOverride = modelOverride
        self.timeoutSeconds = max(10, timeoutSeconds)
        self.automaticAnalysisEnabled = automaticAnalysisEnabled
        self.autoShowOverlayOnMeetingStart = autoShowOverlayOnMeetingStart
        self.overlayOpacity = min(1.0, max(0.55, overlayOpacity))
    }

    private enum CodingKeys: String, CodingKey {
        case meetingIntelligenceEnabled
        case customCommand
        case modelPreset
        case modelOverride
        case timeoutSeconds
        case automaticAnalysisEnabled
        case autoShowOverlayOnMeetingStart
        case overlayOpacity
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let customCommand = (try? container.decodeIfPresent(String.self, forKey: .customCommand)) ?? Self.defaultCustomCommand
        let modelPreset = (try? container.decodeIfPresent(String.self, forKey: .modelPreset)) ?? "economy"
        let modelOverride = (try? container.decodeIfPresent(String.self, forKey: .modelOverride)) ?? ""
        let timeoutSeconds = (try? container.decodeIfPresent(Int.self, forKey: .timeoutSeconds)) ?? 60
        let automaticAnalysisEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .automaticAnalysisEnabled)) ?? true
        let autoShowOverlayOnMeetingStart = (try? container.decodeIfPresent(Bool.self, forKey: .autoShowOverlayOnMeetingStart)) ?? true
        let overlayOpacity = (try? container.decodeIfPresent(Double.self, forKey: .overlayOpacity)) ?? 0.95
        let explicitIntelligenceEnabled = try? container.decodeIfPresent(Bool.self, forKey: .meetingIntelligenceEnabled)
        let resolvedIntelligenceEnabled = explicitIntelligenceEnabled
            ?? (!customCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && automaticAnalysisEnabled)

        self.init(
            meetingIntelligenceEnabled: resolvedIntelligenceEnabled,
            customCommand: customCommand,
            modelPreset: modelPreset,
            modelOverride: modelOverride,
            timeoutSeconds: timeoutSeconds,
            automaticAnalysisEnabled: automaticAnalysisEnabled,
            autoShowOverlayOnMeetingStart: autoShowOverlayOnMeetingStart,
            overlayOpacity: overlayOpacity
        )
    }
}

public struct CachedMeetingSummary: Codable, Equatable, Sendable {
    public static let currentCacheVersion = 2

    public var cacheVersion: Int
    public var sourceFilePath: String
    public var isCompleted: Bool
    public var analyzedCharacterCount: Int
    public var snapshot: SummarySnapshot
    public var savedAt: Date

    public init(
        cacheVersion: Int = Self.currentCacheVersion,
        sourceFilePath: String,
        isCompleted: Bool,
        analyzedCharacterCount: Int,
        snapshot: SummarySnapshot,
        savedAt: Date = Date()
    ) {
        self.cacheVersion = cacheVersion
        self.sourceFilePath = sourceFilePath
        self.isCompleted = isCompleted
        self.analyzedCharacterCount = analyzedCharacterCount
        self.snapshot = snapshot
        self.savedAt = savedAt
    }

    private enum CodingKeys: String, CodingKey {
        case cacheVersion
        case sourceFilePath
        case isCompleted
        case analyzedCharacterCount
        case snapshot
        case savedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.cacheVersion = (try? container.decodeIfPresent(Int.self, forKey: .cacheVersion)) ?? 1
        self.sourceFilePath = try container.decode(String.self, forKey: .sourceFilePath)
        self.isCompleted = try container.decode(Bool.self, forKey: .isCompleted)
        self.analyzedCharacterCount = try container.decode(Int.self, forKey: .analyzedCharacterCount)
        self.snapshot = try container.decode(SummarySnapshot.self, forKey: .snapshot)
        self.savedAt = try container.decode(Date.self, forKey: .savedAt)
    }
}

public final class AppSettingsStore: @unchecked Sendable {
    private let fileManager: FileManager
    private let rootURL: URL

    public init(fileManager: FileManager = .default, rootURL: URL? = nil) {
        self.fileManager = fileManager
        if let rootURL {
            self.rootURL = rootURL
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.rootURL = base.appendingPathComponent("SomaMeetings", isDirectory: true)
        }
    }

    public var settingsURL: URL {
        rootURL.appendingPathComponent("settings.json")
    }

    public var bookmarkURL: URL {
        rootURL.appendingPathComponent("folder.bookmark")
    }

    public func loadSettings() -> AppSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return settings
    }

    public func saveSettings(_ settings: AppSettings) throws {
        try ensureRootDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: settingsURL, options: [.atomic])
    }

    public func saveFolderBookmark(folderURL: URL) throws {
        try ensureRootDirectory()
        let data = try folderURL.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        try data.write(to: bookmarkURL, options: [.atomic])
    }

    public func loadFolderBookmark() -> URL? {
        guard let data = try? Data(contentsOf: bookmarkURL) else {
            return nil
        }
        var isStale = false
        return try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
    }

    public func clearFolderBookmark() throws {
        guard fileManager.fileExists(atPath: bookmarkURL.path) else {
            return
        }
        try fileManager.removeItem(at: bookmarkURL)
    }

    public func saveSummaryCache(_ cache: CachedMeetingSummary, for sourceURL: URL) throws {
        try ensureSummariesDirectory()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(cache).write(to: summaryCacheURL(for: sourceURL), options: [.atomic])
    }

    public func loadSummaryCache(for sourceURL: URL) -> CachedMeetingSummary? {
        guard let data = try? Data(contentsOf: summaryCacheURL(for: sourceURL)) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CachedMeetingSummary.self, from: data)
    }

    private func ensureRootDirectory() throws {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    private func ensureSummariesDirectory() throws {
        try ensureRootDirectory()
        try fileManager.createDirectory(
            at: rootURL.appendingPathComponent("Summaries", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    private func summaryCacheURL(for sourceURL: URL) -> URL {
        rootURL
            .appendingPathComponent("Summaries", isDirectory: true)
            .appendingPathComponent("\(stableID(for: sourceURL.path)).json")
    }

    private func stableID(for value: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }
}
