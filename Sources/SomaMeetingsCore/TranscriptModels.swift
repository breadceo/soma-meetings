import Foundation

public struct MeetingMetadata: Codable, Equatable, Sendable {
    public var room: String?
    public var dateTime: String?
    public var participants: [String]

    public init(room: String? = nil, dateTime: String? = nil, participants: [String] = []) {
        self.room = room
        self.dateTime = dateTime
        self.participants = participants
    }

    public var displayTitle: String {
        if let room, !room.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return room
        }
        return "활성 회의"
    }
}

public struct DialogueLine: Codable, Equatable, Sendable, Identifiable {
    public var id: Int { index }

    public let index: Int
    public let timestamp: String
    public let speaker: String
    public let text: String

    public init(index: Int = 0, timestamp: String, speaker: String, text: String) {
        self.index = index
        self.timestamp = timestamp
        self.speaker = speaker
        self.text = text
    }
}

public struct ParsedTranscript: Codable, Equatable, Sendable {
    public let metadata: MeetingMetadata
    public let dialogueLines: [DialogueLine]

    public init(metadata: MeetingMetadata, dialogueLines: [DialogueLine]) {
        self.metadata = metadata
        self.dialogueLines = dialogueLines
    }
}

public enum TranscriptTextDecoder {
    public static func decode(_ data: Data) -> String {
        guard !data.isEmpty else {
            return ""
        }

        if data.starts(with: [0xFF, 0xFE]) {
            return String(data: data, encoding: .utf16LittleEndian) ?? String(decoding: data, as: UTF8.self)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16BigEndian) ?? String(decoding: data, as: UTF8.self)
        }

        if likelyUTF16(data) {
            return String(data: data, encoding: .utf16LittleEndian)
                ?? String(data: data, encoding: .utf16BigEndian)
                ?? String(decoding: data, as: UTF8.self)
        }

        return String(decoding: data, as: UTF8.self)
    }

    private static func likelyUTF16(_ data: Data) -> Bool {
        let sample = data.prefix(200)
        guard sample.count >= 8 else {
            return false
        }
        let zeroCount = sample.filter { $0 == 0 }.count
        return Double(zeroCount) / Double(sample.count) > 0.20
    }
}

public enum TranscriptParser {
    private static let dialoguePatterns: [NSRegularExpression] = [
        #"^\[(\d{1,3}:\d{2}(?::\d{2})?)\]\s*([^:：]+)[:：]\s*(.+)$"#,
        #"^\((\d{1,3}:\d{2}(?::\d{2})?)\)\s*([^:：]+)[:：]\s*(.+)$"#,
        #"^(\d{1,3}:\d{2}(?::\d{2})?)\s+([^:：]+)[:：]\s*(.+)$"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    public static func containsEndMarker(_ rawTranscript: String) -> Bool {
        rawTranscript.contains("[SYSTEM] 대화 기록 종료")
            || rawTranscript.contains("[SYSTEM] Chat Logs has been ended")
    }

    public static func parse(_ rawTranscript: String) -> ParsedTranscript {
        var metadata = MeetingMetadata()
        var dialogueLines: [DialogueLine] = []
        var unlabeledHeaderLines: [String] = []
        var sawDialogue = false

        for line in rawTranscript.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.allSatisfy({ $0 == "#" }) else {
                continue
            }

            if applyHeaderLine(trimmed, to: &metadata) {
                continue
            }

            guard let parsed = parseDialogueLine(trimmed, index: dialogueLines.count) else {
                if !sawDialogue {
                    unlabeledHeaderLines.append(trimmed)
                }
                continue
            }

            sawDialogue = true
            guard !isSystem(parsed.speaker) else {
                continue
            }
            dialogueLines.append(parsed)
        }

