import SwiftUI
import Combine

@main
struct BedsideApp: App {
    @State private var model = RemoteModel()
    @AppStorage("theme") private var theme = "dark"
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .preferredColorScheme(theme == "light" ? .light : theme == "dark" ? .dark : nil)
                .tint(Desk.accent)
                .onChange(of: phase, initial: true) { _, value in model.setActive(value != .background) }
        }
    }
}

struct RootView: View {
    let model: RemoteModel
    @State private var tab = "remote"
    @State private var settings = false
    @State private var draft = ""
    @State private var updates = ReleaseUpdates()
    @Environment(\.scenePhase) private var phase
    @AppStorage("automaticUpdateChecks") private var automaticUpdateChecks = true
    @AppStorage("pendingYouTubeLink") private var pendingYouTubeLink = ""

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                RemoteView(model: model, visible: tab == "remote" && !settings,
                           devices: { tab = "devices" }, queue: { tab = "queue" },
                           settings: { settings = true }, updateAvailable: updates.available != nil)
                    .toolbar(.hidden, for: .navigationBar)
                    .toolbar(.hidden, for: .tabBar)
            }
            .tabItem { Label("Remote", systemImage: "cursorarrow") }
            .tag("remote")

            NavigationStack {
                QueueView(model: model, draft: $draft)
                    .toolbar(.visible, for: .tabBar)
                    .safeAreaInset(edge: .top) { RemoteNotice(model: model).padding(.horizontal, 18) }
            }
                .tabItem { Label("Queue", systemImage: "list.bullet") }
                .tag("queue")

            NavigationStack {
                DevicesView(model: model)
                    .toolbar(.visible, for: .tabBar)
                    .safeAreaInset(edge: .top) { RemoteNotice(model: model).padding(.horizontal, 18) }
            }
                .tabItem { Label("Devices", systemImage: "desktopcomputer") }
                .tag("devices")
        }
        .onChange(of: model.needsComputerChoice, initial: true) { _, choice in
            if choice && tab == "remote" { tab = "devices" }
        }
        .sheet(isPresented: $settings) { SettingsView(updates: updates) }
        .task(id: phase) {
            if phase == .active, automaticUpdateChecks, !model.isPreview { await updates.check() }
        }
        .onChange(of: pendingYouTubeLink, initial: true) { _, value in
            guard let canonical = youtubeURL(value) else { return }
            pendingYouTubeLink = ""
            draft = canonical
            tab = "queue"
        }
        .onOpenURL { url in
            guard url.scheme == "bedsideremote", url.host == "youtube",
                  url.path.isEmpty, url.user == nil, url.password == nil, url.port == nil,
                  let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let query = parts.queryItems, query.count == 1, query[0].name == "url",
                  let raw = query[0].value, let canonical = youtubeURL(raw) else { return }
            draft = canonical
            tab = "queue"
        }
    }
}

private struct RemoteNotice: View {
    let model: RemoteModel

