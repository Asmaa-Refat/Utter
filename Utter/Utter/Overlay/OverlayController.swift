import AppKit
import Observation
import SwiftUI

/// What the floating pill at the bottom of the screen shows.
enum OverlayState: Equatable {
    case hidden
    case listening(locked: Bool)
    case transcribing
    /// The speech model is still loading (first launch, or macOS is re-optimizing it).
    case loadingModel
    case message(String, isError: Bool)
}

@MainActor
@Observable
final class OverlayModel {
    var state: OverlayState = .hidden
    /// Recent audio levels (0…1), newest last, for the waveform bars.
    var levels: [Double] = Array(repeating: 0, count: OverlayModel.barCount)

    static let barCount = 14

    func push(rms: Float) {
        // Map RMS to 0…1 on a dB scale (-55 dB … -10 dB).
        let db = 20 * log10(max(Double(rms), 1e-6))
        let value = min(max((db + 55) / 45, 0), 1)
        levels.removeFirst()
        levels.append(value)
    }

    func resetLevels() {
        levels = Array(repeating: 0, count: Self.barCount)
    }
}

/// A non-activating floating panel: it never takes focus from the app you're typing in.
@MainActor
final class OverlayController {
    let model = OverlayModel()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(_ state: OverlayState) {
        hideTask?.cancel()
        guard state != .hidden else {
            hide()
            return
        }
        model.state = state
        let panel = panel ?? makePanel()
        self.panel = panel
        position(panel)
        panel.orderFrontRegardless()
    }

    /// Shows a message, then hides automatically.
    func flash(_ text: String, isError: Bool, for duration: Duration = .seconds(2.2)) {
        show(.message(text, isError: isError))
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        model.state = .hidden
        model.resetLevels()
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: OverlayView(model: model))
        return panel
    }

    /// Bottom-center of the screen the mouse is on, just above the Dock.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 28))
    }
}
