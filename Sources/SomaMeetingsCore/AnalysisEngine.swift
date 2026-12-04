import Foundation

public struct AnalysisRequest: Equatable, Sendable {
    public var meetingID: String
    public var metadata: MeetingMetadata
    public var rawTranscript: String
    public var lastAnalyzedCharacterCount: Int
    public var previousSnapshot: SummarySnapshot?
    public var reason: String

    public init(
        meetingID: String,
        metadata: MeetingMetadata,
        rawTranscript: String,
        lastAnalyzedCharacterCount: Int = 0,
        previousSnapshot: SummarySnapshot? = nil,
        reason: String = "manual"
    ) {
        self.meetingID = meetingID
        self.metadata = metadata
        self.rawTranscript = rawTranscript
        self.lastAnalyzedCharacterCount = lastAnalyzedCharacterCount
        self.previousSnapshot = previousSnapshot
        self.reason = reason
    }
}

public enum LLMProviderError: Error, LocalizedError, Equatable, Sendable {
    case missingCustomCommand
    case invalidOutput(String)
    case processFailed(String)
    case timedOut(Int)

    public var errorDescription: String? {
        switch self {
        case .missingCustomCommand:
            return "Custom Command가 설정되어 있지 않습니다."
        case .invalidOutput(let detail):
            return "LLM 출력을 요약 JSON으로 해석하지 못했습니다: \(detail)"
        case .processFailed(let message):
            return message
        case .timedOut(let seconds):
            return "LLM 실행 시간이 초과되었습니다 (\(seconds)초)."
        }
    }
}

public protocol LLMProvider: Sendable {
    func analyze(_ request: AnalysisRequest) async throws -> SummarySnapshot
}

public struct AnalysisTriggerPolicy: Equatable, Sendable {
    private static let softGateBypassMultiplier = 1.5

    public struct Configuration: Equatable, Sendable {
        public var minNewDialogueLines: Int
        public var minNewTranscriptCharacters: Int
        public var minBatchWaitSeconds: Int
        public var maxBatchWaitSeconds: Int
        public var minimumMeetingElapsedSeconds: Int

        public init(
            minNewDialogueLines: Int = 6,
            minNewTranscriptCharacters: Int = 600,
            minBatchWaitSeconds: Int = 30,
            maxBatchWaitSeconds: Int = 120,
            minimumMeetingElapsedSeconds: Int = 45
        ) {
            self.minNewDialogueLines = max(1, minNewDialogueLines)
            self.minNewTranscriptCharacters = max(1, minNewTranscriptCharacters)
            self.minBatchWaitSeconds = max(1, minBatchWaitSeconds)
            self.maxBatchWaitSeconds = max(self.minBatchWaitSeconds, maxBatchWaitSeconds)
            self.minimumMeetingElapsedSeconds = max(0, minimumMeetingElapsedSeconds)
        }
    }

    public enum Decision: Equatable, Sendable {
        case run(reason: String)
        case skip(reason: String)
        case wait(reason: String)
    }

    public var configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    public func evaluate(
        rawTranscript: String,
        lastAnalyzedCharacterCount: Int,
        latestTranscriptElapsedSeconds: Int,
        now: Date,
        lastAutomaticAnalysisAt: Date?
    ) -> Decision {
        guard latestTranscriptElapsedSeconds >= configuration.minimumMeetingElapsedSeconds else {
            return .wait(reason: "initial-meeting-gate")
        }

        let sourceCount = rawTranscript.count
        let startCount = min(max(0, lastAnalyzedCharacterCount), sourceCount)
        guard startCount < sourceCount else {
            return .wait(reason: "no-new-transcript")
        }

        let newTranscript = transcriptSlice(rawTranscript, from: startCount, to: sourceCount)
        let dialogueLines = TranscriptParser.parse(newTranscript).dialogueLines
        guard !dialogueLines.isEmpty else {
            return .skip(reason: "system-only")
        }

        let meaningfulLines = dialogueLines.filter(Self.isMeaningfulDialogueLine)
        if meaningfulLines.isEmpty, dialogueLines.count <= 2 {
            return .skip(reason: "low-value-dialogue")
        }

        let newCharacterCount = sourceCount - startCount
        let elapsedSinceLastAttempt = lastAutomaticAnalysisAt.map { now.timeIntervalSince($0) }
        if let elapsedSinceLastAttempt,
           elapsedSinceLastAttempt < TimeInterval(configuration.minBatchWaitSeconds),
           !shouldBypassMinimumWait(
               meaningfulLineCount: meaningfulLines.count,
               newCharacterCount: newCharacterCount
           ) {
            return .wait(reason: "min-batch-wait")
        }

        if meaningfulLines.count >= configuration.minNewDialogueLines {
            return .run(reason: "min-dialogue-lines")
        }

        if newCharacterCount >= configuration.minNewTranscriptCharacters {
            return .run(reason: "min-transcript-characters")
        }

        if let elapsedSinceLastAttempt,
           elapsedSinceLastAttempt >= TimeInterval(configuration.maxBatchWaitSeconds),
           !meaningfulLines.isEmpty {
            return .run(reason: "max-wait-flush")
        }

        return .wait(reason: "batch-threshold-not-reached")
    }

