import Foundation
import SomaMeetingsCore
import XCTest

final class CustomCommandLLMProviderTests: XCTestCase {
    func testExecutesCustomCommandWithStdinAndEnvironmentVariables() async throws {
        let command = """
        stdin=$(cat)
        printf '{"currentIssue":{"summary":"preset=%s model=%s len=%s","openQuestions":[]},"meetingSummary":{"overview":"정상 응답","keyPoints":[],"openQuestions":[]}}' "$MEETING_RESCUE_LLM_MODEL_PRESET" "$SOMA_MEETINGS_MODEL" "${#stdin}"
        """
        let provider = CustomCommandLLMProvider(
            command: command,
            modelPreset: "balanced",
            modelOverride: "gemini-2.5-flash",
            timeoutSeconds: 15,
            workingDirectoryURL: FileManager.default.temporaryDirectory
        )
        let request = AnalysisRequest(
            meetingID: "meeting-1",
            metadata: MeetingMetadata(room: "Test Room"),
            rawTranscript: "[00:10] Kim: 테스트 발화입니다.",
            reason: "manual"
        )

        let snapshot = try await provider.analyze(request)
        XCTAssertTrue(snapshot.currentIssue.summary.contains("preset=balanced"))
        XCTAssertTrue(snapshot.currentIssue.summary.contains("model=gemini-2.5-flash"))
        XCTAssertFalse(snapshot.currentIssue.summary.contains("len=0"))
        XCTAssertEqual(snapshot.meetingSummary.overview, "정상 응답")
    }

