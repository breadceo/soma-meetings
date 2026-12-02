import Foundation
import SomaMeetingsCore
import XCTest

final class TranscriptParserTests: XCTestCase {
    func testParsesUnlabeledHeadersAndDialogueLinesFilteringSystem() {
        let raw = """
        제품 주간 회의
        2026-11-27 10:00:00
        김철수, 이영희
        ############################################################

        [00:00][SYSTEM] 대화 기록 시작됨
        [00:00] SYSTEM: 무시되어야 함
        [00:05] 김철수: 오늘 안건부터 정리하겠습니다.
        [00:12] 이영희: 네, 일정 확인이 필요합니다.
        """

        let parsed = TranscriptParser.parse(raw)
        XCTAssertEqual(parsed.metadata.room, "제품 주간 회의")
        XCTAssertEqual(parsed.metadata.dateTime, "2026-11-27 10:00:00")
        XCTAssertEqual(parsed.metadata.participants, ["김철수", "이영희"])
        XCTAssertEqual(parsed.dialogueLines.count, 2)
        XCTAssertEqual(parsed.dialogueLines[0].timestamp, "00:05")
        XCTAssertEqual(parsed.dialogueLines[0].speaker, "김철수")
        XCTAssertEqual(parsed.dialogueLines[1].text, "네, 일정 확인이 필요합니다.")
        XCTAssertFalse(TranscriptParser.containsEndMarker(raw))
    }

    func testDetectsEndMarkersAndAlternativeTimestampFormats() {
        let raw = """
        Room: Sync
        Date: 2026-11-27 11:00:00
        Participants: Alice; Bob
        (01:02) Alice: Let's review the release.
        01:05:10 Bob: Looks good.
        [SYSTEM] Chat Logs has been ended
        """

        let parsed = TranscriptParser.parse(raw)
        XCTAssertEqual(parsed.metadata.displayTitle, "Sync")
        XCTAssertEqual(parsed.metadata.participants, ["Alice", "Bob"])
        XCTAssertEqual(parsed.dialogueLines.count, 2)
        XCTAssertEqual(MeetingTimestampFormatter.display("01:02", meetingDateTime: nil), "[01:02]")
        XCTAssertEqual(MeetingTimestampFormatter.elapsedSeconds(from: "[01:05:10]"), 3910)
        XCTAssertTrue(TranscriptParser.containsEndMarker(raw))
        XCTAssertTrue(TranscriptParser.containsEndMarker("[SYSTEM] 대화 기록 종료"))
    }

    func testDecodesUTF16AndUTF8Data() {
        let original = "[00:05] 김철수: UTF16 테스트"
        let utf16Data = original.data(using: .utf16LittleEndian)!
        let decoded = TranscriptTextDecoder.decode(utf16Data)
        XCTAssertEqual(decoded, original)

        let utf8Data = Data(original.utf8)
        XCTAssertEqual(TranscriptTextDecoder.decode(utf8Data), original)
    }
}
