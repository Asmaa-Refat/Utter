import SwiftUI

/// First-run window: explains and grants the three permissions, with live status.
struct SetupView: View {
    @Environment(PermissionsModel.self) private var permissions
    @Environment(\.dismissWindow) private var dismissWindow

    /// Accessibility and Input Monitoring have no change callback, so poll while visible.
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Set up Utter").font(.title2.bold())
                    Text("Speak instead of typing, in any app. Everything runs on this Mac.")
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 10) {
                ForEach(Permission.allCases) { permission in
                    PermissionRow(permission: permission, state: permissions.state(of: permission)) {
                        permissions.request(permission)
                    }
                }
            }

            if permissions.state(of: .accessibility) != .granted || permissions.state(of: .inputMonitoring) != .granted {
                Label(
                    "For Accessibility and Input Monitoring, turn on “Utter” in System Settings. If it's already on but still shows as missing, turn it off and on again.",
                    systemImage: "info.circle"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(permissions.allGranted ? "Done" : "Continue without all permissions") {
                    dismissWindow(id: WindowID.setup)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(permissions.state(of: .microphone) != .granted)
            }
            if permissions.allGranted {
                Label("All set. Hold the dictation key (Right ⌥ Option by default) in any app and speak.", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            }
        }
        .padding(24)
        .frame(width: 520)
        .onReceive(poll) { _ in permissions.refresh() }
        .onAppear {
            permissions.refresh()
            NSApp.activate()
        }
    }
}

private struct PermissionRow: View {
    let permission: Permission
    let state: PermissionState
    let action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: permission.systemImage)
                .font(.title3)
                .frame(width: 28)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title).font(.headline)
                Text(permission.reason).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if state.isGranted {
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.green)
            } else {
                Button(state == .notDetermined ? "Allow…" : "Open Settings…", action: action)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}