    var body: some View {
        if let message = model.message {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle").foregroundStyle(Desk.accent).accessibilityHidden(true).padding(.top, 12)
                Text(message).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 12).accessibilityIdentifier("remote-notice")
                Spacer(minLength: 0)
                Button("Dismiss notice", systemImage: "xmark") { model.message = nil }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }.padding(.horizontal, 10)
                .background(.background, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

private struct RemoteView: View {
    let model: RemoteModel
    let visible: Bool
    let devices: () -> Void
    let queue: () -> Void
    let settings: () -> Void
    let updateAvailable: Bool
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("invertVerticalScroll") private var invertVerticalScroll = false
    @AppStorage("sensitivity") private var sensitivity = 1.5
    @AppStorage("haptics") private var haptics = false
    @AppStorage("ambientAnimation") private var ambientAnimation = true
    @AppStorage("reduceRemoteMotion") private var reduceRemoteMotion = false
    @AppStorage("reduceDockTransparency") private var reduceDockTransparency = false
    @State private var sheet: Sheet?
    @State private var draft = DeskDraft()
    @State private var editingInline = false
    @State private var pointerHeld = false
    @State private var controlHeld = false
    @State private var playbackHeld = false
    @State private var surface: ContextRemoteSurface = .universal
    @State private var followsSpotify = true
    private var playback: Bool { surface == .browser }
    private var spotifySurface: Bool { surface == .spotify }
    private var contextBlocked: Bool {
        !visible || phase != .active || sheet != nil || pendingDestination != nil ||
            editingInline || pointerHeld || controlHeld || playbackHeld
    }
    @State private var arrivalID = UUID().uuidString
    @State private var didRequestArrival = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var pendingDestination: Destination?

    private enum Sheet: String, Identifiable {
        case keyboard, windows, apps, more
        var id: String { rawValue }
    }
    private enum Destination { case keyboard, windows, playback, spotify, follow, devices, queue, settings }

    private func detents(for value: Sheet) -> Set<PresentationDetent> {
        (value == .apps || value == .more) && !textSize.isAccessibilitySize ? [.medium, .large] : [.large]
    }

    private var browserSurfaceVisible: Bool {
        visible && phase == .active && (sheet == nil || sheet == .windows) && pendingDestination == nil
    }

    private var policy: RemotePresentationPolicy {
        RemotePresentationPolicy(visible: visible, active: phase == .active, connected: model.connected,
                                 eligibleSurface: spotifySurface ? model.spotifyBinding != nil && model.spotifyPlayback != nil :
                                    !playback || model.browserBinding != nil && model.browserPlayback != nil,
                                 modal: sheet != nil || pendingDestination != nil,
                                 interacting: editingInline || pointerHeld || controlHeld || playbackHeld,
                                 lowPower: lowPower, reduceMotion: systemReduceMotion || reduceRemoteMotion,
                                 reduceTransparency: reduceTransparency, highContrast: contrast == .increased,
                                 ambientEnabled: ambientAnimation, opaqueDock: reduceDockTransparency)
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 8) {
                if model.message != nil {
                    if textSize.isAccessibilitySize {
                        ScrollView { RemoteNotice(model: model) }
                            .scrollBounceBehavior(.basedOnSize)
                            .frame(maxHeight: min(112, max(48, proxy.size.height * 0.22)))
                    } else { RemoteNotice(model: model) }
                }
                if spotifySurface {
                    SpotifyPlaybackView(model: model, ambient: policy.allowAmbient,
                                        arrival: didRequestArrival && policy.allowArrival, arrivalID: arrivalID,
                                        onInteraction: { playbackHeld = $0 })
                        .disabled(!visible || phase != .active || sheet != nil)
                        .onDisappear { playbackHeld = false }
                } else if playback {
                    PlaybackView(model: model, ambient: policy.allowAmbient,
                                 arrival: didRequestArrival && policy.allowArrival,
                                 arrivalID: arrivalID, onInteraction: { playbackHeld = $0 })
                        .disabled(!browserSurfaceVisible || sheet != nil)
                        .onDisappear { playbackHeld = false }
                } else {
                    contactPlate(sideBySide: editingInline && proxy.size.height < 210 && proxy.size.width > 400)
                    if !editingInline { mouseButtons }
                }
            }
            .padding(.horizontal, 10).padding(.top, 6)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .safeAreaInset(edge: .bottom, spacing: 6) { dock.padding(.horizontal, 10).padding(.bottom, 4) }
        .background(Desk.paper.ignoresSafeArea())
        .onAppear {
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            // Capture-only fixture starts on the requested playback surface. Live sessions never
            // infer foreground authorization from a selected browser tab.
            if model.isPreview && model.browserPlayback != nil { surface = .browser; followsSpotify = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onChange(of: model.selectedID) { _, _ in
            draft.clear(); editingInline = false; sheet = nil; surface = .universal; followsSpotify = true
            pointerHeld = false; controlHeld = false; playbackHeld = false; didRequestArrival = false; pendingDestination = nil
        }
        .onChange(of: model.connected) { _, online in
            if !online {
                editingInline = false; sheet = nil; pointerHeld = false; controlHeld = false; playbackHeld = false
                didRequestArrival = false; pendingDestination = nil; surface = .universal; followsSpotify = true
            }
        }
        .onChange(of: sheet?.id) { _, value in
            if value != nil { editingInline = false; pointerHeld = false; controlHeld = false; playbackHeld = false; didRequestArrival = false }
        }
        .onChange(of: visible) { _, shown in if !shown { editingInline = false; pointerHeld = false; controlHeld = false; playbackHeld = false; didRequestArrival = false } }
        .onChange(of: phase) { _, value in if value != .active { editingInline = false; pointerHeld = false; controlHeld = false; playbackHeld = false; didRequestArrival = false } }
        .onChange(of: policy.allowArrival) { _, allowed in if !allowed { didRequestArrival = false } }
        .onChange(of: model.browserBinding) { _, _ in playbackHeld = false; didRequestArrival = false }
        .onChange(of: model.spotifyBinding) { _, _ in
            if !playbackHeld { reconcileSpotify() }
        }
        .onChange(of: contextBlocked) { _, blocked in if !blocked { reconcileSpotify() } }
        .onChange(of: followsSpotify) { _, following in if following { reconcileSpotify() } }
        .onChange(of: visible && phase == .active && sheet == nil, initial: true) { _, shown in model.setDeskVisible(shown) }
        .onChange(of: browserSurfaceVisible, initial: true) { _, shown in model.setBrowserVisible(shown) }
        .onChange(of: spotifySurface && visible && phase == .active && sheet == nil && pendingDestination == nil && !editingInline, initial: true) { _, shown in
            model.setSpotifyControlsVisible(shown)
        }
        .onDisappear { model.setSpotifyControlsVisible(false); model.setDeskVisible(false); model.setBrowserVisible(false) }
        .sheet(item: $sheet, onDismiss: completeDestination) { value in
            NavigationStack {
                Group {
                    switch value {
                    case .keyboard: keyboard
                    case .windows: windows
                    case .apps: appSelector
                    case .more: moreOptions
                    }
                }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sheet = nil } } }
            }
            .presentationDetents(detents(for: value))
            .presentationDragIndicator(.visible)
        }
    }