    private func shouldBypassMinimumWait(meaningfulLineCount: Int, newCharacterCount: Int) -> Bool {
        let lineBypass = Int(ceil(Double(configuration.minNewDialogueLines) * Self.softGateBypassMultiplier))
        let charBypass = Int(ceil(Double(configuration.minNewTranscriptCharacters) * Self.softGateBypassMultiplier))
        return meaningfulLineCount >= lineBypass || newCharacterCount >= charBypass
    }

    private static func isMeaningfulDialogueLine(_ line: DialogueLine) -> Bool {
        let normalized = line.text.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !normalized.isEmpty else {
            return false
        }
        if normalized.count >= 8 {
            return true
        }
        if trivialUtterances.contains(normalized) {
            return false
        }
        return meaningfulKeywords.contains { normalized.contains($0) }
    }

    private static let trivialUtterances: Set<String> = [
        "네", "넵", "예", "응", "어", "음", "아", "오", "맞아요", "좋아요", "감사합니다", "고맙습니다",
        "잠시만요", "안녕하세요", "수고하셨습니다", "ok", "okay", "yes", "no", "thanks", "thankyou"
    ]

    private static let meaningfulKeywords: [String] = [
        "결정", "진행", "필요", "일정", "담당", "액션", "이슈", "문제", "공유", "확인",
        "자료", "운영", "출시", "개발", "배포", "마케팅", "정책", "계획", "리스크"
    ]

    private func transcriptSlice(_ text: String, from startOffset: Int, to endOffset: Int) -> String {
        let sourceCount = text.count
        let lower = min(max(0, startOffset), sourceCount)
        let upper = min(max(lower, endOffset), sourceCount)
        let startIndex = text.index(text.startIndex, offsetBy: lower)
        let endIndex = text.index(text.startIndex, offsetBy: upper)
        return String(text[startIndex..<endIndex])
    }
}

public enum AnalysisPromptBuilder {
    private static let maxFullMeetingTranscriptCharacters = 120_000
    private static let maxInitialTranscriptCharacters = 24_000
    private static let maxNewTranscriptCharacters = 3_200
    private static let recentTranscriptContextCharacters = 500

    private struct PromptPayload: Encodable {
        var meetingMetadata: MeetingMetadata
        var transcriptContext: TranscriptContext
        var previousAnalysisSnapshot: SummarySnapshot?
        var reason: String
    }

    private struct TranscriptContext: Encodable {
        var mode: String
        var fullTranscript: String?
        var newTranscriptChunk: String?
        var recentTranscriptContext: String?
        var rawTranscriptCharacterCount: Int
        var lastAnalyzedTranscriptCharacterCount: Int
    }

    public static func buildPrompt(for request: AnalysisRequest) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let context = makeTranscriptContext(for: request)
        let payload = PromptPayload(
            meetingMetadata: request.metadata,
            transcriptContext: context,
            previousAnalysisSnapshot: request.previousSnapshot,
            reason: request.reason
        )
        let payloadData = try encoder.encode(payload)
        let payloadJSON = String(data: payloadData, encoding: .utf8) ?? "{}"

