import Foundation
import SomaMeetingsCore
import XCTest

final class MeetingDigestTests: XCTestCase {
    private func request(reason: String) -> AnalysisRequest {
        AnalysisRequest(
            meetingID: "m",
            metadata: MeetingMetadata(room: "R1", dateTime: "2026-12-01 09:46:22", participants: ["Ethan Kim(ethan@zigbang.com)"]),
            rawTranscript: "[00:01] Ethan Kim: 배포는 금요일에 합니다",
            reason: reason
        )
    }

    func testDigestInstructionsOnlyForFinalAndManual() throws {
        XCTAssertTrue(try AnalysisPromptBuilder.buildPrompt(for: request(reason: "final")).contains("\"digest\""))
        XCTAssertTrue(try AnalysisPromptBuilder.buildPrompt(for: request(reason: "manual")).contains("\"digest\""))
        XCTAssertFalse(try AnalysisPromptBuilder.buildPrompt(for: request(reason: "live")).contains("\"digest\""))
    }

    func testDecodesDigestAndKeepsItThroughCacheRoundTrip() throws {
        let raw = """
        {"currentIssue": {"summary": "s", "openQuestions": []},
         "meetingSummary": {"overview": "o", "keyPoints": [], "openQuestions": []},
         "digest": {"participants": ["Ethan Kim"], "decisions": ["금요일 배포"],
                    "actionItems": [{"owners": ["Ethan Kim"], "task": "배포 공지", "due": null}],
                    "keywords": ["배포"]}}
        """
        let snapshot = try SummaryOutputDecoder.decode(output: raw)
        XCTAssertEqual(snapshot.digest?.actionItems.first?.owners, ["Ethan Kim"])

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(SummarySnapshot.self, from: encoder.encode(snapshot))
        XCTAssertEqual(restored.digest, snapshot.digest)
    }

    func testLivePatchKeepsPreviousDigestAndOldCacheDecodesWithoutDigest() throws {
        let previous = SummarySnapshot(digest: MeetingDigest(participants: ["Ethan Kim"]))
        let merged = try SummaryOutputDecoder.decode(output: #"{"currentIssue": "새 논점"}"#, previous: previous)
        XCTAssertEqual(merged.digest?.participants, ["Ethan Kim"])

        let old = #"{"currentIssue": {"summary": "s", "openQuestions": []}, "meetingSummary": {"overview": "o", "keyPoints": [], "openQuestions": []}, "generatedAt": "2026-12-01T00:00:00Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertNil(try decoder.decode(SummarySnapshot.self, from: Data(old.utf8)).digest)
    }
}
