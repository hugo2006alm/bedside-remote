import SwiftUI

/// The caller supplies no remote model, session, or command closure. All practice is local.
struct GuideLauncher: View {
    let firstUse: Bool
    @AppStorage("practiceGuideSeenV1") private var seen = false
    @State private var presenting = false

    var body: some View {
        Group {
            if !firstUse || !seen {
                Button {
                    presenting = true
                } label: {
                    if firstUse {
                        Label("Try the remote", systemImage: "questionmark.circle")
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    } else {
                        Label("Practice the controls", systemImage: "hand.draw")
                    }
                }
                .accessibilityHint("Try the controls on this phone without sending anything to a computer.")
                .accessibilityIdentifier(firstUse ? "guide-invitation" : "guide-replay")
            }
        }
        .sheet(isPresented: $presenting, onDismiss: { seen = true }) {
            PracticeGuide { presenting = false }
        }
    }
}

private struct PracticeGuide: View {
    let close: () -> Void
    @State private var step = 0
    @State private var draft = ""
    @State private var submitted = ""
    @State private var playing = true
    @FocusState private var editing: Bool
    @AccessibilityFocusState private var readingTitle: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("reduceRemoteMotion") private var reduceRemoteMotion = false

    private var title: String { ["Move the pointer", "Write with your phone", "Control playback"][step] }
    private var instruction: String {
        ["Slide a finger on the plate. The dot follows.",
         "Type a few words and send them to the practice screen.",
         "Pause or resume the practice player."][step]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Practice · \(step + 1) of 3").font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(title).font(.system(.title, design: .serif).weight(.medium))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($readingTitle)
                    Text(instruction).font(.body)
                    switch step {
                    case 0:
                        PracticePlate()
                    case 1:
                        Text(submitted.isEmpty ? "Practice screen" : submitted)
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 76)
                            .foregroundStyle(Desk.pearl).padding(10)
                            .background(Desk.ink, in: RoundedRectangle(cornerRadius: 16))
                            .accessibilityIdentifier("guide-screen")
                        TextField("Practice text", text: $draft, axis: .vertical)
                            .lineLimit(1...3).textFieldStyle(.roundedBorder)
                            .focused($editing)
                            .onChange(of: draft) { _, value in
                                if value.count > 120 { draft = String(value.prefix(120)) }
                            }
                        Button("Send to practice screen", systemImage: "arrow.up") {
                            submitted = draft
                            draft = ""
                            editing = false
                        }
                        .buttonStyle(.bordered).frame(minHeight: 44)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    default:
                        Button {
                            playing.toggle()
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: playing ? "pause.fill" : "play.fill").font(.title2)
                                Text(playing ? "Playing" : "Paused").font(.headline)
                            }
                            .frame(maxWidth: .infinity, minHeight: 110)
                            .foregroundStyle(Desk.pearl)
                            .background(Desk.ink, in: RoundedRectangle(cornerRadius: 16))
                        }
                        .accessibilityLabel(playing ? "Pause practice player" : "Resume practice player")
                        .accessibilityValue(playing ? "Playing" : "Paused")
                        .accessibilityIdentifier("guide-player")
                    }
                    Text("Practice only. Nothing is sent to a computer.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(step == 2 ? "Finish" : "Next") {
                        if step == 2 { close() } else {
                            editing = false
                            withAnimation(reduceMotion || reduceRemoteMotion ? nil : .easeInOut(duration: 0.24)) { step += 1 }
                            readingTitle = true
                        }
                    }.buttonStyle(.borderedProminent).frame(minHeight: 44)
                     .accessibilityIdentifier("guide-next")
                }.frame(maxWidth: 540, alignment: .leading)
                 .padding(22).frame(maxWidth: .infinity)
            }
            .background(Desk.paper)
            .navigationTitle(step == 0 ? "Bedside Remote" : "Practice the controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Skip", action: close) } }
        }
    }
}

private struct PracticePlate: View {
    @State private var point = UnitPoint.center
    @State private var anchor: UnitPoint?

    var body: some View {
        GeometryReader { proxy in
            let w = max(1, proxy.size.width - 32)
            let h = max(1, proxy.size.height - 32)
            ZStack {
                Desk.ink
                Platter(connected: false)
                Circle().fill(Desk.signal).frame(width: 14, height: 14)
                    .position(x: 16 + point.x * w, y: 16 + point.y * h)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { value in
                    let start = anchor ?? point
                    anchor = start
                    point = UnitPoint(x: min(1, max(0, start.x + value.translation.width / w)),
                                      y: min(1, max(0, start.y + value.translation.height / h)))
                }.onEnded { _ in anchor = nil })
        }
        .frame(height: 145)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Practice touchpad")
        .accessibilityValue("Horizontal \(Int(point.x * 100)) percent, vertical \(Int(point.y * 100)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: point.x = min(1, point.x + 0.1)
            case .decrement: point.x = max(0, point.x - 0.1)
            @unknown default: break
            }
        }
    }
}