        return """
        당신은 실시간 회의 요약 assistant입니다. 모든 사용자-facing 응답은 한글로 간결하게 작성하세요.

        아래 Payload만 근거로 순수 JSON 객체 하나만 반환하세요. 마크다운 코드펜스나 부가 설명은 넣지 마세요.
        반환 형식:
        {
          "currentIssue": {
            "summary": "현재 또는 마지막 시점에 논의 중인 핵심 이슈 1~3문장",
            "openQuestions": ["현재 시점의 짧은 미해결 쟁점"]
          },
          "meetingSummary": {
            "overview": "회의 시작부터 끝까지 전체를 아우르는 핵심 요약 2~4문장",
            "keyPoints": [
              {
                "id": "kp-1",
                "text": "핵심 포인트",
                "evidence": [{"timestamp": "04:13", "speaker": "발화자", "excerpt": "짧은 원문 발화"}]
              }
            ],
            "openQuestions": [
              {
                "id": "oq-1",
                "text": "남은 질문 또는 미정 사항",
                "evidence": [{"timestamp": "05:02", "speaker": "발화자", "excerpt": "짧은 원문 발화"}]
              }
            ]
          }
        }

        규칙:
        - transcriptContext.mode가 final_full 또는 manual_full이면 fullTranscript에 회의 전체가 들어 있습니다. 마지막 구간만 요약하지 말고, 회의 초반·중반·후반에 논의된 모든 주요 안건과 결론을 균형 있게 종합해 meetingSummary를 새로 작성하세요.
        - transcriptContext.mode가 incremental이면 meetingSummary는 회의 전체 누적 요약입니다. previousAnalysisSnapshot.meetingSummary의 기존 핵심 내용을 버리지 말고 유지·통합하면서 newTranscriptChunk의 새 논점을 반영하세요. 반면 currentIssue는 가장 최근 논의 초점으로 갱신하세요.
        - keyPoints와 openQuestions는 각각 최대 5개로 핵심만 남기세요.
        - evidence.timestamp는 원문의 경과 시간(예: "04:13")을 그대로 사용하세요.
        - 확실하지 않은 내용은 단정하지 말고 openQuestions에 남기세요.
        \(isFullWrapUp(request) ? digestInstructions : "")
        Payload:
        \(payloadJSON)
        """
    }

    private static func isFullWrapUp(_ request: AnalysisRequest) -> Bool {
        request.reason == "final" || request.reason == "manual"
    }

    // final/manual 에서만 요구한다 — live 증분 프롬프트·응답 토큰은 늘리지 않는다.
    private static let digestInstructions = """

    final_full·manual_full 모드에서는 최상위에 "digest" 객체를 반드시 추가하세요:
    "digest": {
      "participants": ["실제로 발화한 사람 이름"],
      "decisions": ["명시적으로 합의된 결정"],
      "actionItems": [{"owners": ["담당자 이름"], "task": "할 일", "due": "언급된 기한 또는 null"}],
      "keywords": ["핵심 키워드"]
    }
    digest 규칙:
    - participants·owners는 fullTranscript의 "[mm:ss] 발화자:" 표기 그대로 쓰세요(예: "Ethan Kim"). 이메일·직함·괄호·굵게 표시를 붙이지 마세요.
    - participants에는 한 번이라도 발화한 사람만 넣으세요. meetingMetadata.participants는 참석자 명단일 뿐입니다.
    - decisions는 회의에서 명시적으로 합의된 것만 넣고 추론하지 마세요. 없으면 빈 배열입니다.
    - actionItems에는 남에게 명시적으로 배정된 일과, 발화자가 스스로 하겠다고 말한 일("~할 예정입니다", "~해 보겠습니다")을 모두 넣고 그 발화자를 owner로 쓰세요. 이미 끝낸 일·추측은 넣지 마세요. 서로 다른 일은 합치지 말고 한 항목에 할 일 하나만 쓰세요.
    - task에는 콜론(:)을 쓰지 마세요.

    """

    private static func makeTranscriptContext(for request: AnalysisRequest) -> TranscriptContext {
        let rawTranscript = request.rawTranscript
        let rawCount = rawTranscript.count
        let clampedCount = min(max(0, request.lastAnalyzedCharacterCount), rawCount)
        if isFullWrapUp(request) {
            let formatted = formattedDialogueText(from: rawTranscript)
            let fullTranscript = balancedExcerpt(from: formatted, limit: maxFullMeetingTranscriptCharacters)
            return TranscriptContext(
                mode: request.reason == "final" ? "final_full" : "manual_full",
                fullTranscript: fullTranscript,
                newTranscriptChunk: nil,
                recentTranscriptContext: nil,
                rawTranscriptCharacterCount: rawCount,
                lastAnalyzedTranscriptCharacterCount: 0
            )
        }

        if clampedCount == 0 {
            let formatted = formattedDialogueText(from: rawTranscript)
            let capped = balancedExcerpt(from: formatted, limit: maxInitialTranscriptCharacters)
            return TranscriptContext(
                mode: "initial",
                fullTranscript: capped,
                newTranscriptChunk: nil,
                recentTranscriptContext: nil,
                rawTranscriptCharacterCount: rawCount,
                lastAnalyzedTranscriptCharacterCount: 0
            )
        }

        let analyzedIndex = rawTranscript.index(rawTranscript.startIndex, offsetBy: clampedCount)
        let previous = formattedDialogueText(from: String(rawTranscript[..<analyzedIndex]))
        let newChunk = formattedDialogueText(from: String(rawTranscript[analyzedIndex...]))
        return TranscriptContext(
            mode: newChunk.isEmpty ? "refresh" : "incremental",
            fullTranscript: nil,
            newTranscriptChunk: newChunk.isEmpty ? nil : String(newChunk.suffix(maxNewTranscriptCharacters)),
            recentTranscriptContext: previous.isEmpty ? nil : String(previous.suffix(recentTranscriptContextCharacters)),
            rawTranscriptCharacterCount: rawCount,
            lastAnalyzedTranscriptCharacterCount: clampedCount
        )
    }

    private static func formattedDialogueText(from rawText: String) -> String {
        let lines = TranscriptParser.parse(rawText).dialogueLines
        guard !lines.isEmpty else {
            return rawText
        }
        return lines
            .map { "[\($0.timestamp)] \($0.speaker): \($0.text)" }
            .joined(separator: "\n")
    }

    private static func balancedExcerpt(from text: String, limit: Int) -> String {
        guard text.count > limit, limit > 120 else {
            return text
        }

        let separator = "\n... [중간 일부 생략] ...\n"
        let budget = max(90, limit - (separator.count * 2))
        let headCount = Int(Double(budget) * 0.35)
        let middleCount = Int(Double(budget) * 0.30)
        let tailCount = max(1, budget - headCount - middleCount)

        let head = String(text.prefix(headCount))
        let tail = String(text.suffix(tailCount))
        let middleCenterOffset = text.count / 2
        let middleStartOffset = max(headCount, middleCenterOffset - (middleCount / 2))
        let middleEndOffset = min(text.count - tailCount, middleStartOffset + middleCount)

        guard middleEndOffset > middleStartOffset else {
            return head + separator + tail
        }

        let startIndex = text.index(text.startIndex, offsetBy: middleStartOffset)
        let endIndex = text.index(text.startIndex, offsetBy: middleEndOffset)
        let middle = String(text[startIndex..<endIndex])
        return head + separator + middle + separator + tail
    }
}