    private func contactPlate(sideBySide: Bool) -> some View {
        let padTarget = TrackpadTarget(deviceID: model.selectedID)
        return ContactPlate(connected: model.connected, computerName: model.current?.name,
                            sending: model.pendingActions.contains("input.text"),
                            canSend: model.connected && draft.ticket(for: model.selectedID) != nil,
                            ambient: policy.allowAmbient, arrival: didRequestArrival && policy.allowArrival, arrivalID: arrivalID,
                            sideBySide: sideBySide, editing: $editingInline, draft: draftBinding, send: submitDraft) {
            Trackpad(enabled: model.connected && visible && sheet == nil && phase == .active, supportsDrag: model.supportsDrag,
                     sensitivity: min(3, max(0.5, sensitivity)), invertVerticalScroll: invertVerticalScroll,
                     haptics: haptics, deviceID: model.selectedID, onContact: { held in
                         if padTarget.matches(model.selectedID) { pointerHeld = held }
                     }) {
                guard padTarget.matches(model.selectedID), model.connected else { return }
                let release = $0 == "input.drag" && $1["phase"] as? String == "end"
                guard release || (visible && phase == .active && sheet == nil) else { return }
                model.send($0, $1)
            }
            .id(padTarget)
        }
    }

    private var mouseButtons: some View {
        let target = TrackpadTarget(deviceID: model.selectedID)
        return HStack(spacing: 4) {
            Button {
                guard target.matches(model.selectedID), visible, phase == .active else { return }
                model.send("input.click", ["button": "left"])
            } label: {
                Label("Left click", systemImage: "cursorarrow.click")
                    .labelStyle(.iconOnly).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            Button {
                guard target.matches(model.selectedID), visible, phase == .active else { return }
                model.send("input.click", ["button": "right"])
            } label: {
                Label("Right click", systemImage: "cursorarrow.click.2")
                    .labelStyle(.iconOnly).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
        }
        .buttonStyle(TransportActionStyle(onPressed: { controlHeld = $0 })).foregroundStyle(Desk.pearl)
        .background(Desk.ink, in: RoundedRectangle(cornerRadius: 14))
        .disabled(!model.connected || sheet != nil || pointerHeld)
    }

    private var dock: some View {
        RemoteDockSurface(useGlass: policy.allowGlass, showTarget: !editingInline) {
            targetStrip
        } navigation: {
            if editingInline {
                // The native keyboard already uses considerable height. Keep the same pad
                // and draft mounted, but make the bottom dock a compact two-key rail.
                HStack(spacing: 6) {
                    Button { toggleKeyboard() } label: {
                        Label("Hide text input", systemImage: "keyboard.chevron.compact.down")
                            .labelStyle(.iconOnly).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("plate-keyboard")
                    Button { sheet = .keyboard } label: {
                        Label("PC keyboard", systemImage: "command").labelStyle(.iconOnly)
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("plate-advanced-keyboard")
                }.disabled(pointerHeld)
            } else {
                // Avoid squeezing VoiceOver/Dynamic Type labels into four narrow cells.
                let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
                layout {
                    HStack(spacing: 2) {
                        dockButton("Touchpad", "cursorarrow", selected: !playback && !spotifySurface) { showPlayback(false) }
                            .accessibilityIdentifier("remote-touchpad")
                        dockButton("Apps", "square.grid.2x2", selected: playback || spotifySurface) { sheet = .apps }
                            .accessibilityIdentifier("remote-apps")
                    }
                    HStack(spacing: 2) {
                        dockButton("Keyboard", "keyboard", selected: false) { toggleKeyboard() }
                            .disabled(!model.connected).accessibilityIdentifier("plate-keyboard")
                        dockButton("More", "ellipsis", selected: false) { sheet = .more }
                            .accessibilityIdentifier("remote-more")
                    }
                }.disabled(pointerHeld || playbackHeld)
            }
        }
    }

    private var targetStrip: some View {
        let arrangement = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(spacing: 6))
        return arrangement {
            if let computer = model.current {
                Button(action: devices) {
                    Label(computer.name, systemImage: model.connected ? "checkmark.circle.fill" : "desktopcomputer")
                        .font(.subheadline.weight(.semibold)).lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                        .frame(minHeight: 44)
                }.buttonStyle(.plain)
                 .accessibilityValue(model.connected ? "Connected" : "Disconnected")
                 .accessibilityIdentifier("remote-computer")
                if !model.connected {
                    Button("Reconnect", systemImage: "arrow.clockwise") { model.reconnect() }
                        .labelStyle(.titleOnly).font(.footnote.weight(.semibold)).frame(minHeight: 44)
                }
            } else if model.checkingComputers {
                Text("Checking computers…").font(.footnote)
            } else {
                Button(model.computers.isEmpty ? "Pair a computer" : "Choose computer", action: devices)
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                if model.computers.isEmpty { GuideLauncher(firstUse: true) }
            }
            if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
            if !editingInline && model.connected {
                if model.foregroundApp == .spotify {
                    Label("Spotify", systemImage: "music.note").font(.caption)
                        .accessibilityLabel(model.spotifyBinding != nil ? "Verified Spotify target" : "Spotify in focus; dedicated controls unavailable")
                        .accessibilityIdentifier("remote-foreground")
                }
                if model.browserPlayback != nil || model.snapshot?.sessions.isEmpty == false || playback {
                    Button {
                        showPlayback(!playback)
                    } label: {
                        Label(playback ? "Touchpad" : model.browserPlayback?.platform.capitalized ?? "Browser", systemImage: playback ? "cursorarrow" : "play.rectangle")
                            .font(.caption.weight(.semibold)).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).accessibilityLabel(playback ? "Return to touchpad" : "Browser playback")
                    .accessibilityIdentifier("remote-playback").disabled(pointerHeld || playbackHeld)
                }
            }
        }
        .disabled(pointerHeld || playbackHeld)
    }

    private func dockButton(_ title: String, _ symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { RemoteDockLabel(title: title, symbol: symbol, selected: selected) }
            .buttonStyle(.plain).accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func toggleKeyboard() {
        guard model.connected, !pointerHeld, !playbackHeld else { return }
        if playback || spotifySurface { applySurface(.universal) }
        // Animate the existing contact plate's composer geometry and matched dock shape.
        // No command, endpoint or target change follows from this animation.
        withAnimation(systemReduceMotion || reduceRemoteMotion || lowPower ? nil : .spring(response: 0.30, dampingFraction: 0.9)) {
            editingInline.toggle()
        }
    }

    private func applySurface(_ requested: ContextRemoteSurface) {
        guard requested != surface else { return }
        // Replace obsolete controls immediately. Only decorative aperture arrival animates.
        surface = requested
        arrivalID = UUID().uuidString
        didRequestArrival = policy.allowArrival
    }

    private func reconcileSpotify() {
        let desired = SpotifyFollowPolicy.surface(current: surface, following: followsSpotify,
            verifiedSpotify: model.spotifyBinding != nil && model.spotifyPlayback != nil,
            blocked: contextBlocked, connected: model.connected)
        applySurface(desired)
    }

    private func showPlayback(_ requested: Bool) {
        guard !pointerHeld, !playbackHeld else { return }
        followsSpotify = false // Explicit manual pin. Never let a foreground hint override it.
        editingInline = false
        applySurface(requested ? .browser : .universal)
    }

    private func choose(_ destination: Destination) {
        pendingDestination = destination
        sheet = nil
    }

    private func completeDestination() {
        guard let next = pendingDestination else { return }
        pendingDestination = nil
        switch next {
        case .keyboard: sheet = .keyboard
        case .windows: sheet = .windows
        case .playback: showPlayback(true)
        case .spotify: followsSpotify = false; editingInline = false; applySurface(.spotify)
        case .follow: followsSpotify = true; editingInline = false; reconcileSpotify()
        case .devices: devices()
        case .queue: queue()
        case .settings: settings()
        }
    }

    private var appSelector: some View {
        let device = model.selectedID
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if model.browserPlayback != nil || model.snapshot?.sessions.isEmpty == false {
                    Button("Browser playback", systemImage: "play.rectangle") { choose(.playback) }
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                }
                if model.catalog?.controls.contains("targetedSpotifyV1") == true {
                    Button("Spotify controls", systemImage: "music.note") { choose(.spotify) }
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                } else if model.foregroundApp == .spotify {
                    Label("Spotify is in focus", systemImage: "music.note").font(.headline)
                    Text("Use the touchpad or Windows controls. No verified Spotify player.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text("Open on Windows").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(model.catalog?.apps ?? []) { app in
                    Button(app.name, systemImage: "arrow.up.right.square") {
                        guard device != nil, device == model.selectedID, visible, phase == .active, model.connected else { return }
                        model.send("app.launch", ["appId": app.appId])
                        sheet = nil
                    }.frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                }
                if model.catalog?.apps.isEmpty != false {
                    Text("No apps reported by this computer.").font(.footnote).foregroundStyle(.secondary)
                }
            }.padding(20)
        }.navigationTitle("Apps").navigationBarTitleDisplayMode(.inline)
    }

    private var moreOptions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if model.catalog?.controls.contains("targetedSpotifyV1") == true {
                    Button("Follow verified foreground", systemImage: followsSpotify ? "checkmark.circle.fill" : "scope") {
                        choose(.follow)
                    }.frame(minHeight: 44).accessibilityIdentifier("remote-follow-foreground")
                }
                Button("Touch Bar", systemImage: "rectangle.split.3x1") { choose(.windows) }
                    .frame(minHeight: 44).disabled(!model.connected).accessibilityIdentifier("open-touch-bar")
                Button("PC keyboard", systemImage: "command") { choose(.keyboard) }
                    .frame(minHeight: 44).disabled(!model.connected).accessibilityIdentifier("remote-advanced-keyboard")
                Button("Queue", systemImage: "list.bullet") { choose(.queue) }.frame(minHeight: 44)
                Button("Devices", systemImage: "desktopcomputer") { choose(.devices) }.frame(minHeight: 44)
                Button(updateAvailable ? "Settings · Update available" : "Settings", systemImage: "gearshape") { choose(.settings) }
                    .frame(minHeight: 44).accessibilityIdentifier("remote-settings")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }.accessibilityIdentifier("remote-more-options").navigationTitle("More").navigationBarTitleDisplayMode(.inline)
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var draftBinding: Binding<String> {
        // Capture the PC represented by this field, not whatever is selected when IME events arrive.
        let device = model.selectedID
        return Binding(get: { draft.text }, set: { value in
            guard model.connected, device == model.selectedID else { return }
            draft.edit(value, on: device)
        })
    }

    private func submitDraft() {
        guard visible, phase == .active, model.connected,
              (sheet == nil || sheet == .keyboard),
              !model.pendingActions.contains("input.text"),
              let ticket = draft.ticket(for: model.selectedID) else { return }
        // RemoteModel enqueues immediately on the main actor. Only the matching ACK invokes this
        // closure; a change of connection generation cancels the pending callback without replay.
        model.send("input.text", ["text": ticket.text]) {
            draft.accept(ticket, selected: model.selectedID)
        }
    }

    private var keyboard: some View {
        let extended = model.catalog?.controls.contains("keyStudio") == true
        let device = model.selectedID
        return KeyStudio(extended: extended, connected: model.connected,
                         sending: model.pendingActions.contains("input.text"), feedback: model.message, draft: draftBinding, sendText: submitDraft) { key, modifiers in
            guard device != nil, device == model.selectedID, visible, phase == .active, sheet == .keyboard, model.connected else { return }
            if extended {
                model.send("input.keystroke", ["key": key, "modifiers": modifiers])
            } else if KeyBank.legacy.contains(key), modifiers.isEmpty {
                model.send("input.key", ["key": key == "start" ? "home" : key])
            }
        }
    }

    private var windows: some View {
        let device = model.selectedID
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PanelHeading(title: "PC controls", detail: model.current?.name ?? "Connect a computer to use these controls.")
                Text("Windows media").font(.headline)
                HStack {
                    systemKey("Previous", "backward.end.fill", "previous")
                    systemKey("Play or pause", "playpause.fill", "playPause")
                    systemKey("Next", "forward.end.fill", "next")
                }.buttonStyle(.bordered)
                Divider()
                Text("Windows volume").font(.headline)
                HStack {
                    systemKey("Lower Windows volume", "speaker.minus", "volumeDown")
                    systemKey("Mute or unmute Windows", "speaker.slash", "mute")
                    systemKey("Raise Windows volume", "speaker.plus", "volumeUp")
                }
                Divider()
                Text("Windows navigation").font(.headline)
                pad(action: model.catalog?.controls.contains("desktopNavigation") == true ? "input.navigate" : "input.key", device: device)
                Button("Windows Start", systemImage: "square.grid.2x2") { navigate("input.key", "home", nil, device: device) }
                    .frame(minHeight: 44)
                if model.snapshot?.activeSessionId != nil {
                    Divider()
                    Text("Browser navigation").font(.headline)
                    pad(action: "browser.navigate", binding: model.browserBinding, device: device).id(model.browserBinding?.revision).disabled(model.browserBinding == nil)
                }
            }.padding(18)
        }
        .background(Desk.paper)
        .disabled(!model.connected)
        .accessibilityIdentifier("touch-bar-controls")
        .navigationTitle("Touch Bar")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func systemKey(_ label: String, _ symbol: String, _ command: String) -> some View {
        let device = model.selectedID
        return Button {
            guard device != nil, device == model.selectedID, visible, phase == .active, sheet == .windows, model.connected else { return }
            model.send("media.command", ["command": command])
        } label: {
            Image(systemName: symbol).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier("touch-bar-\(command)")
    }

    private func pad(action: String, binding: BrowserBinding? = nil, device: String?) -> some View {
        VStack(spacing: 4) {
            keyButton("Up", "chevron.up", "up", action, binding, device: device)
            HStack(spacing: 8) {
                keyButton("Left", "chevron.left", "left", action, binding, device: device)
                keyButton("Enter", "return", "enter", action, binding, device: device)
                keyButton("Right", "chevron.right", "right", action, binding, device: device)
            }
            keyButton("Down", "chevron.down", "down", action, binding, device: device)
            Button("Back", systemImage: "arrow.uturn.backward") { navigate(action, "escape", binding, device: device) }
                .frame(minHeight: 44)
        }.frame(maxWidth: .infinity).padding(.vertical, 8).background(.background, in: RoundedRectangle(cornerRadius: 12))
    }

    private func navigate(_ action: String, _ key: String, _ binding: BrowserBinding?, device: String?) {
        guard device != nil, device == model.selectedID, visible, phase == .active, sheet == .windows, model.connected else { return }
        if action == "browser.navigate" { model.browserNavigate(key, binding: binding) }
        else { model.send(action, ["key": key]) }
    }

    private func keyButton(_ label: String, _ symbol: String, _ key: String, _ action: String, _ binding: BrowserBinding?, device: String?) -> some View {
        Button { navigate(action, key, binding, device: device) } label: {
            Image(systemName: symbol).frame(width: 55, height: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(label)
        .accessibilityIdentifier("nav-\(action)-\(key)")
    }
}

private struct PlaybackView: View {
    let model: RemoteModel
    let ambient: Bool
    let arrival: Bool
    let arrivalID: String
    let onInteraction: (Bool) -> Void
    @AppStorage("prioritizeEpisodeActions") private var prioritizeEpisodeActions = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center) {
                        if let player = model.browserPlayback, model.browserBinding != nil {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(player.platform.capitalized).font(.caption.weight(.semibold)).foregroundStyle(Desk.signal)
                                Text(player.title).font(.title2.weight(.semibold)).lineLimit(textSize.isAccessibilitySize ? 4 : 2)
                                    .accessibilityAddTraits(.isHeader)
                            }
                        } else {
                            Text("Browser playback").font(.headline)
                        }
                        Spacer(minLength: 0)
                        if let state = model.snapshot, state.sessions.count > 1 || state.activeSessionId == nil {
                            let device = model.selectedID
                            Menu("Choose browser tab", systemImage: "macwindow.on.rectangle") {
                                ForEach(state.sessions) { session in
                                    Button(session.title) {
                                        guard device != nil, device == model.selectedID, model.connected else { return }
                                        model.send("browser.select", ["sessionId": session.id])
                                    }
                                }
                            }
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                        }
                    }
                    if let player = model.browserPlayback, let binding = model.browserBinding {
                        Spacer(minLength: 10)
                        controls(player, binding: binding).id(binding.revision)
                        Spacer(minLength: 10)
                    } else {
                        Spacer(minLength: 16)
                        Image(systemName: "play.rectangle").font(.system(size: 44, weight: .light)).accessibilityHidden(true)
                        Text("No confirmed browser player").font(.title3.weight(.semibold))
                        Text("Select a browser tab or return to the touchpad. No command will be sent to a different player.")
                            .font(.subheadline).foregroundStyle(Desk.pearl.opacity(0.75))
                        Spacer(minLength: 16)
                    }
                    volume
                }
                .padding(18).frame(minHeight: proxy.size.height)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("browser-controls")
        }
        .foregroundStyle(Desk.pearl)
        .background {
            Desk.ink
            Platter(connected: model.connected && model.browserBinding != nil).opacity(0.55)
            ApertureLight(ambient: ambient, arrival: arrival, identity: arrivalID)
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28).strokeBorder(Desk.pearl.opacity(0.15)).allowsHitTesting(false)
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: model.browserBinding) { _, _ in onInteraction(false) }
        .onDisappear { onInteraction(false) }
    }

    private func controls(_ player: Snapshot.Playback, binding: BrowserBinding) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if prioritizeEpisodeActions { contextActions(player, binding: binding) }
            if player.capabilities.contains("seek"), player.duration.isFinite, player.duration > 0 {
                GuardedTimeline(player: player, binding: binding, onInteraction: onInteraction) { position, captured in
                    model.browser("seek", position: position, binding: captured)
                }.id(binding.revision)
            }
            HStack(spacing: 10) {
                if player.capabilities.contains("seek"), player.duration.isFinite, player.duration > 0 {
                    TransportKey(label: "Back ten seconds", symbol: "gobackward.10", onPressed: onInteraction) {
                        model.browser("seek", position: max(0, player.position - 10), binding: binding)
                    }.accessibilityIdentifier("browser-seek-back")
                }
                if player.capabilities.contains("playPause") {
                    TransportKey(label: player.paused ? "Play" : "Pause", symbol: player.paused ? "play.fill" : "pause.fill", primary: true, onPressed: onInteraction) {
                        model.browser("playPause", binding: binding)
                    }.accessibilityIdentifier("browser-play-pause")
                }
                if player.capabilities.contains("seek"), player.duration.isFinite, player.duration > 0 {
                    TransportKey(label: "Forward ten seconds", symbol: "goforward.10", onPressed: onInteraction) {
                        model.browser("seek", position: min(player.duration, player.position + 10), binding: binding)
                    }.accessibilityIdentifier("browser-seek-forward")
                }
            }
            if !prioritizeEpisodeActions { contextActions(player, binding: binding) }
            if player.capabilities.contains("fullscreen") {
                Button("Exit fullscreen", systemImage: "arrow.down.right.and.arrow.up.left") {
                    model.browser("fullscreen", binding: binding)
                }.font(.subheadline).frame(minHeight: 44)
            }
            if let error = player.error { Text(error).font(.caption).foregroundStyle(.red) }
            if player.platform == "youtube", let state = model.snapshot {
                let position = state.queue.firstIndex { $0.id == state.currentEntryId }
                if let item = state.queue.dropFirst(position.map { $0 + 1 } ?? 0).first {
                    Text("Up next · \(item.title)").font(.caption).lineLimit(2)
                }
            }
        }
    }

    private struct Action {
        let command: String
        let label: String
        let symbol: String
    }

    @ViewBuilder private func contextActions(_ player: Snapshot.Playback, binding: BrowserBinding) -> some View {
        let actions = contextual(player)
        if !actions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(actions, id: \.command) { action in
                    Button {
                        model.browser(action.command, binding: binding)
                    } label: {
                        Label(action.label, systemImage: action.symbol)
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .padding(.horizontal, 12).contentShape(Rectangle())
                    }.buttonStyle(TransportActionStyle(onPressed: onInteraction))
                        .background(Desk.edge, in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityIdentifier("browser-\(action.command)")
                }
            }
        }
    }

    private func contextual(_ player: Snapshot.Playback) -> [Action] {
        var actions = [Action(command: "skipIntro", label: "Skip intro", symbol: "forward.end"),
                       Action(command: "skipRecap", label: "Skip recap", symbol: "forward.end"),
                       Action(command: "nextEpisode", label: "Next episode", symbol: "play.rectangle")]
        if player.platform == "netflix" {
            actions.append(Action(command: player.capabilities.contains("audio") ? "audio" : "subtitles", label: "Audio & subtitles", symbol: "captions.bubble"))
        } else {
            actions.append(Action(command: "subtitles", label: "Subtitles", symbol: "captions.bubble"))
            actions.append(Action(command: "audio", label: "Audio", symbol: "speaker.wave.2"))
        }
        return actions.filter { player.capabilities.contains($0.command) }
    }

    private var volume: some View {
        let device = model.selectedID
        return VStack(alignment: .leading, spacing: 6) {
            Text("Windows volume").font(.caption.weight(.semibold)).foregroundStyle(Desk.pearl.opacity(0.76))
            HStack(spacing: 8) {
                ForEach([Action(command: "volumeDown", label: "Lower Windows volume", symbol: "speaker.minus"),
                         Action(command: "mute", label: "Mute or unmute Windows", symbol: "speaker.slash"),
                         Action(command: "volumeUp", label: "Raise Windows volume", symbol: "speaker.plus")], id: \.command) { item in
                    TransportKey(label: item.label, symbol: item.symbol, onPressed: onInteraction) {
                        guard device != nil, device == model.selectedID, model.connected else { return }
                        model.send("media.command", ["command": item.command])
                    }.accessibilityIdentifier("browser-volume-\(item.command)")
                }
            }
        }.disabled(!model.connected)
    }

}