        applyUnlabeledHeaderLines(unlabeledHeaderLines, to: &metadata)
        return ParsedTranscript(metadata: metadata, dialogueLines: dialogueLines)
    }

    private static func applyHeaderLine(_ line: String, to metadata: inout MeetingMetadata) -> Bool {
        let separators = [":", "："]
        guard let separator = separators.compactMap({ line.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) else {
            return false
        }

        let rawKey = String(line[..<separator.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let value = String(line[separator.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawKey.isEmpty, !value.isEmpty else {
            return false
        }

        switch rawKey.lowercased() {
        case "room", "회의실", "방", "title", "meeting", "meeting room":
            metadata.room = value
            return true
        case "date", "time", "date/time", "datetime", "날짜", "시간", "날짜/시간", "일시":
            metadata.dateTime = value
            return true
        case "participants", "attendees", "참석자", "참여자":
            metadata.participants = splitParticipants(value)
            return true
        default:
            return false
        }
    }

    private static func parseDialogueLine(_ line: String, index: Int) -> DialogueLine? {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        for regex in dialoguePatterns {
            guard let match = regex.firstMatch(in: line, range: range), match.numberOfRanges == 4 else {
                continue
            }
            return DialogueLine(
                index: index,
                timestamp: substring(in: line, at: match.range(at: 1)),
                speaker: substring(in: line, at: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines),
                text: substring(in: line, at: match.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return nil
    }

    private static func applyUnlabeledHeaderLines(_ lines: [String], to metadata: inout MeetingMetadata) {
        guard !lines.isEmpty else {
            return
        }
        if metadata.room == nil, lines.indices.contains(0) {
            metadata.room = lines[0]
        }
        if metadata.dateTime == nil, lines.indices.contains(1) {
            metadata.dateTime = lines[1]
        }
        if metadata.participants.isEmpty, lines.indices.contains(2) {
            metadata.participants = splitParticipants(lines[2])
        }
    }

    private static func isSystem(_ speaker: String) -> Bool {
        let normalized = speaker.trimmingCharacters(in: CharacterSet(charactersIn: "[] ").union(.whitespacesAndNewlines))
        return normalized.caseInsensitiveCompare("SYSTEM") == .orderedSame
    }

    private static func substring(in line: String, at range: NSRange) -> String {
        guard let stringRange = Range(range, in: line) else {
            return ""
        }
        return String(line[stringRange])
    }

    private static func splitParticipants(_ value: String) -> [String] {
        value
            .split { $0 == "," || $0 == "、" || $0 == ";" }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

public enum MeetingTimestampFormatter {
    public static func display(_ timestamp: String, meetingDateTime: String?) -> String {
        let trimmed = timestamp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "-"
        }

        if let seconds = elapsedSeconds(from: trimmed) {
            return bracketedElapsed(seconds)
        }

        if let absoluteDate = isoDate(from: trimmed),
           let meetingStart = meetingStartDate(from: meetingDateTime) {
            let elapsed = max(0, Int(absoluteDate.timeIntervalSince(meetingStart).rounded()))
            return bracketedElapsed(elapsed)
        }

        return trimmed
    }

    public static func elapsedSeconds(from timestamp: String) -> Int? {
        var cleaned = timestamp.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("["), cleaned.hasSuffix("]"), cleaned.count >= 2 {
            cleaned = String(cleaned.dropFirst().dropLast())
        } else if cleaned.hasPrefix("("), cleaned.hasSuffix(")"), cleaned.count >= 2 {
            cleaned = String(cleaned.dropFirst().dropLast())
        }

        let parts = cleaned.split(separator: ":").compactMap { Int($0) }
        switch parts.count {
        case 2:
            return parts[0] * 60 + parts[1]
        case 3:
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        default:
            return nil
        }
    }

    private static func bracketedElapsed(_ totalSeconds: Int) -> String {
        let total = max(0, totalSeconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "[%02d:%02d:%02d]", hours, minutes, seconds)
        }
        return String(format: "[%02d:%02d]", minutes, seconds)
    }

    private static func isoDate(from value: String) -> Date? {
        let localWallClock = DateFormatter()
        localWallClock.locale = Locale(identifier: "en_US_POSIX")
        localWallClock.timeZone = TimeZone.current
        localWallClock.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        if let date = localWallClock.date(from: value) {
            return date
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        if let date = formatter.date(from: value) {
            return date
        }

        return ISO8601DateFormatter().date(from: value)
    }

    private static func meetingStartDate(from value: String?) -> Date? {
        guard let value, !value.isEmpty else {
            return nil
        }
        let formats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd'T'HH:mm:ss'Z'"
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone.current
            formatter.dateFormat = format
            if let date = formatter.date(from: value) {
                return date
            }
        }
        return isoDate(from: value)
    }
}