public struct CustomCommandLLMProvider: LLMProvider {
    private let command: String
    private let modelPreset: String
    private let modelOverride: String
    private let timeoutSeconds: Int
    private let workingDirectoryURL: URL

    public init(
        command: String,
        modelPreset: String = "economy",
        modelOverride: String = "",
        timeoutSeconds: Int = 60,
        workingDirectoryURL: URL = FileManager.default.temporaryDirectory
    ) {
        self.command = command
        self.modelPreset = modelPreset
        self.modelOverride = modelOverride
        self.timeoutSeconds = max(1, timeoutSeconds)
        self.workingDirectoryURL = workingDirectoryURL
    }

    public func analyze(_ request: AnalysisRequest) async throws -> SummarySnapshot {
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCommand.isEmpty else {
            throw LLMProviderError.missingCustomCommand
        }

        let prompt = try AnalysisPromptBuilder.buildPrompt(for: request)
        let environment = Self.environment(
            modelPreset: modelPreset,
            modelOverride: modelOverride,
            reason: request.reason
        )
        let output = try await ProcessRunner.run(
            command: trimmedCommand,
            environment: environment,
            standardInput: prompt,
            timeoutSeconds: timeoutSeconds,
            workingDirectoryURL: workingDirectoryURL
        )
        return try SummaryOutputDecoder.decode(output: output, previous: request.previousSnapshot)
    }

