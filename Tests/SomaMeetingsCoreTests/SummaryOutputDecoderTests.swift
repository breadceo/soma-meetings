import Foundation
import SomaMeetingsCore
import XCTest

final class SummaryOutputDecoderTests: XCTestCase {
    func testDecodesFullMeetingRescueSchemaWithExtraFieldsAndCodeFences() throws {
        let raw = """
        ```json
        {
          "meetingType": "planning",
          "currentIssue": {
            "summary": "배포 일정 조율 중",
            "openQuestions": ["QA 인력 배정 여부"]
          },
          "meetingSummary": {
            "overview": "신규 기능 출시 일정을 논의했습니다.",
            "keyPoints": [
              {
                "id": "kp-1",
                "text": "다음 주 수요일 베타 배포",
                "evidence": [{"timestamp": "03:15", "speaker": "김철수", "excerpt": "수요일에 베타 나갑시다"}]
              }
            ],
            "openQuestions": [
              {
                "id": "oq-1",
                "text": "푸시 알림 문구 확정 필요",
                "evidence": [{"timestamp": "04:10", "speaker": "이영희", "excerpt": "문구는 아직 미정이에요"}]
              }
            ]
          },
          "topicTimeline": [],
          "decisionCandidates": [],
          "actionItemCandidates": [],
          "risksOrNotes": []
        }
        ```
        """

        let snapshot = try SummaryOutputDecoder.decode(output: raw)
        XCTAssertEqual(snapshot.currentIssue.summary, "배포 일정 조율 중")
        XCTAssertEqual(snapshot.currentIssue.openQuestions, ["QA 인력 배정 여부"])
        XCTAssertEqual(snapshot.meetingSummary.overview, "신규 기능 출시 일정을 논의했습니다.")
        XCTAssertEqual(snapshot.meetingSummary.keyPoints.count, 1)
        XCTAssertEqual(snapshot.meetingSummary.keyPoints[0].evidence.first?.timestamp, "03:15")
        XCTAssertEqual(snapshot.meetingSummary.openQuestions.count, 1)
    }

    func testMergesPartialPatchOntoPreviousSnapshotAndSupportsStringPoints() throws {
        let previous = SummarySnapshot(
            currentIssue: CurrentIssue(summary: "이전 이슈", openQuestions: []),
            meetingSummary: MeetingSummary(overview: "이전 요약", keyPoints: [SummaryPoint(id: "1", text: "기존 포인트")], openQuestions: [])
        )

        let patchJSON = """
        {
          "currentIssue": "새로운 핵심 논점",
          "meetingSummary": null
        }
        """

        let merged = try SummaryOutputDecoder.decode(output: patchJSON, previous: previous)
        XCTAssertEqual(merged.currentIssue.summary, "새로운 핵심 논점")
        XCTAssertEqual(merged.meetingSummary.overview, "이전 요약")
        XCTAssertEqual(merged.meetingSummary.keyPoints.first?.text, "기존 포인트")
    }

    func testThrowsOnInvalidOrEmptyPayloadWithoutPrevious() {
        XCTAssertThrowsError(try SummaryOutputDecoder.decode(output: "not json"))
        XCTAssertThrowsError(try SummaryOutputDecoder.decode(output: "{}"))
    }
}