    func testThrowsOnNonZeroExitAndTimeout() async {
        let failingProvider = CustomCommandLLMProvider(command: "echo 'boom' >&2; exit 2", timeoutSeconds: 10)
        let request = AnalysisRequest(
            meetingID: "meeting-2",
            metadata: MeetingMetadata(),
            rawTranscript: "[00:10] Kim: 테스트"
        )

        do {
            _ = try await failingProvider.analyze(request)
            XCTFail("Expected processFailed error")
        } catch let error as LLMProviderError {
            XCTAssertEqual(error, .processFailed("boom"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let slowProvider = CustomCommandLLMProvider(command: "sleep 5", timeoutSeconds: 1)
        do {
            _ = try await slowProvider.analyze(request)
            XCTFail("Expected timedOut error")
        } catch let error as LLMProviderError {
            XCTAssertEqual(error, .timedOut(1))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testAppSettingsDefaultsAndOptInDecodingCompatibility() throws {
        let fresh = AppSettings()
        XCTAssertFalse(fresh.meetingIntelligenceEnabled)
        XCTAssertEqual(fresh.customCommand, "")

        let legacyConfiguredJSON = """
        {
          "automaticAnalysisEnabled": true,
          "autoShowOverlayOnMeetingStart": true,
          "customCommand": "python3 custom.py",
          "modelOverride": "",
          "modelPreset": "economy",
          "overlayOpacity": 0.95,
          "timeoutSeconds": 60
        }
        """
        let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: Data(legacyConfiguredJSON.utf8))
        XCTAssertTrue(decodedLegacy.meetingIntelligenceEnabled)

        let minimalJSON = "{}"
        let decodedMinimal = try JSONDecoder().decode(AppSettings.self, from: Data(minimalJSON.utf8))
        XCTAssertFalse(decodedMinimal.meetingIntelligenceEnabled)
    }

    func testSavesAndLoadsCachedMeetingSummaryPerFile() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("soma-meetings-cache-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = AppSettingsStore(rootURL: tempRoot)
        let firstURL = URL(fileURLWithPath: "/tmp/meeting-a.txt")
        let secondURL = URL(fileURLWithPath: "/tmp/meeting-b.txt")
        let snapshot = SummarySnapshot(
            currentIssue: CurrentIssue(summary: "캐시된 이슈", openQuestions: ["질문 1"]),
            meetingSummary: MeetingSummary(
                overview: "캐시된 전체 요약",
                keyPoints: [SummaryPoint(id: "kp-1", text: "핵심 1")],
                openQuestions: []
            ),
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let cache = CachedMeetingSummary(
            sourceFilePath: firstURL.path,
            isCompleted: true,
            analyzedCharacterCount: 1234,
            snapshot: snapshot,
            savedAt: Date(timeIntervalSince1970: 1_700_000_010)
        )

        try store.saveSummaryCache(cache, for: firstURL)

        let loaded = try XCTUnwrap(store.loadSummaryCache(for: firstURL))
        XCTAssertEqual(loaded, cache)
        XCTAssertEqual(loaded.cacheVersion, CachedMeetingSummary.currentCacheVersion)
        XCTAssertTrue(loaded.isCompleted)
        XCTAssertEqual(loaded.analyzedCharacterCount, 1234)
        XCTAssertNil(store.loadSummaryCache(for: secondURL))
    }

    func testLegacySummaryCacheWithoutVersionDecodesAsVersion1() throws {
        let legacyJSON = """
        {
          "analyzedCharacterCount": 900,
          "isCompleted": true,
          "savedAt": "2026-11-27T04:00:00Z",
          "snapshot": {
            "currentIssue": {"openQuestions": [], "summary": "부분 요약"},
            "generatedAt": "2026-11-27T04:00:00Z",
            "meetingSummary": {"keyPoints": [], "openQuestions": [], "overview": "부분"}
          },
          "sourceFilePath": "/tmp/legacy.txt"
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(CachedMeetingSummary.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.cacheVersion, 1)
        XCTAssertLessThan(decoded.cacheVersion, CachedMeetingSummary.currentCacheVersion)
    }

    func testFinalPromptIncludesBeginningMiddleAndEndOfLongTranscript() throws {
        var lines: [String] = []
        lines.append("[00:05] Kim: EARLY_AGENDA_MARKER 초기 목표 설정을 논의합니다.")
        for idx in 1...220 {
            let minute = idx / 4
            let second = (idx % 4) * 15
            let marker = idx == 110 ? "MIDDLE_AGENDA_MARKER " : ""
            lines.append(String(format: "[%02d:%02d] Lee: %@회의 진행 중 세부 논의 항목 %03d에 대한 충분한 길이의 설명입니다.", minute, second, marker, idx))
        }
        lines.append("[55:10] Park: FINAL_AGENDA_MARKER 최종 정리 및 다음 단계 확정합니다.")

        let transcript = lines.joined(separator: "\n")
        XCTAssertGreaterThan(transcript.count, 10_000)

        let prompt = try AnalysisPromptBuilder.buildPrompt(
            for: AnalysisRequest(
                meetingID: "long-meeting",
                metadata: MeetingMetadata(room: "Long Room"),
                rawTranscript: transcript,
                lastAnalyzedCharacterCount: 0,
                previousSnapshot: nil,
                reason: "final"
            )
        )

        XCTAssertTrue(prompt.contains("final_full"))
        XCTAssertTrue(prompt.contains("EARLY_AGENDA_MARKER"))
        XCTAssertTrue(prompt.contains("MIDDLE_AGENDA_MARKER"))
        XCTAssertTrue(prompt.contains("FINAL_AGENDA_MARKER"))
    }

    func testFinalPromptPreservesBalancedExcerptsBeyond120kCharacters() throws {
        let padding = String(repeating: "가나다라마바사아자차카타파하 ", count: 80)
        var lines: [String] = []
        lines.append("[00:01] Kim: HUGE_HEAD_MARKER 시작 안건입니다.")
        for idx in 1...130 {
            let prefix = idx == 65 ? "HUGE_MIDDLE_MARKER " : ""
            lines.append(String(format: "[%02d:00] Lee: %@%@", idx, prefix, padding))
        }
        lines.append("[131:00] Park: HUGE_TAIL_MARKER 마무리 안건입니다.")

        let transcript = lines.joined(separator: "\n")
        XCTAssertGreaterThan(transcript.count, 120_000)

        let prompt = try AnalysisPromptBuilder.buildPrompt(
            for: AnalysisRequest(
                meetingID: "huge-meeting",
                metadata: MeetingMetadata(room: "Huge Room"),
                rawTranscript: transcript,
                lastAnalyzedCharacterCount: 0,
                previousSnapshot: nil,
                reason: "final"
            )
        )

        XCTAssertTrue(prompt.contains("HUGE_HEAD_MARKER"))
        XCTAssertTrue(prompt.contains("HUGE_MIDDLE_MARKER"))
        XCTAssertTrue(prompt.contains("HUGE_TAIL_MARKER"))
        XCTAssertTrue(prompt.contains("중간 일부 생략"))
    }

    func testGeminiScriptDryRunSelectsHybridModels() throws {
        let scriptURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("scripts/gemini_meeting_intelligence.py")

        func runDryRun(reason: String, modelOverride: String = "") throws -> [String: Any] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = [scriptURL.path, "--dry-run"]
            process.currentDirectoryURL = FileManager.default.temporaryDirectory
            process.environment = [
                "PATH": "/usr/bin:/bin",
                "SOMA_MEETINGS_REASON": reason,
                "SOMA_MEETINGS_MODEL": modelOverride
            ]

            let inputPipe = Pipe()
            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardInput = inputPipe
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            try process.run()
            inputPipe.fileHandleForWriting.write(Data("회의록\nPayload:\n[00:10] Kim: 테스트".utf8))
            try inputPipe.fileHandleForWriting.close()
            process.waitUntilExit()

            let stdout = String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let stderr = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            XCTAssertEqual(process.terminationStatus, 0, "stderr: \(stderr)")
            return try XCTUnwrap(
                try JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any]
            )
        }

        let liveResult = try runDryRun(reason: "min-dialogue-lines")
        XCTAssertEqual(liveResult["model"] as? String, "gemini-3.5-flash-lite")
        XCTAssertEqual((liveResult["thinkingConfig"] as? [String: Any])?["thinkingLevel"] as? String, "MINIMAL")

        let finalResult = try runDryRun(reason: "final")
        XCTAssertEqual(finalResult["model"] as? String, "gemini-3.8-flash")
        XCTAssertEqual((finalResult["thinkingConfig"] as? [String: Any])?["thinkingLevel"] as? String, "LOW")

        let overrideResult = try runDryRun(reason: "final", modelOverride: "gemini-2.5-flash-lite")
        XCTAssertEqual(overrideResult["model"] as? String, "gemini-2.5-flash-lite")
        XCTAssertEqual((overrideResult["thinkingConfig"] as? [String: Any])?["thinkingBudget"] as? Int, 0)
    }
}