    public static func environment(
        modelPreset: String,
        modelOverride: String,
        reason: String
    ) -> [String: String] {
        let resolvedModel = modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        return [
            "MEETING_RESCUE_LLM_MODEL_PRESET": modelPreset,
            "MEETING_RESCUE_LLM_MODEL": resolvedModel,
            "SOMA_MEETINGS_MODEL_PRESET": modelPreset,
            "SOMA_MEETINGS_MODEL": resolvedModel,
            "SOMA_MEETINGS_REASON": reason,
            "PATH": augmentedSearchPath()
        ]
    }

    private static func augmentedSearchPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let existing = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let fallbacks = [
            "\(home)/.local/bin",
            "\(home)/.local/share/mise/shims",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        var seen = Set<String>()
        return (existing.split(separator: ":").map(String.init) + fallbacks)
            .filter { path in
                guard !path.isEmpty, !seen.contains(path) else {
                    return false
                }
                seen.insert(path)
                return true
            }
            .joined(separator: ":")
    }
}

private enum ProcessRunner {
    static func run(
        command: String,
        environment: [String: String],
        standardInput: String,
        timeoutSeconds: Int,
        workingDirectoryURL: URL
    ) async throws -> String {
        let runner = Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", command]
            process.currentDirectoryURL = workingDirectoryURL
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }

            let inputPipe = Pipe()
            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardInput = inputPipe
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            try process.run()

            let stdoutTask = Task.detached(priority: .utility) {
                outputPipe.fileHandleForReading.readDataToEndOfFile()
            }
            let stderrTask = Task.detached(priority: .utility) {
                errorPipe.fileHandleForReading.readDataToEndOfFile()
            }

            let inputData = Data(standardInput.utf8)
            inputPipe.fileHandleForWriting.write(inputData)
            try? inputPipe.fileHandleForWriting.close()

            let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
            while process.isRunning {
                if Task.isCancelled {
                    process.terminate()
                    throw CancellationError()
                }
                if Date() >= deadline {
                    process.terminate()
                    throw LLMProviderError.timedOut(timeoutSeconds)
                }
                try await Task.sleep(nanoseconds: 50_000_000)
            }

            let stdoutData = await stdoutTask.value
            let stderrData = await stderrTask.value
            let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
            let stderr = String(data: stderrData, encoding: .utf8) ?? ""

            guard process.terminationStatus == 0 else {
                let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                    : stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw LLMProviderError.processFailed(
                    message.isEmpty ? "Command exited with status \(process.terminationStatus)" : message
                )
            }

            return stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return try await withTaskCancellationHandler {
            try await runner.value
        } onCancel: {
            runner.cancel()
        }
    }
}

public enum AnalysisRunOutcome: Equatable, Sendable {
    case success(SummarySnapshot)
    case skippedAlreadyRunning
    case staleIgnored
    case failure(previous: SummarySnapshot?, message: String)
}

public actor AnalysisScheduler {
    private var runningMeetingIDs: Set<String> = []
    private var activeMeetingID: String?
    private var latestSnapshots: [String: SummarySnapshot] = [:]

    public init() {}

    public func setActiveMeetingID(_ meetingID: String?) {
        activeMeetingID = meetingID
    }

    public func seedSnapshot(_ snapshot: SummarySnapshot?, for meetingID: String) {
        latestSnapshots[meetingID] = snapshot
    }

    public func runIfIdle(request: AnalysisRequest, provider: any LLMProvider) async -> AnalysisRunOutcome {
        guard !runningMeetingIDs.contains(request.meetingID) else {
            return .skippedAlreadyRunning
        }

        runningMeetingIDs.insert(request.meetingID)
        defer {
            runningMeetingIDs.remove(request.meetingID)
        }

        do {
            let snapshot = try await provider.analyze(request)
            guard activeMeetingID == nil || activeMeetingID == request.meetingID else {
                return .staleIgnored
            }
            latestSnapshots[request.meetingID] = snapshot
            return .success(snapshot)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return .failure(previous: latestSnapshots[request.meetingID], message: message)
        }
    }
}
