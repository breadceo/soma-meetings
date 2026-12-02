import Foundation
import SomaMeetingsCore
import XCTest

final class MeetingStartDetectorTests: XCTestCase {
    func testCompletedBaselineStaysIdleUntilNewUncompletedFileAppears() {
        var detector = MeetingStartDetector()
        let now = Date()
        let oldURL = URL(fileURLWithPath: "/tmp/old.txt")
        let newURL = URL(fileURLWithPath: "/tmp/new.txt")

        let prime = detector.primeBaseline(
            latest: TranscriptFileCandidate(url: oldURL, modificationDate: now, fileSize: 100),
            isCompleted: true,
            now: now
        )
        XCTAssertEqual(prime, .none)

        let sameIdle = detector.evaluate(
            latest: TranscriptFileCandidate(url: oldURL, modificationDate: now, fileSize: 100),
            isCompleted: true
        )
        XCTAssertEqual(sameIdle, .none)

        let started = detector.evaluate(
            latest: TranscriptFileCandidate(url: newURL, modificationDate: now.addingTimeInterval(2), fileSize: 50),
            isCompleted: false
        )
        XCTAssertEqual(started, .meetingStarted(newURL))
    }

    func testAppendedBytesOnIdleUncompletedFileStartsMeetingAndEndMarkerEndsIt() {
        var detector = MeetingStartDetector()
        let oldTime = Date().addingTimeInterval(-600)
        let fileURL = URL(fileURLWithPath: "/tmp/live.txt")

        let prime = detector.primeBaseline(
            latest: TranscriptFileCandidate(url: fileURL, modificationDate: oldTime, fileSize: 100),
            isCompleted: false,
            now: Date(),
            recentThresholdSeconds: 120
        )
        XCTAssertEqual(prime, .none)

        let started = detector.evaluate(
            latest: TranscriptFileCandidate(url: fileURL, modificationDate: Date(), fileSize: 160),
            isCompleted: false
        )
        XCTAssertEqual(started, .meetingStarted(fileURL))

        let appended = detector.evaluate(
            latest: TranscriptFileCandidate(url: fileURL, modificationDate: Date().addingTimeInterval(1), fileSize: 220),
            isCompleted: false
        )
        XCTAssertEqual(appended, .transcriptAppended(fileURL))

        let ended = detector.evaluate(
            latest: TranscriptFileCandidate(url: fileURL, modificationDate: Date().addingTimeInterval(2), fileSize: 260),
            isCompleted: true
        )
        XCTAssertEqual(ended, .meetingEnded(fileURL))
        XCTAssertNil(detector.activeURL)
    }

    func testRecentlyModifiedUncompletedFileTriggersStartOnLaunch() {
        var detector = MeetingStartDetector()
        let now = Date()
        let url = URL(fileURLWithPath: "/tmp/ongoing.txt")

        let event = detector.primeBaseline(
            latest: TranscriptFileCandidate(url: url, modificationDate: now.addingTimeInterval(-30), fileSize: 200),
            isCompleted: false,
            now: now,
            recentThresholdSeconds: 120
        )
        XCTAssertEqual(event, .meetingStarted(url))
        XCTAssertEqual(detector.activeURL, url)
    }
}
