import SwiftUI

struct SpotifyPlaybackView: View {
    let model: RemoteModel
    let ambient: Bool
    let arrival: Bool
    let arrivalID: String
    let onInteraction: (Bool) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    if let player = model.spotifyPlayback, let binding = model.spotifyBinding {
                        Spacer(minLength: 10)
                        if !player.title.isEmpty {
                            Text(player.title)
                                .font(.title2.weight(.semibold))
                                .lineLimit(textSize.isAccessibilitySize ? 5 : 3)
                                .multilineTextAlignment(.center)
                                .accessibilityAddTraits(.isHeader)
                        }
                        if !player.artist.isEmpty {
                            Text(player.artist).font(.subheadline)
                                .foregroundStyle(Desk.pearl.opacity(0.78)).multilineTextAlignment(.center)
                        }
                        Spacer(minLength: 12)
                        if let timeline = player.timeline, timeline.valid, player.capabilities.contains("seek") {
                            SpotifyTimelineControl(timeline: timeline, binding: binding, onInteraction: onInteraction) { position, ticket in
                                model.spotify("seek", position: position, binding: ticket)
                            }.id(binding.revision)
                        }
                        HStack(spacing: 10) {
                            if player.capabilities.contains("previous") {
                                TransportKey(label: "Previous track", symbol: "backward.end.fill", onPressed: onInteraction) {
                                    model.spotify("previous", binding: binding)
                                }.accessibilityIdentifier("spotify-previous")
                            }
                            if player.capabilities.contains("playPause") {
                                TransportKey(label: player.paused ? "Play" : "Pause",
                                             symbol: player.paused ? "play.fill" : "pause.fill",
                                             primary: true, onPressed: onInteraction) {
                                    model.spotify("playPause", binding: binding)
                                }.accessibilityIdentifier("spotify-play-pause")
                            }
                            if player.capabilities.contains("next") {
                                TransportKey(label: "Next track", symbol: "forward.end.fill", onPressed: onInteraction) {
                                    model.spotify("next", binding: binding)
                                }.accessibilityIdentifier("spotify-next")
                            }
                        }
                        .id(binding.revision)
                        Spacer(minLength: 10)
                    } else {
                        Spacer(minLength: 16)
                        Image(systemName: "music.note").font(.system(size: 44, weight: .light)).accessibilityHidden(true)
                        Text("No confirmed Spotify player").font(.title3.weight(.semibold))
                        Text("Bring the supported Spotify app to the foreground or use the touchpad. No command will be sent to a different player.")
                            .font(.subheadline).foregroundStyle(Desk.pearl.opacity(0.75))
                            .multilineTextAlignment(.center)
                        Spacer(minLength: 16)
                    }
                }
                .padding(18).frame(minHeight: proxy.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Desk.pearl)
        .background {
            Desk.ink
            Platter(connected: model.connected && model.spotifyBinding != nil).opacity(0.55)
            ApertureLight(ambient: ambient, arrival: arrival, identity: arrivalID)
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28).strokeBorder(Desk.pearl.opacity(0.15)).allowsHitTesting(false)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("spotify-controls")
        .onDisappear { onInteraction(false) }
    }
}

private struct SpotifyTimelineControl: View {
    let timeline: SpotifyTimeline
    let binding: SpotifyBinding
    let onInteraction: (Bool) -> Void
    let submit: (Double, SpotifyBinding) -> Void
    @State private var draft: Double?
    @State private var captured: SpotifyBinding?

    private func clamp(_ value: Double) -> Double { min(timeline.max, max(timeline.min, value)) }

    var body: some View {
        VStack(spacing: 3) {
            Slider(value: Binding(get: { clamp(draft ?? timeline.position) }, set: {
                if captured == nil { captured = binding }
                draft = $0
            }), in: timeline.min...timeline.max) { editing in
                onInteraction(editing)
                if editing { captured = binding }
                else {
                    if let draft, let captured, captured == binding { submit(clamp(draft), captured) }
                    draft = nil; captured = nil
                }
            }
            .tint(Desk.signal).accessibilityLabel("Spotify playback position")
            .accessibilityValue(time(draft ?? timeline.position))
            .accessibilityAdjustableAction { direction in
                guard captured == nil else { return }
                let delta: Double
                switch direction {
                case .increment: delta = 10
                case .decrement: delta = -10
                @unknown default: return
                }
                submit(clamp(timeline.position + delta), binding)
            }.accessibilityIdentifier("spotify-position")
            HStack {
                Text(time(draft ?? timeline.position))
                Spacer()
                Text(time(timeline.duration))
            }.font(.caption.monospacedDigit()).foregroundStyle(Desk.pearl.opacity(0.75))
        }
        .onDisappear { draft = nil; captured = nil; onInteraction(false) }
    }

    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "–:––" }
        let whole = Int(max(0, min(604800, seconds)))
        return whole >= 3600 ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
            : String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
