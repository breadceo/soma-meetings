import Foundation

public struct EvidenceReference: Codable, Equatable, Sendable {
    public var timestamp: String
    public var speaker: String?
    public var excerpt: String

    public init(timestamp: String, speaker: String? = nil, excerpt: String = "") {
        self.timestamp = timestamp
        self.speaker = speaker
        self.excerpt = excerpt
    }

    private enum CodingKeys: String, CodingKey {
        case timestamp
        case speaker
        case excerpt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = (try? container.decode(String.self, forKey: .timestamp)) ?? ""
        speaker = try? container.decodeIfPresent(String.self, forKey: .speaker)
        excerpt = (try? container.decode(String.self, forKey: .excerpt)) ?? ""
    }
}

public struct SummaryPoint: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var evidence: [EvidenceReference]

    public init(id: String = UUID().uuidString, text: String, evidence: [EvidenceReference] = []) {
        self.id = id
        self.text = text
        self.evidence = evidence
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case text
        case evidence
    }

    public init(from decoder: Decoder) throws {
        if let singleValue = try? decoder.singleValueContainer(),
           let plainText = try? singleValue.decode(String.self) {
            self.id = UUID().uuidString
            self.text = plainText
            self.evidence = []
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedText = try container.decode(String.self, forKey: .text)
        let decodedID = (try? container.decode(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = (decodedID?.isEmpty == false) ? decodedID! : UUID().uuidString
        self.text = decodedText
        self.evidence = (try? container.decodeIfPresent([EvidenceReference].self, forKey: .evidence)) ?? []
    }
}

public struct CurrentIssue: Codable, Equatable, Sendable {
    public var summary: String
    public var openQuestions: [String]

    public init(summary: String = "", openQuestions: [String] = []) {
        self.summary = summary
        self.openQuestions = openQuestions
    }

    private enum CodingKeys: String, CodingKey {
        case summary
        case openQuestions
    }

    public init(from decoder: Decoder) throws {
        if let singleValue = try? decoder.singleValueContainer(),
           let plainText = try? singleValue.decode(String.self) {
            self.summary = plainText
            self.openQuestions = []
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.summary = (try? container.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        self.openQuestions = (try? container.decodeIfPresent([String].self, forKey: .openQuestions)) ?? []
    }

    public var isEmpty: Bool {
        summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && openQuestions.isEmpty
    }
}

public struct MeetingSummary: Codable, Equatable, Sendable {
    public var overview: String
    public var keyPoints: [SummaryPoint]
    public var openQuestions: [SummaryPoint]

    public init(
        overview: String = "",
        keyPoints: [SummaryPoint] = [],
        openQuestions: [SummaryPoint] = []
    ) {
        self.overview = overview
        self.keyPoints = keyPoints
        self.openQuestions = openQuestions
    }

    private enum CodingKeys: String, CodingKey {
        case overview
        case keyPoints
        case openQuestions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.overview = (try? container.decodeIfPresent(String.self, forKey: .overview)) ?? ""
        self.keyPoints = (try? container.decodeIfPresent([SummaryPoint].self, forKey: .keyPoints)) ?? []
        self.openQuestions = (try? container.decodeIfPresent([SummaryPoint].self, forKey: .openQuestions)) ?? []
    }

    public var isEmpty: Bool {
        overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && keyPoints.isEmpty
            && openQuestions.isEmpty
    }
}

public struct ActionItem: Codable, Equatable, Sendable {
    public var owners: [String]
    public var task: String
    public var due: String?

    public init(owners: [String], task: String, due: String? = nil) {
        self.owners = owners
        self.task = task
        self.due = due
    }
}

/// final/manual 전체 요약에만 붙는 회의록 필드. hipocampus 가 meeting-digest md 로 렌더한다.
public struct MeetingDigest: Codable, Equatable, Sendable {
    public var participants: [String]
    public var decisions: [String]
    public var actionItems: [ActionItem]
    public var keywords: [String]

    public init(participants: [String] = [], decisions: [String] = [], actionItems: [ActionItem] = [], keywords: [String] = []) {
        self.participants = participants
        self.decisions = decisions
        self.actionItems = actionItems
        self.keywords = keywords
    }
}

public struct SummarySnapshot: Codable, Equatable, Sendable {
    public var currentIssue: CurrentIssue
    public var meetingSummary: MeetingSummary
    public var digest: MeetingDigest?
    public var generatedAt: Date

    public init(
        currentIssue: CurrentIssue = CurrentIssue(),
        meetingSummary: MeetingSummary = MeetingSummary(),
        digest: MeetingDigest? = nil,
        generatedAt: Date = Date()
    ) {
        self.currentIssue = currentIssue
        self.meetingSummary = meetingSummary
        self.digest = digest
        self.generatedAt = generatedAt
    }

    public func merging(
        currentIssue incomingIssue: CurrentIssue?,
        meetingSummary incomingSummary: MeetingSummary?,
        digest incomingDigest: MeetingDigest? = nil,
        generatedAt: Date = Date()
    ) -> SummarySnapshot {
        SummarySnapshot(
            currentIssue: incomingIssue ?? currentIssue,
            meetingSummary: incomingSummary ?? meetingSummary,
            digest: incomingDigest,  // live 패치는 digest 를 버린다 — 회의 중 manual digest 가 최종본처럼 남지 않게
            generatedAt: generatedAt
        )
    }
}

public enum SummaryOutputDecoder {
    private struct Envelope: Decodable {
        var currentIssue: CurrentIssue?
        var meetingSummary: MeetingSummary?
        var digest: MeetingDigest?
    }

    public static func decode(output: String, previous: SummarySnapshot? = nil) throws -> SummarySnapshot {
        let jsonString = stripCodeFences(from: output)
        guard let data = jsonString.data(using: .utf8) else {
            throw LLMProviderError.invalidOutput("출력 인코딩이 올바르지 않습니다.")
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let envelope: Envelope
        do {
            envelope = try decoder.decode(Envelope.self, from: data)
        } catch {
            throw LLMProviderError.invalidOutput("JSON 형식을 해석할 수 없습니다.")
        }

        let resolvedIssue = envelope.currentIssue
        let resolvedSummary = envelope.meetingSummary

        if let previous {
            return previous.merging(
                currentIssue: resolvedIssue,
                meetingSummary: resolvedSummary,
                digest: envelope.digest,
                generatedAt: Date()
            )
        }

        let issue = resolvedIssue ?? CurrentIssue()
        let summary = resolvedSummary ?? MeetingSummary()
        if issue.isEmpty && summary.isEmpty {
            throw LLMProviderError.invalidOutput("요약 응답(currentIssue/meetingSummary)이 비어 있습니다.")
        }

        return SummarySnapshot(
            currentIssue: issue,
            meetingSummary: summary,
            digest: envelope.digest,
            generatedAt: Date()
        )
    }

    static func stripCodeFences(from rawOutput: String) -> String {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else {
            return trimmed
        }

        var lines = trimmed.components(separatedBy: .newlines)
        if let first = lines.first, first.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            lines.removeFirst()
        }
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            lines.removeLast()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
