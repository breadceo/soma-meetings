import AppKit
import SwiftUI

@MainActor
final class AppCoordinator: ObservableObject {
    let viewModel: SomaMeetingsViewModel
    let overlayController: OverlayPanelController
    let settingsController: SettingsWindowController

    init() {
        let viewModel = SomaMeetingsViewModel()
        let settingsController = SettingsWindowController(viewModel: viewModel)
        let overlayController = OverlayPanelController(
            viewModel: viewModel,
            onOpenSettings: { settingsController.show() }
        )

        self.viewModel = viewModel
        self.settingsController = settingsController
        self.overlayController = overlayController

        viewModel.onRequestShowOverlay = { [weak overlayController] in
            overlayController?.show()
        }
        viewModel.onRequestHideOverlay = { [weak overlayController] in
            overlayController?.hide()
        }
        viewModel.onOverlayOpacityChanged = { [weak overlayController] opacity in
            overlayController?.updateOpacity(opacity)
        }
        viewModel.onMeetingIntelligenceToggled = { [weak overlayController] enabled in
            overlayController?.updateLayoutForMeetingIntelligence(enabled: enabled)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct SomaMeetingsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(
                viewModel: coordinator.viewModel,
                onOpenSettings: { coordinator.settingsController.show() }
            )
        } label: {
            MenuBarIconView(viewModel: coordinator.viewModel)
        }
        .menuBarExtraStyle(.menu)
    }
}

private struct MenuBarIconView: View {
    @ObservedObject var viewModel: SomaMeetingsViewModel

    var body: some View {
        Image(systemName: symbolName)
            .accessibilityLabel("Soma Meetings")
    }

    private var symbolName: String {
        if viewModel.isAnalyzing {
            return "sparkles"
        }
        if viewModel.isMeetingLive {
            return "waveform.circle.fill"
        }
        return "waveform"
    }
}

private struct MenuBarContentView: View {
    @ObservedObject var viewModel: SomaMeetingsViewModel
    let onOpenSettings: () -> Void

    var body: some View {
        Text(viewModel.statusMessage)
            .font(.caption)

        Divider()

        Button(viewModel.isOverlayVisible ? "오버레이 숨기기" : "오버레이 열기") {
            viewModel.toggleOverlay()
        }

        Button("최신 회의 불러오기") {
            viewModel.loadLatestTranscriptAndShowOverlay()
        }

        Button(viewModel.settings.meetingIntelligenceEnabled ? "Meeting Intelligence 끄기" : "Meeting Intelligence 켜기") {
            viewModel.setMeetingIntelligenceEnabled(!viewModel.settings.meetingIntelligenceEnabled)
        }

        if viewModel.settings.meetingIntelligenceEnabled {
            Button("지금 요약 갱신") {
                viewModel.triggerManualAnalysis()
            }
            .disabled(viewModel.isAnalyzing || viewModel.activeTranscriptURL == nil)
        }

        Divider()

        Button("폴더 선택...") {
            viewModel.chooseFolder()
        }

        Button("설정...") {
            onOpenSettings()
        }

        Divider()

        Button("종료") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
