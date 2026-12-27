import SwiftUI

/// The pill shown while dictating: live waveform → "Transcribing…" → result/error.
struct OverlayView: View {
    let model: OverlayModel

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            content
                .padding(.horizontal, 16)
                .frame(height: 40)
                .background(
                    Capsule().fill(Color.black.opacity(0.82))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                )
                .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
                .animation(.spring(duration: 0.25), value: model.state)
            Spacer(minLength: 0)
        }
        .frame(width: 360, height: 64)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .hidden:
            EmptyView()
        case let .listening(locked):
            HStack(spacing: 10) {
                Circle().fill(.red).frame(width: 8, height: 8)
                Waveform(levels: model.levels)
                if locked {
                    Image(systemName: "lock.fill").font(.caption).foregroundStyle(.white.opacity(0.8))
                }
            }
        case .transcribing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(.white)
                Text("Transcribing…").font(.callout.weight(.medium)).foregroundStyle(.white)
            }
        case .loadingModel:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(.white)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Preparing speech model…").font(.callout.weight(.medium)).foregroundStyle(.white)
                    Text("Can take a few minutes after a restart").font(.caption2).foregroundStyle(.white.opacity(0.7))
                }
            }
        case let .message(text, isError):
            HStack(spacing: 8) {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(isError ? .yellow : .green)
                Text(text).font(.callout.weight(.medium)).foregroundStyle(.white).lineLimit(1)
            }
        }
    }
}

private struct Waveform: View {
    let levels: [Double]

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(LinearGradient(colors: [Color(red: 0.66, green: 0.55, blue: 1), Color(red: 0.98, green: 0.55, blue: 0.5)],
                                         startPoint: .bottom, endPoint: .top))
                    .frame(width: 3, height: 4 + 18 * level)
            }
        }
        .frame(height: 24)
        .animation(.linear(duration: 0.08), value: levels)
    }
}
