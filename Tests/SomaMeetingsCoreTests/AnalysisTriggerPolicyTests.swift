import Foundation
import SomaMeetingsCore
import XCTest

final class AnalysisTriggerPolicyTests: XCTestCase {
    func testRespectsInitialGateAndTrivialDialogueFilter() {
        let policy = AnalysisTriggerPolicy(
            configuration: .init(
                minNewDialogueLines: 3,
                minNewTranscriptCharacters: 200,
                minBatchWaitSeconds: 30,
                maxBatchWaitSeconds: 120,
                minimumMeetingElapsedSeconds: 45
            )
        )
        let now = Date()

        let early = policy.evaluate(
            rawTranscript: "[00:10] A: 오늘 배포 일정 논의합시다.",
            lastAnalyzedCharacterCount: 0,
            latestTranscriptElapsedSeconds: 10,
            now: now,
            lastAutomaticAnalysisAt: nil
        )
        XCTAssertEqual(early, .wait(reason: "initial-meeting-gate"))

        let trivial = policy.evaluate(
            rawTranscript: "[00:50] A: 네\n[00:52] B: 좋아요",
            lastAnalyzedCharacterCount: 0,
            latestTranscriptElapsedSeconds: 52,
            now: now,
            lastAutomaticAnalysisAt: nil
        )
        XCTAssertEqual(trivial, .skip(reason: "low-value-dialogue"))
    }

    func testTriggersOnMeaningfulLineThresholdOrMaxWaitFlush() {
        let policy = AnalysisTriggerPolicy(
            configuration: .init(
                minNewDialogueLines: 3,
                minNewTranscriptCharacters: 500,
                minBatchWaitSeconds: 30,
                maxBatchWaitSeconds: 90,
                minimumMeetingElapsedSeconds: 45
            )
        )
        let now = Date()
        let lines = """
        [01:00] A: 서버 마이그레이션 일정을 확정해야 합니다.
        [01:05] B: 다음 주 화요일 새벽 점검 시간으로 잡을까요?
        [01:10] A: 좋습니다. 공지 문안도 오늘 작성합시다.
        """

        let byLines = policy.evaluate(
            rawTranscript: lines,
            lastAnalyzedCharacterCount: 0,
            latestTranscriptElapsedSeconds: 70,
            now: now,
            lastAutomaticAnalysisAt: now.addingTimeInterval(-40)
        )
        XCTAssertEqual(byLines, .run(reason: "min-dialogue-lines"))

        let flush = policy.evaluate(
            rawTranscript: "[01:20] A: 배포 전 체크리스트 마지막으로 확인 부탁드립니다.",
            lastAnalyzedCharacterCount: 0,
            latestTranscriptElapsedSeconds: 80,
            now: now,
            lastAutomaticAnalysisAt: now.addingTimeInterval(-95)
        )
        XCTAssertEqual(flush, .run(reason: "max-wait-flush"))
    }
}
