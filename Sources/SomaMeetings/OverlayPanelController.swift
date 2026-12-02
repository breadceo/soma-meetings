import AppKit
import SwiftUI

@MainActor
final class OverlayPanelController: NSObject, NSWindowDelegate {
    private let viewModel: SomaMeetingsViewModel
    private let onOpenSettings: () -> Void
    private var panel: NSPanel?

    init(viewModel: SomaMeetingsViewModel, onOpenSettings: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onOpenSettings = onOpenSettings
        super.init()
    }

    func show() {
        let panel = ensurePanel()
        panel.alphaValue = viewModel.settings.overlayOpacity
        panel.orderFrontRegardless()
        viewModel.isOverlayVisible = true
    }

    func hide() {
        panel?.orderOut(nil)
        viewModel.isOverlayVisible = false
    }

    func updateOpacity(_ opacity: Double) {
        panel?.alphaValue = min(1.0, max(0.55, opacity))
    }

    func updateLayoutForMeetingIntelligence(enabled: Bool) {
        guard let panel else {
            return
        }
        panel.minSize = enabled ? NSSize(width: 600, height: 320) : NSSize(width: 380, height: 320)

        var frame = panel.frame
        let targetWidth: CGFloat
        if enabled, frame.width < 600 {
            targetWidth = 780
        } else if !enabled, frame.width > 560 {
            targetWidth = 440
        } else {
            return
        }

        frame.origin.x -= (targetWidth - frame.width)
        frame.size.width = targetWidth
        panel.setFrame(frame, display: true, animate: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    private func ensurePanel() -> NSPanel {
        if let panel {
            return panel
        }

        let intelligenceEnabled = viewModel.settings.meetingIntelligenceEnabled
        let initialSize = NSSize(width: intelligenceEnabled ? 780 : 440, height: 450)
        let initialFrame = defaultTopRightFrame(size: initialSize)
        let panel = NSPanel(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.delegate = self
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.minSize = intelligenceEnabled ? NSSize(width: 600, height: 320) : NSSize(width: 380, height: 320)
        panel.setFrameAutosaveName("SomaMeetingsOverlayFrame")

        let visualEffect = NSVisualEffectView(frame: NSRect(origin: .zero, size: initialSize))
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 14
        visualEffect.layer?.masksToBounds = true
        visualEffect.autoresizingMask = [.width, .height]

        let rootView = OverlayContentView(
            viewModel: viewModel,
            onOpenSettings: onOpenSettings,
            onClose: { [weak self] in self?.hide() }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = visualEffect.bounds
        hostingView.autoresizingMask = [.width, .height]
        visualEffect.addSubview(hostingView)

        panel.contentView = visualEffect
        self.panel = panel
        updateLayoutForMeetingIntelligence(enabled: intelligenceEnabled)
        return panel
    }

    private func defaultTopRightFrame(size: NSSize) -> NSRect {
        let visibleFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 20
        let originX = visibleFrame.maxX - size.width - margin
        let originY = visibleFrame.maxY - size.height - margin
        return NSRect(x: originX, y: originY, width: size.width, height: size.height)
    }
}
