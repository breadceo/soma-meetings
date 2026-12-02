import Foundation

public struct TranscriptFileCandidate: Equatable, Sendable {
    public let url: URL
    public let modificationDate: Date
    public let fileSize: UInt64

    public init(url: URL, modificationDate: Date, fileSize: UInt64 = 0) {
        self.url = url
        self.modificationDate = modificationDate
        self.fileSize = fileSize
    }
}

public enum LatestTranscriptSelector {
    public static func textFiles(in folderURL: URL, fileManager: FileManager = .default) -> [TranscriptFileCandidate] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return urls.compactMap { url -> TranscriptFileCandidate? in
            guard url.pathExtension.lowercased() == "txt" else {
                return nil
            }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile != false else {
                return nil
            }
            return TranscriptFileCandidate(
                url: url,
                modificationDate: values?.contentModificationDate ?? .distantPast,
                fileSize: UInt64(max(0, values?.fileSize ?? 0))
            )
        }
    }

    public static func latestTextFile(in folderURL: URL, fileManager: FileManager = .default) -> TranscriptFileCandidate? {
        latestTextFile(from: textFiles(in: folderURL, fileManager: fileManager))
    }

    public static func latestTextFile(from candidates: [TranscriptFileCandidate]) -> TranscriptFileCandidate? {
        candidates
            .filter { $0.url.pathExtension.lowercased() == "txt" }
            .max { lhs, rhs in
                if lhs.modificationDate == rhs.modificationDate {
                    return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
                }
                return lhs.modificationDate < rhs.modificationDate
            }
    }
}

public struct SomaRecordingsFolderDetector {
    public static let productionPreferenceURL = URL(
        fileURLWithPath: "Library/Preferences/com.somadevelopmentco.soma.plist",
        relativeTo: FileManager.default.homeDirectoryForCurrentUser
    )

    private let preferenceURL: URL
    private let fileManager: FileManager

    public init(
        preferenceURL: URL = Self.productionPreferenceURL,
        fileManager: FileManager = .default
    ) {
        self.preferenceURL = preferenceURL
        self.fileManager = fileManager
    }

    public func detect() -> URL? {
        guard let data = try? Data(contentsOf: preferenceURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = plist as? [String: Any],
              let path = dictionary["CustomChatLogDirectory"] as? String else {
            return nil
        }

        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else {
            return nil
        }

        let url = URL(fileURLWithPath: trimmedPath, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return nil
        }

        return url
    }
}

public struct MeetingStartDetector: Equatable, Sendable {
    public enum Event: Equatable, Sendable {
        case none
        case meetingStarted(URL)
        case transcriptAppended(URL)
        case meetingEnded(URL)
    }

    public private(set) var activeURL: URL?
    private var lastObservedCandidate: TranscriptFileCandidate?

    public init() {}

    public mutating func reset() {
        activeURL = nil
        lastObservedCandidate = nil
    }

    public mutating func primeBaseline(
        latest: TranscriptFileCandidate?,
        isCompleted: Bool,
        now: Date = Date(),
        recentThresholdSeconds: TimeInterval = 120
    ) -> Event {
        guard let latest else {
            activeURL = nil
            lastObservedCandidate = nil
            return .none
        }

        lastObservedCandidate = latest
        if !isCompleted, now.timeIntervalSince(latest.modificationDate) <= recentThresholdSeconds {
            activeURL = latest.url
            return .meetingStarted(latest.url)
        }

        activeURL = nil
        return .none
    }

    public mutating func evaluate(
        latest: TranscriptFileCandidate?,
        isCompleted: Bool
    ) -> Event {
        guard let latest else {
            return .none
        }

        let previous = lastObservedCandidate
        lastObservedCandidate = latest

        if previous?.url != latest.url {
            if !isCompleted {
                activeURL = latest.url
                return .meetingStarted(latest.url)
            }
            activeURL = nil
            return .none
        }

        let didChange = latest.fileSize > (previous?.fileSize ?? 0)
            || latest.modificationDate > (previous?.modificationDate ?? .distantPast)

        if let currentActiveURL = activeURL, currentActiveURL == latest.url {
            if isCompleted {
                activeURL = nil
                return .meetingEnded(latest.url)
            }
            if didChange {
                return .transcriptAppended(latest.url)
            }
            return .none
        }

        if !isCompleted && didChange {
            activeURL = latest.url
            return .meetingStarted(latest.url)
        }

        return .none
    }
}
