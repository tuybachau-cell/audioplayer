import SwiftUI

struct MiniPlayer: View {
    @EnvironmentObject private var player: Player
    let open: () -> Void

    var body: some View {
        HStack(spacing: 20) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.current?.title ?? "").lineLimit(1)
                    Text("\(timeText(player.position)) / \(timeText(player.duration))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the full player")

            Button { player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.title3)
            }
            .accessibilityLabel("Next track")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }
}

struct PlayerView: View {
    @EnvironmentObject private var player: Player
    /// Set while the finger is on the position slider.
    @State private var dragPosition: Double?

    var body: some View {
        ScrollView {
            VStack(spacing: 30) {
                VStack(spacing: 6) {
                    Text(player.current?.title ?? "Nothing playing")
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    Text(player.current?.artist ?? "")
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 36)

                positionControls
                transport
                loopControls
                speedControls
                pitchControls
            }
            .padding(24)
        }
        .presentationDragIndicator(.visible)
    }

    private var positionControls: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { min(dragPosition ?? player.position, max(player.duration, 1)) },
                    set: { dragPosition = $0 }
                ),
                in: 0...max(player.duration, 1)
            ) { editing in
                if !editing, let target = dragPosition {
                    player.seek(to: target)
                    dragPosition = nil
                }
            }
            .accessibilityLabel("Position")
            HStack {
                Text(timeText(dragPosition ?? player.position))
                Spacer()
                Text(timeText(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var transport: some View {
        HStack {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(player.shuffle ? Color.accentColor : Color.secondary)
            }
            .accessibilityLabel(player.shuffle ? "Shuffle on" : "Shuffle off")
            Spacer()
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.title)
            }
            .accessibilityLabel("Previous track")
            Spacer()
            Button { player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 68))
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Spacer()
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.title)
            }
            .accessibilityLabel("Next track")
            Spacer()
            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .foregroundStyle(player.repeatMode == .off ? Color.secondary : Color.accentColor)
            }
            .accessibilityLabel(repeatLabel)
        }
        .font(.title3)
    }

    private var repeatLabel: String {
        switch player.repeatMode {
        case .off: return "Repeat off"
        case .all: return "Repeat all"
        case .one: return "Repeat one"
        }
    }

    private var loopControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("A/B loop").font(.headline)
            HStack {
                Button("A  \(player.loopA.map(timeText) ?? "set")") { player.setA() }
                Button("B  \(player.loopB.map(timeText) ?? "set")") { player.setB() }
                Spacer()
                Button("Clear") { player.clearLoop() }
                    .disabled(player.loopA == nil && player.loopB == nil)
            }
            .buttonStyle(.bordered)
            .monospacedDigit()
        }
    }

    private var speedControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Speed").font(.headline)
                Spacer()
                Text(String(format: "%.2f×", player.speed)).monospacedDigit()
                Button("Reset") { player.speed = 1 }.disabled(player.speed == 1)
            }
            Slider(value: $player.speed, in: 0.5...2, step: 0.05)
                .accessibilityLabel("Speed")
        }
    }

    private var pitchControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Pitch").font(.headline)
                Spacer()
                Text(String(format: "%+.0f semitones", player.pitch)).monospacedDigit()
                Button("Reset") { player.pitch = 0 }.disabled(player.pitch == 0)
            }
            Slider(value: $player.pitch, in: -12...12, step: 1)
                .accessibilityLabel("Pitch")
        }
    }
}
