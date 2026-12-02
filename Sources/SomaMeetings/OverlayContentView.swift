import SomaMeetingsCore
import SwiftUI

struct OverlayContentView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var viewModel: SomaMeetingsViewModel
    let onOpenSettings: () -> Void
    let onClose: () -> Void

    @State private var autoScrollEnabled = true

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .background(headerFill)
            paneDivider
            if viewModel.settings.meetingIntelligenceEnabled {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        transcriptPane
                            .frame(width: proxy.size.width * 0.52)
                        paneDivider
                        summaryPane
                            .frame(width: proxy.size.width * 0.48)
                    }
                }
            } else {
                transcriptPane
            }
        }
        .background(overlayFill)
    }

    private var overlayFill: Color {
        colorScheme == .light ? Color.white.opacity(0.82) : Color(white: 0.16, opacity: 0.86)
    }

    private var headerFill: Color {
        colorScheme == .light ? Color.white.opacity(0.55) : Color.white.opacity(0.06)
    }

    private var paneDivider: some View {
        Divider()
            .overlay(colorScheme == .light ? Color.black.opacity(0.10) : Color.white.opacity(0.12))
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            statusBadge

            Text(viewModel.metadata.displayTitle)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)

            if !viewModel.metadata.participants.isEmpty {
                Text(viewModel.metadata.participants.prefix(3).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if viewModel.settings.meetingIntelligenceEnabled {
                if viewModel.isAnalyzing {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.small)
                        Text("요약 중")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if let lastAnalysisAt = viewModel.lastAnalysisAt {
                    Text(lastAnalysisAt.formatted(date: .omitted, time: .shortened))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Button {
                    viewModel.triggerManualAnalysis()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .disabled(viewModel.isAnalyzing || viewModel.activeTranscriptURL == nil)
                .help("지금 요약 갱신")
            }

            Button {
                viewModel.setMeetingIntelligenceEnabled(!viewModel.settings.meetingIntelligenceEnabled)
            } label: {
                Image(systemName: viewModel.settings.meetingIntelligenceEnabled ? "sparkles" : "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(viewModel.settings.meetingIntelligenceEnabled ? Color.accentColor : Color.secondary)
                    .padding(4)
                    .background(
                        viewModel.settings.meetingIntelligenceEnabled
                            ? Color.accentColor.opacity(0.14)
                            : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
            }
            .buttonStyle(.borderless)
            .help(viewModel.settings.meetingIntelligenceEnabled ? "Meeting Intelligence 끄기" : "Meeting Intelligence 켜기")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .help("설정")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
            }
            .buttonStyle(.borderless)
            .help("오버레이 숨기기")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var statusBadge: some View {
        let color: Color = viewModel.isMeetingLive ? .green : (viewModel.isMeetingCompleted ? .secondary : .orange)
        let label = viewModel.isMeetingLive ? "LIVE" : (viewModel.isMeetingCompleted ? "완료" : "대기")

        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
    }

    private var transcriptPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Transcript", systemImage: "text.alignleft")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if !viewModel.dialogueLines.isEmpty {
                    Text("\(viewModel.dialogueLines.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Toggle("자동 스크롤", isOn: $autoScrollEnabled)
                    .toggleStyle(.checkbox)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)

            Divider().opacity(0.25)

            if viewModel.dialogueLines.isEmpty {
                transcriptEmptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 7) {
                            ForEach(viewModel.dialogueLines) { line in
                                dialogueRow(line)
                                    .id(line.id)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: viewModel.dialogueLines.count) { _, _ in
                        guard autoScrollEnabled, let last = viewModel.dialogueLines.last else {
                            return
                        }
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    private func dialogueRow(_ line: DialogueLine) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(MeetingTimestampFormatter.display(line.timestamp, meetingDateTime: viewModel.metadata.dateTime))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 1) {
                Text(line.speaker)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary.opacity(0.9))
                Text(line.text)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var transcriptEmptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "waveform")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(viewModel.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)

            HStack(spacing: 8) {
                if viewModel.selectedFolderURL == nil {
                    Button("폴더 선택") {
                        viewModel.chooseFolder()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else {
                    Button("최신 회의 불러오기") {
                        viewModel.loadLatestTranscriptAndShowOverlay()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var summaryPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Meeting Intelligence 요약", systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)

            Divider().opacity(0.25)

            if let errorMessage = viewModel.analysisErrorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.14))
            }

            if let snapshot = viewModel.summarySnapshot {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        currentIssueCard(snapshot.currentIssue)
                        meetingSummaryCard(snapshot.meetingSummary)
                        if !snapshot.meetingSummary.openQuestions.isEmpty {
                            openQuestionsCard(snapshot.meetingSummary.openQuestions)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "sparkles")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("발화가 쌓이면 자동으로 요약을 표시합니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if viewModel.activeTranscriptURL != nil {
                        Button("지금 요약") {
                            viewModel.triggerManualAnalysis()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(viewModel.isAnalyzing)
                    }
                    Spacer()
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func currentIssueCard(_ issue: CurrentIssue) -> some View {
        summaryCard(title: "현재 이슈", systemImage: "scope") {
            if issue.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("아직 정리된 현재 이슈가 없습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(issue.summary)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !issue.openQuestions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(issue.openQuestions.enumerated()), id: \.offset) { _, question in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "questionmark.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.top, 2)
                            Text(question)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private func meetingSummaryCard(_ summary: MeetingSummary) -> some View {
        summaryCard(title: "핵심 요약", systemImage: "doc.text") {
            if !summary.overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(summary.overview)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !summary.keyPoints.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(summary.keyPoints) { point in
                        HStack(alignment: .top, spacing: 6) {
                            Text("•")
                                .font(.callout.weight(.bold))
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(point.text)
                                    .font(.caption)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let evidence = point.evidence.first {
                                    Text(evidenceTag(evidence))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding(.top, summary.overview.isEmpty ? 0 : 4)
            }
        }
    }

    private func openQuestionsCard(_ questions: [SummaryPoint]) -> some View {
        summaryCard(title: "미해결 질문", systemImage: "questionmark.bubble") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(questions) { item in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "questionmark.circle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.text)
                                .font(.caption)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if let evidence = item.evidence.first {
                                Text(evidenceTag(evidence))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func summaryCard<Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            colorScheme == .light ? Color.white.opacity(0.92) : Color.white.opacity(0.10),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(colorScheme == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(colorScheme == .light ? 0.04 : 0), radius: 2, y: 1)
    }

    private func evidenceTag(_ evidence: EvidenceReference) -> String {
        let timestamp = MeetingTimestampFormatter.display(evidence.timestamp, meetingDateTime: viewModel.metadata.dateTime)
        if let speaker = evidence.speaker, !speaker.isEmpty {
            return "\(timestamp) \(speaker)"
        }
        return timestamp
    }
}
