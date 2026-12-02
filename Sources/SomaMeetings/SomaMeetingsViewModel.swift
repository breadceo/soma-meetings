import AppKit
import Foundation
import SomaMeetingsCore
import SwiftUI

@MainActor
public final class SomaMeetingsViewModel: ObservableObject {
    @Published public var selectedFolderURL: URL?
    @Published public private(set) var detectedSomaFolderURL: URL?
    @Published public private(set) var activeTranscriptURL: URL?
    @Published public private(set) var metadata = MeetingMetadata()
    @Published public private(set) var dialogueLines: [DialogueLine] = []
    @Published public private(set) var isMeetingLive = false
    @Published public private(set) var isMeetingCompleted = false
    @Published public private(set) var summarySnapshot: SummarySnapshot?
    @Published public private(set) var isAnalyzing = false
    @Published public private(set) var lastAnalysisAt: Date?
    @Published public private(set) var analysisErrorMessage: String?
    @Published public private(set) var statusMessage = "감시할 transcript 폴더를 선택해 주세요."
    @Published public var isOverlayVisible = false
    @Published public var settings: AppSettings

    public var onRequestShowOverlay: (() -> Void)?
    public var onRequestHideOverlay: (() -> Void)?
    public var onOverlayOpacityChanged: ((Double) -> Void)?
    public var onMeetingIntelligenceToggled: ((Bool) -> Void)?

    private let settingsStore: AppSettingsStore
    private let scheduler = AnalysisScheduler()
    private let cleanupBox = CleanupBox()
    private var startDetector = MeetingStartDetector()
    private var analysisTask: Task<Void, Never>?

    private var rawTranscript = ""
    private var rawReadOffset: UInt64 = 0
    private var lastAnalyzedCharacterCount = 0
    private var lastAutomaticAnalysisAt: Date?
    private var finalAnalysisTriggeredMeetingID: String?

    private final class CleanupBox: @unchecked Sendable {
        private let lock = NSLock()
        private var scanTask: Task<Void, Never>?
        private var securityScopedURL: URL?

        func setScanTask(_ task: Task<Void, Never>?) {
            lock.lock()
            scanTask?.cancel()
            scanTask = task
            lock.unlock()
        }

        func replaceSecurityScopedURL(_ url: URL?) {
            lock.lock()
            let previous = securityScopedURL
            securityScopedURL = url
            lock.unlock()
            previous?.stopAccessingSecurityScopedResource()
        }

        func cleanup() {
            lock.lock()
            let task = scanTask
            let url = securityScopedURL
            scanTask = nil
            securityScopedURL = nil
            lock.unlock()
            task?.cancel()
            url?.stopAccessingSecurityScopedResource()
        }
    }

    public init(settingsStore: AppSettingsStore = AppSettingsStore()) {
        self.settingsStore = settingsStore
        self.settings = settingsStore.loadSettings()
        self.detectedSomaFolderURL = SomaRecordingsFolderDetector().detect()

        if let savedURL = settingsStore.loadFolderBookmark() {
            startWatching(folderURL: savedURL, isSecurityScoped: true)
        } else if let detectedURL = detectedSomaFolderURL {
            startWatching(folderURL: detectedURL, isSecurityScoped: false)
        }
    }

    deinit {
        cleanupBox.cleanup()
    }

    public func chooseFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "폴더 선택"
        panel.message = "Soma transcript(.txt)가 저장되는 폴더를 선택하세요."
        if let initialURL = selectedFolderURL ?? detectedSomaFolderURL {
            panel.directoryURL = initialURL
        }

        guard panel.runModal() == .OK, let chosenURL = panel.url else {
            return
        }

