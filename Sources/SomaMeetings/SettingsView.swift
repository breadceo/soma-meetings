import SomaMeetingsCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: SomaMeetingsViewModel

    private let modelPresets = ["economy", "balanced", "frontier", "automatic"]

    var body: some View {
        Form {
            Section("Transcript 폴더") {
                HStack {
                    Text(viewModel.selectedFolderURL?.path ?? "선택된 폴더 없음")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("폴더 선택...") {
                        viewModel.chooseFolder()
                    }
                }

                if let detected = viewModel.detectedSomaFolderURL,
                   detected != viewModel.selectedFolderURL {
                    HStack {
                        Text("Soma 감지: \(detected.path)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("자동 감지 폴더 사용") {
                            viewModel.useDetectedSomaFolder()
                        }
                    }
                }
            }

            Section("Meeting Intelligence (선택 기능)") {
                Toggle(
                    "Meeting Intelligence 사용",
                    isOn: Binding(
                        get: { viewModel.settings.meetingIntelligenceEnabled },
                        set: { viewModel.setMeetingIntelligenceEnabled($0) }
                    )
                )

                if viewModel.settings.meetingIntelligenceEnabled {
                    Toggle("자동 요약 활성화", isOn: $viewModel.settings.automaticAnalysisEnabled)
                        .onChange(of: viewModel.settings.automaticAnalysisEnabled) { _, _ in
                            viewModel.saveSettings()
                        }

                    Text("Custom LLM Command (비워두면 내장 Gemini 하이브리드 스크립트 사용)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextEditor(text: $viewModel.settings.customCommand)
                        .font(.caption.monospaced())
                        .frame(height: 60)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                        )
                        .onChange(of: viewModel.settings.customCommand) { _, _ in
                            viewModel.saveSettings()
                        }

                    Picker("모델 프리셋", selection: $viewModel.settings.modelPreset) {
                        ForEach(modelPresets, id: \.self) { preset in
                            Text(preset).tag(preset)
                        }
                    }
                    .onChange(of: viewModel.settings.modelPreset) { _, _ in
                        viewModel.saveSettings()
                    }

                    TextField("모델 직접 지정 (선택, 예: gemini-3.5-flash-lite)", text: $viewModel.settings.modelOverride)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: viewModel.settings.modelOverride) { _, _ in
                            viewModel.saveSettings()
                        }

                    Stepper("타임아웃: \(viewModel.settings.timeoutSeconds)초", value: $viewModel.settings.timeoutSeconds, in: 15...300, step: 15)
                        .onChange(of: viewModel.settings.timeoutSeconds) { _, _ in
                            viewModel.saveSettings()
                        }

                    Text("내장 Gemini 스크립트 사용 시 `~/Library/Application Support/SomaMeetings/gemini-api-key` 또는 `GEMINI_API_KEY`가 필요합니다.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("끄면 우측 요약 패널 없이 실시간 Transcript 오버레이만 표시하며 LLM API를 호출하지 않습니다.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Section("오버레이 동작") {
                Toggle("미팅 시작 시 오버레이 자동 표시", isOn: $viewModel.settings.autoShowOverlayOnMeetingStart)
                    .onChange(of: viewModel.settings.autoShowOverlayOnMeetingStart) { _, _ in
                        viewModel.saveSettings()
                    }

                HStack {
                    Text("오버레이 투명도")
                    Slider(value: $viewModel.settings.overlayOpacity, in: 0.60...1.0, step: 0.05)
                        .onChange(of: viewModel.settings.overlayOpacity) { _, _ in
                            viewModel.saveSettings()
                        }
                    Text("\(Int((viewModel.settings.overlayOpacity * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 38, alignment: .trailing)
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
        .frame(minWidth: 500, minHeight: 410)
    }
}