/// The draft lives inside a view keyed by the rendered lease revision. An old slider's
/// final callback cannot read a different lease's state. RemoteModel still verifies the
/// captured ticket, actual capability and current lease immediately before sending.
private struct GuardedTimeline: View {
    let player: Snapshot.Playback
    let binding: BrowserBinding
    let onInteraction: (Bool) -> Void
    let submit: (Double, BrowserBinding) -> Void
    @State private var seek: Double?
    @State private var seekBinding: BrowserBinding?

    var body: some View {
        VStack(spacing: 3) {
            Slider(value: Binding(get: { min(player.duration, max(0, seek ?? player.position)) }, set: {
                if seekBinding == nil { seekBinding = binding }
                seek = $0
            }), in: 0...player.duration) { editing in
                onInteraction(editing)
                if editing { seekBinding = binding }
                else {
                    if let position = seek, let captured = seekBinding, captured == binding {
                        submit(position, captured)
                    }
                    seek = nil
                    seekBinding = nil
                }
            }
            .tint(Desk.signal).accessibilityLabel("Playback position")
            .accessibilityValue(time(seek ?? player.position))
            .accessibilityAdjustableAction { direction in
                guard seekBinding == nil else { return }
                let delta: Double
                switch direction {
                case .increment: delta = 10
                case .decrement: delta = -10
                @unknown default: return
                }
                submit(min(player.duration, max(0, player.position + delta)), binding)
            }
            .accessibilityIdentifier("browser-position")
            HStack {
                Text(time(seek ?? player.position))
                Spacer()
                Text(time(player.duration))
            }.font(.caption.monospacedDigit()).foregroundStyle(Desk.pearl.opacity(0.75))
        }
        .onDisappear { seek = nil; seekBinding = nil; onInteraction(false) }
    }

    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "–:––" }
        let whole = Int(min(359999, max(0, seconds)))
        return whole >= 3600
            ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
            : String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