        do {
            try settingsStore.saveFolderBookmark(folderURL: chosenURL)
            startWatching(folderURL: chosenURL, isSecurityScoped: false)
        } catch {
            statusMessage = "폴더 권한 저장 실패: \(error.localizedDescription)"
        }
    }

    public func useDetectedSomaFolder() {
        guard let detected = SomaRecordingsFolderDetector().detect() else {
            detectedSomaFolderURL = nil
            statusMessage = "Soma 녹음 폴더를 자동 감지하지 못했습니다."
            return
        }
        detectedSomaFolderURL = detected
        try? settingsStore.clearFolderBookmark()
        startWatching(folderURL: detected, isSecurityScoped: false)
    }

    public func loadLatestTranscriptAndShowOverlay() {
        guard let folderURL = selectedFolderURL else {
            onRequestShowOverlay?()
            return
        }
        if let latest = LatestTranscriptSelector.latestTextFile(in: folderURL) {
            if activeTranscriptURL != latest.url {
                beginSession(for: latest.url, showOverlay: true)
            } else {
                readAppendedContent(from: latest.url)
                onRequestShowOverlay?()
            }
        } else {
            statusMessage = "폴더에 아직 `.txt` 회의록이 없습니다."
            onRequestShowOverlay?()
        }
    }

    public func toggleOverlay() {
        if isOverlayVisible {
            onRequestHideOverlay?()
        } else {
            onRequestShowOverlay?()
        }
    }

    public func triggerManualAnalysis() {
        guard settings.meetingIntelligenceEnabled else {
            return
        }
        guard activeTranscriptURL != nil,
              !rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            analysisErrorMessage = "분석할 transcript 내용이 아직 없습니다."
            return
        }
        runAnalysis(reason: "manual")
    }

    public func setMeetingIntelligenceEnabled(_ enabled: Bool) {
        guard settings.meetingIntelligenceEnabled != enabled else {
            return
        }
        settings.meetingIntelligenceEnabled = enabled
        saveSettings()
        onMeetingIntelligenceToggled?(enabled)

        if !enabled {
            analysisTask?.cancel()
            analysisTask = nil
            isAnalyzing = false
            analysisErrorMessage = nil
            return
        }

        guard let activeURL = activeTranscriptURL,
              !rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        if let cached = settingsStore.loadSummaryCache(for: activeURL),
           cached.cacheVersion >= CachedMeetingSummary.currentCacheVersion {
            summarySnapshot = cached.snapshot
            lastAnalysisAt = cached.snapshot.generatedAt
            lastAnalyzedCharacterCount = max(lastAnalyzedCharacterCount, cached.analyzedCharacterCount)
            if isMeetingCompleted, cached.isCompleted, rawTranscript.count <= cached.analyzedCharacterCount {
                finalAnalysisTriggeredMeetingID = activeURL.path
                return
            }
        }

        if isMeetingCompleted {
            if settings.automaticAnalysisEnabled, finalAnalysisTriggeredMeetingID != activeURL.path {
                finalAnalysisTriggeredMeetingID = activeURL.path
                runAnalysis(reason: "final")
            }
        } else {
            triggerAutomaticAnalysisIfNeeded()
        }
    }

    public func saveSettings() {
        do {
            try settingsStore.saveSettings(settings)
            onOverlayOpacityChanged?(settings.overlayOpacity)
        } catch {
            statusMessage = "설정 저장 실패: \(error.localizedDescription)"
        }
    }

    public func resetSession() {
        analysisTask?.cancel()
        analysisTask = nil
        activeTranscriptURL = nil
        metadata = MeetingMetadata()
        dialogueLines = []
        rawTranscript = ""
        rawReadOffset = 0
        lastAnalyzedCharacterCount = 0
        lastAutomaticAnalysisAt = nil
        finalAnalysisTriggeredMeetingID = nil
        summarySnapshot = nil
        isMeetingLive = false
        isMeetingCompleted = false
        isAnalyzing = false
        analysisErrorMessage = nil
        Task {
            await scheduler.setActiveMeetingID(nil)
        }
        if let folderURL = selectedFolderURL {
            statusMessage = "폴더 감시 중: \(folderURL.lastPathComponent)"
        } else {
            statusMessage = "감시할 transcript 폴더를 선택해 주세요."
        }
    }

    private func startWatching(folderURL: URL, isSecurityScoped: Bool) {
        if isSecurityScoped, folderURL.startAccessingSecurityScopedResource() {
            cleanupBox.replaceSecurityScopedURL(folderURL)
        } else {
            cleanupBox.replaceSecurityScopedURL(nil)
        }

        selectedFolderURL = folderURL
        resetSession()
        startDetector.reset()

        let latest = LatestTranscriptSelector.latestTextFile(in: folderURL)
        let isCompleted = latest.map { transcriptContainsEndMarker(at: $0.url) } ?? false
        let initialEvent = startDetector.primeBaseline(latest: latest, isCompleted: isCompleted)

        switch initialEvent {
        case .meetingStarted(let url):
            beginSession(for: url, showOverlay: settings.autoShowOverlayOnMeetingStart)
        case .none, .transcriptAppended, .meetingEnded:
            statusMessage = "대기 중: \(folderURL.lastPathComponent)"
        }

        ensureScanLoop()
    }

    private func ensureScanLoop() {
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else {
                    break
                }
                self?.scanFolder()
            }
        }
        cleanupBox.setScanTask(task)
    }

    private func scanFolder() {
        guard let folderURL = selectedFolderURL else {
            return
        }

        let latest = LatestTranscriptSelector.latestTextFile(in: folderURL)
        let isCompleted = latest.map { transcriptContainsEndMarker(at: $0.url) } ?? false
        let event = startDetector.evaluate(latest: latest, isCompleted: isCompleted)

        switch event {
        case .none:
            if isMeetingLive {
                triggerAutomaticAnalysisIfNeeded()
            }
        case .meetingStarted(let url):
            beginSession(for: url, showOverlay: settings.autoShowOverlayOnMeetingStart)
        case .transcriptAppended(let url):
            if activeTranscriptURL == url {
                readAppendedContent(from: url)
                triggerAutomaticAnalysisIfNeeded()
            } else {
                beginSession(for: url, showOverlay: settings.autoShowOverlayOnMeetingStart)
            }
        case .meetingEnded(let url):
            if activeTranscriptURL == url {
                readAppendedContent(from: url)
            }
            markMeetingCompleted(for: url)
        }
    }

    private func beginSession(for url: URL, showOverlay: Bool) {
        analysisTask?.cancel()
        analysisTask = nil
        activeTranscriptURL = url
        rawTranscript = ""
        rawReadOffset = 0
        lastAutomaticAnalysisAt = nil
        finalAnalysisTriggeredMeetingID = nil
        analysisErrorMessage = nil
        isAnalyzing = false

        let cachedSummary = settingsStore.loadSummaryCache(for: url)
        if let cachedSummary, cachedSummary.cacheVersion >= CachedMeetingSummary.currentCacheVersion {
            summarySnapshot = cachedSummary.snapshot
            lastAnalysisAt = cachedSummary.snapshot.generatedAt
            lastAnalyzedCharacterCount = cachedSummary.analyzedCharacterCount
        } else {
            summarySnapshot = nil
            lastAnalysisAt = nil
            lastAnalyzedCharacterCount = 0
        }

        let meetingID = url.path
        let seedSnapshot = summarySnapshot
        Task {
            await scheduler.setActiveMeetingID(meetingID)
            await scheduler.seedSnapshot(seedSnapshot, for: meetingID)
        }

        readFullContent(from: url)
        if showOverlay {
            onRequestShowOverlay?()
        }
        triggerAutomaticAnalysisIfNeeded()
    }

    private func readFullContent(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            rawTranscript = TranscriptTextDecoder.decode(data)
            rawReadOffset = UInt64(data.count)
            applyParsedTranscript(from: url)
        } catch {
            statusMessage = "transcript 읽기 실패: \(error.localizedDescription)"
        }
    }

    private func readAppendedContent(from url: URL) {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let fileSize = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
            if fileSize < rawReadOffset {
                readFullContent(from: url)
                return
            }
            guard fileSize > rawReadOffset else {
                return
            }

            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: rawReadOffset)
            let data = try handle.readToEnd() ?? Data()
            guard !data.isEmpty else {
                return
            }

            rawTranscript += TranscriptTextDecoder.decode(data)
            rawReadOffset = fileSize
            applyParsedTranscript(from: url)
        } catch {
            statusMessage = "transcript tail 실패: \(error.localizedDescription)"
        }
    }

    private func applyParsedTranscript(from url: URL) {
        let parsed = TranscriptParser.parse(rawTranscript)
        metadata = parsed.metadata
        dialogueLines = parsed.dialogueLines

        if TranscriptParser.containsEndMarker(rawTranscript) {
            markMeetingCompleted(for: url)
        } else {
            isMeetingLive = true
            isMeetingCompleted = false
            statusMessage = "LIVE: \(metadata.displayTitle)"
        }
    }

    private func markMeetingCompleted(for url: URL) {
        isMeetingLive = false
        isMeetingCompleted = true
        statusMessage = "완료: \(metadata.displayTitle)"

        let meetingID = url.path
        if let cached = settingsStore.loadSummaryCache(for: url),
           cached.cacheVersion >= CachedMeetingSummary.currentCacheVersion,
           cached.isCompleted,
           rawTranscript.count <= cached.analyzedCharacterCount {
            if summarySnapshot == nil {
                summarySnapshot = cached.snapshot
                lastAnalysisAt = cached.snapshot.generatedAt
            }
            lastAnalyzedCharacterCount = max(lastAnalyzedCharacterCount, cached.analyzedCharacterCount)
            finalAnalysisTriggeredMeetingID = meetingID
            return
        }

        if settings.meetingIntelligenceEnabled,
           settings.automaticAnalysisEnabled,
           !rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           finalAnalysisTriggeredMeetingID != meetingID {
            finalAnalysisTriggeredMeetingID = meetingID
            runAnalysis(reason: "final")
        }
    }

    private func triggerAutomaticAnalysisIfNeeded() {
        guard settings.meetingIntelligenceEnabled,
              settings.automaticAnalysisEnabled,
              activeTranscriptURL != nil,
              !isMeetingCompleted,
              !isAnalyzing,
              !rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        let latestElapsed = dialogueLines.last.flatMap { MeetingTimestampFormatter.elapsedSeconds(from: $0.timestamp) } ?? 0
        let policy = AnalysisTriggerPolicy()
        let decision = policy.evaluate(
            rawTranscript: rawTranscript,
            lastAnalyzedCharacterCount: lastAnalyzedCharacterCount,
            latestTranscriptElapsedSeconds: latestElapsed,
            now: Date(),
            lastAutomaticAnalysisAt: lastAutomaticAnalysisAt
        )

        if case .run(let reason) = decision {
            lastAutomaticAnalysisAt = Date()
            runAnalysis(reason: reason)
        }
    }

    private func runAnalysis(reason: String) {
        guard let activeURL = activeTranscriptURL else {
            return
        }

        let isFullWrapUp = reason == "final" || reason == "manual"
        let request = AnalysisRequest(
            meetingID: activeURL.path,
            metadata: metadata,
            rawTranscript: rawTranscript,
            lastAnalyzedCharacterCount: isFullWrapUp ? 0 : lastAnalyzedCharacterCount,
            previousSnapshot: summarySnapshot,
            reason: reason
        )
        let targetCharacterCount = rawTranscript.count
        let effectiveTimeout = isFullWrapUp ? max(settings.timeoutSeconds, 90) : settings.timeoutSeconds
        let provider = CustomCommandLLMProvider(
            command: resolvedCustomCommand(),
            modelPreset: settings.modelPreset,
            modelOverride: settings.modelOverride,
            timeoutSeconds: effectiveTimeout
        )

        isAnalyzing = true
        analysisErrorMessage = nil

        let previousTask = analysisTask
        previousTask?.cancel()
        analysisTask = Task { [weak self] in
            if let previousTask {
                _ = await previousTask.value
            }
            guard let self, !Task.isCancelled else {
                return
            }
            let outcome = await self.scheduler.runIfIdle(request: request, provider: provider)
            await MainActor.run {
                self.handleAnalysisOutcome(
                    outcome,
                    analyzedCharacterCount: targetCharacterCount,
                    reason: reason,
                    meetingID: activeURL.path
                )
            }
        }
    }

    private func handleAnalysisOutcome(
        _ outcome: AnalysisRunOutcome,
        analyzedCharacterCount: Int,
        reason: String,
        meetingID: String
    ) {
        isAnalyzing = false
        switch outcome {
        case .success(let snapshot):
            summarySnapshot = snapshot
            lastAnalyzedCharacterCount = max(lastAnalyzedCharacterCount, analyzedCharacterCount)
            lastAnalysisAt = snapshot.generatedAt
            analysisErrorMessage = nil
            if let activeURL = activeTranscriptURL, activeURL.path == meetingID {
                let cache = CachedMeetingSummary(
                    cacheVersion: CachedMeetingSummary.currentCacheVersion,
                    sourceFilePath: activeURL.path,
                    isCompleted: isMeetingCompleted,
                    analyzedCharacterCount: lastAnalyzedCharacterCount,
                    snapshot: snapshot
                )
                try? settingsStore.saveSummaryCache(cache, for: activeURL)
            }
        case .skippedAlreadyRunning:
            if reason == "final", finalAnalysisTriggeredMeetingID == meetingID {
                finalAnalysisTriggeredMeetingID = nil
            }
        case .staleIgnored:
            break
        case .failure(let previous, let message):
            if let previous, summarySnapshot == nil {
                summarySnapshot = previous
            }
            if reason == "final", finalAnalysisTriggeredMeetingID == meetingID {
                finalAnalysisTriggeredMeetingID = nil
            }
            analysisErrorMessage = message
        }
    }

    private func transcriptContainsEndMarker(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        let fileSize = (try? handle.seekToEnd()) ?? 0
        let tailLength: UInt64 = 2_048
        let offset = fileSize > tailLength ? fileSize - tailLength : 0
        try? handle.seek(toOffset: offset)
        let data = (try? handle.readToEnd()) ?? Data()
        let text = TranscriptTextDecoder.decode(data)
        return TranscriptParser.containsEndMarker(text)
    }

    private func resolvedCustomCommand() -> String {
        let configured = settings.customCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        if !configured.isEmpty {
            return configured
        }

        if let bundledURL = Bundle.main.url(forResource: "gemini_meeting_intelligence", withExtension: "py") {
            let escaped = bundledURL.path.replacingOccurrences(of: "'", with: "'\\''")
            return "python3 '\(escaped)'"
        }

        let localScriptURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("scripts/gemini_meeting_intelligence.py")
        if FileManager.default.fileExists(atPath: localScriptURL.path) {
            let escaped = localScriptURL.path.replacingOccurrences(of: "'", with: "'\\''")
            return "python3 '\(escaped)'"
        }

        return ""
    }
}
