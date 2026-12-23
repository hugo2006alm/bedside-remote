import SwiftUI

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
                RemoteView(model: model, visible: tab == "remote" && !settings, devices: { tab = "devices" })
                    .navigationTitle("Bedside Remote")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        if model.computers.isEmpty {
                            ToolbarItem(placement: .topBarLeading) { GuideLauncher(firstUse: true) }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Settings", systemImage: "gearshape") { settings = true }
                                .accessibilityIdentifier("remote-settings")
                        }
                        if updates.available != nil {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Update available", systemImage: "arrow.down.circle.fill") { settings = true }
                            }
                        }
                    }
            }
            .tabItem { Label("Remote", systemImage: "cursorarrow") }
            .tag("remote")

            NavigationStack {
                QueueView(model: model, draft: $draft)
                    .safeAreaInset(edge: .top) { RemoteNotice(model: model).padding(.horizontal, 18) }
            }
                .tabItem { Label("Queue", systemImage: "list.bullet") }
                .tag("queue")

            NavigationStack {
                DevicesView(model: model)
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
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var phase
    @AppStorage("invertVerticalScroll") private var invertVerticalScroll = false
    @AppStorage("sensitivity") private var sensitivity = 1.5
    @AppStorage("haptics") private var haptics = false
    @State private var sheet: Sheet?
    @State private var draft = DeskDraft()
    @State private var editingInline = false

    private enum Sheet: String, Identifiable {
        case keyboard, windows, playback
        var id: String { rawValue }
    }

    var body: some View {
        GeometryReader { proxy in
            let padTarget = TrackpadTarget(deviceID: model.selectedID)
            let compact = proxy.size.height < 500 || textSize.isAccessibilitySize
            VStack(alignment: .leading, spacing: 12) {
                if !compact {
                    deskHeader
                    RemoteNotice(model: model)
                }
                ContactPlate(connected: model.connected, computerName: model.current?.name,
                             sending: model.pendingActions.contains("input.text"),
                             canSend: model.connected && draft.ticket(for: model.selectedID) != nil,
                             padHeight: compact || editingInline ? max(90, min(148, proxy.size.height * 0.35)) :
                                 max(174, min(390, proxy.size.height * (model.snapshot?.playback == nil ? 0.48 : 0.32))),
                             editing: $editingInline, draft: draftBinding, send: submitDraft) {
                    Trackpad(enabled: model.connected && visible && sheet == nil && phase == .active, supportsDrag: model.supportsDrag,
                             sensitivity: min(3, max(0.5, sensitivity)), invertVerticalScroll: invertVerticalScroll,
                             haptics: haptics, deviceID: model.selectedID) {
                        guard padTarget.matches(model.selectedID) else { return }
                        model.send($0, $1)
                    }
                    .id(padTarget)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if compact {
                            deskHeader
                            RemoteNotice(model: model)
                        }
                        touchBar
                        VStack(spacing: 0) {
                            HStack(spacing: 0) {
                                icon("Key Studio", "command") { sheet = .keyboard }
                                    .accessibilityIdentifier("Keyboard")
                                icon("Escape", "escape") { model.send("input.key", ["key": "escape"]) }
                            }
                            Divider()
                            HStack(spacing: 0) {
                                Menu {
                                    ForEach(model.catalog?.apps ?? []) { app in
                                        Button(app.name) { model.send("app.launch", ["appId": app.appId]) }
                                    }
                                } label: {
                                    Label("Apps", systemImage: "square.grid.2x2").frame(maxWidth: .infinity, minHeight: 46)
                                }
                                .accessibilityLabel("Open media apps")
                                .disabled(model.catalog?.apps.isEmpty != false)
                                icon("Start", "square.grid.2x2.fill") { model.send("input.key", ["key": "home"]) }
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .background(.background, in: RoundedRectangle(cornerRadius: 12))
                        .disabled(!model.connected)
                        if model.snapshot?.playback != nil || model.snapshot?.sessions.isEmpty == false {
                            if compact {
                                Button("Browser playback", systemImage: "play.square") { sheet = .playback }.frame(minHeight: 44)
                            } else { PlaybackView(model: model) }
                        }
                    }
                }.scrollBounceBehavior(.basedOnSize)
                    .accessibilityIdentifier("remote-actions")
            }
            .padding(.horizontal, 18).padding(.vertical, 8)
        }
        .background(Desk.paper)
        .onChange(of: model.selectedID) { _, _ in draft.clear(); editingInline = false; sheet = nil }
        .onChange(of: model.connected) { _, online in if !online { editingInline = false; sheet = nil } }
        .onChange(of: sheet?.id) { _, value in if value != nil { editingInline = false } }
        .onChange(of: visible) { _, shown in if !shown { editingInline = false } }
        .onChange(of: phase) { _, value in if value != .active { editingInline = false } }
        .onChange(of: visible && phase == .active && sheet == nil, initial: true) { _, shown in model.setDeskVisible(shown) }
        .onChange(of: visible && phase == .active && sheet != .keyboard, initial: true) { _, shown in model.setBrowserVisible(shown) }
        .onDisappear { model.setDeskVisible(false); model.setBrowserVisible(false) }
        .sheet(item: $sheet) { value in
            NavigationStack {
                Group {
                    switch value {
                    case .keyboard: keyboard
                    case .windows: windows
                    case .playback: ScrollView { PlaybackView(model: model).padding() }
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { sheet = nil } }
                }
            }
        }
    }

    private var deskHeader: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text("Touchpad").font(.system(.title, design: .default).weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                if let computer = model.current {
                    HStack(spacing: 6) {
                        Label(computer.name, systemImage: model.connected ? "checkmark.circle.fill" : "desktopcomputer")
                            .lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                            .accessibilityValue(model.connected ? "Connected" : "Disconnected")
                            .accessibilityIdentifier("remote-computer")
                        if model.foregroundApp == .spotify {
                            Label("Spotify", systemImage: "music.note").font(.caption).lineLimit(1)
                                .accessibilityLabel("Spotify in focus").accessibilityIdentifier("remote-foreground")
                        }
                    }
                } else {
                    Text(model.checkingComputers ? "Checking paired computers…" : model.computers.isEmpty ? "No computer paired" : "No computer selected")
                }
            }.font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if model.connected {
                Button("Switch computer", systemImage: "desktopcomputer") { devices() }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            } else if model.current != nil {
                Button("Reconnect", systemImage: "arrow.clockwise") { model.reconnect() }
                    .labelStyle(.titleOnly).controlSize(.small).buttonStyle(.bordered)
                    .frame(minHeight: 44).fixedSize(horizontal: true, vertical: false)
            } else if !model.checkingComputers {
                Button(model.computers.isEmpty ? "Pair a computer" : "Choose computer", action: devices)
                    .controlSize(.small).buttonStyle(.bordered).frame(minHeight: 44)
            }
        }
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var touchBar: some View {
        VStack(spacing: 0) {
            Button {
                sheet = .windows
            } label: {
                HStack(spacing: 8) {
                    Label("Touch Bar", systemImage: "rectangle.split.3x1").font(.subheadline.weight(.semibold))
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }.frame(minHeight: 44).padding(.horizontal, 12).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Open all media, Windows and browser navigation controls")
            .accessibilityIdentifier("open-touch-bar")
            Divider()
            HStack(spacing: 0) {
                barCommand("Previous", "backward.end", "previous")
                barCommand("Seek back", "gobackward.10", "seekBackward")
                barCommand("Play or pause", "playpause.fill", "playPause")
                barCommand("Seek forward", "goforward.10", "seekForward")
                barCommand("Next", "forward.end", "next")
            }
            Divider()
            HStack(spacing: 0) {
                barCommand("Lower volume", "speaker.minus", "volumeDown")
                barCommand("Mute or unmute", "speaker.slash", "mute")
                barCommand("Raise volume", "speaker.plus", "volumeUp")
            }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .disabled(!model.connected)
    }

    private func barCommand(_ title: String, _ symbol: String, _ command: String) -> some View {
        Button {
            media(command)
        } label: {
            Image(systemName: symbol).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("touch-bar-\(command)")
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
        return KeyStudio(extended: extended, connected: model.connected,
                         sending: model.pendingActions.contains("input.text"), feedback: model.message, draft: draftBinding, sendText: submitDraft) { key, modifiers in
            if extended {
                model.send("input.keystroke", ["key": key, "modifiers": modifiers])
            } else if KeyBank.legacy.contains(key), modifiers.isEmpty {
                model.send("input.key", ["key": key == "start" ? "home" : key])
            }
        }
    }

    private var windows: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PanelHeading(title: "PC controls", detail: model.current?.name ?? "Connect a computer to use these controls.")
                Text("Playback").font(.headline)
                HStack {
                    icon("Previous", "backward.end") { media("previous") }
                    icon("Play or pause", "playpause") { media("playPause") }
                    icon("Next", "forward.end") { media("next") }
                }.buttonStyle(.bordered)
                HStack {
                    icon("Seek back", "gobackward.10") { media("seekBackward") }
                    icon("Seek forward", "goforward.10") { media("seekForward") }
                }
                Divider()
                Text("Volume").font(.headline)
                HStack {
                    icon("Lower volume", "speaker.minus") { media("volumeDown") }
                    icon("Mute", "speaker.slash") { media("mute") }
                    icon("Raise volume", "speaker.plus") { media("volumeUp") }
                }
                Divider()
                Text("Windows navigation").font(.headline)
                pad(action: model.catalog?.controls.contains("desktopNavigation") == true ? "input.navigate" : "input.key")
                Button("Windows Start", systemImage: "square.grid.2x2") { model.send("input.key", ["key": "home"]) }
                    .frame(minHeight: 44)
                if model.snapshot?.activeSessionId != nil {
                    Divider()
                    Text("Browser navigation").font(.headline)
                    pad(action: "browser.navigate", binding: model.browserBinding).id(model.browserBinding?.revision).disabled(model.browserBinding == nil)
                }
            }.padding(18)
        }
        .background(Desk.paper)
        .disabled(!model.connected)
        .accessibilityIdentifier("touch-bar-controls")
        .navigationTitle("Touch Bar")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func media(_ command: String) { model.send("media.command", ["command": command]) }

    private func pad(action: String, binding: BrowserBinding? = nil) -> some View {
        VStack(spacing: 4) {
            keyButton("Up", "chevron.up", "up", action, binding)
            HStack(spacing: 8) {
                keyButton("Left", "chevron.left", "left", action, binding)
                keyButton("Enter", "return", "enter", action, binding)
                keyButton("Right", "chevron.right", "right", action, binding)
            }
            keyButton("Down", "chevron.down", "down", action, binding)
            Button("Back", systemImage: "arrow.uturn.backward") { navigate(action, "escape", binding) }
                .frame(minHeight: 44)
        }.frame(maxWidth: .infinity).padding(.vertical, 8).background(.background, in: RoundedRectangle(cornerRadius: 12))
    }

    private func navigate(_ action: String, _ key: String, _ binding: BrowserBinding?) {
        if action == "browser.navigate" { model.browserNavigate(key, binding: binding) }
        else { model.send(action, ["key": key]) }
    }

    private func keyButton(_ label: String, _ symbol: String, _ key: String, _ action: String, _ binding: BrowserBinding?) -> some View {
        Button { navigate(action, key, binding) } label: {
            Image(systemName: symbol).frame(width: 55, height: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(label)
        .accessibilityIdentifier("nav-\(action)-\(key)")
    }
}

private struct PlaybackView: View {
    let model: RemoteModel
    @State private var seek: Double?
    @State private var seekBinding: BrowserBinding?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let player = model.browserPlayback {
                    Text("\(player.platform.capitalized) · \(player.title)").font(.subheadline.bold()).lineLimit(1)
                } else {
                    Text("Browser playback").font(.subheadline.bold())
                }
                Spacer()
                if let state = model.snapshot, state.sessions.count > 1 || state.activeSessionId == nil {
                    Menu("Choose browser tab", systemImage: "macwindow.on.rectangle") {
                        ForEach(state.sessions) { session in
                            Button(session.title) { model.send("browser.select", ["sessionId": session.id]) }
                        }
                    }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
            }
            if let player = model.browserPlayback {
                controls(player, binding: model.browserBinding).id(model.browserBinding?.revision).disabled(model.browserBinding == nil)
            }
        }
        .padding(8)
        .padding(.vertical, 5)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: model.browserBinding) { _, _ in seek = nil; seekBinding = nil }
    }

    private func controls(_ player: Snapshot.Playback, binding: BrowserBinding?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if player.duration.isFinite && player.duration > 0 {
                Slider(value: Binding(get: { min(player.duration, max(0, seek ?? player.position)) },
                                      set: { if seekBinding == nil { seekBinding = binding }; seek = $0 }), in: 0...player.duration) { editing in
                    if editing { seekBinding = binding }
                    else {
                        if let position = seek, let captured = seekBinding {
                            model.browser("seek", position: position, binding: captured)
                        }
                        seek = nil
                        seekBinding = nil
                    }
                }
                .accessibilityLabel("Playback position")
                .disabled(!player.capabilities.contains("seek"))
                HStack {
                    Text(time(seek ?? player.position))
                    Spacer()
                    Text(time(player.duration))
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                if player.capabilities.contains("seek") {
                    control("Back ten seconds", "gobackward.10") {
                        model.browser("seek", position: max(0, player.position - 10), binding: binding)
                    }
                }
                if player.capabilities.contains("playPause") {
                    control(player.paused ? "Play" : "Pause", player.paused ? "play.fill" : "pause.fill") {
                        model.browser("playPause", binding: binding)
                    }
                }
                if player.capabilities.contains("seek") {
                    control("Forward ten seconds", "goforward.10") {
                        model.browser("seek", position: min(player.duration, player.position + 10), binding: binding)
                    }
                }
                if player.capabilities.contains("fullscreen") {
                    control("Toggle fullscreen", "arrow.down.right.and.arrow.up.left") { model.browser("fullscreen", binding: binding) }
                }
            }
            let actions = contextual(player)
            if let first = actions.first {
                HStack {
                    Button(first.label) { model.browser(first.command, binding: binding) }.frame(minHeight: 44)
                    if actions.count > 1 {
                        Menu("More") {
                            ForEach(actions.dropFirst(), id: \.command) { action in
                                Button(action.label) { model.browser(action.command, binding: binding) }
                            }
                        }
                        .frame(minHeight: 44)
                    }
                }
                .font(.subheadline)
            }
            if let error = player.error { Text(error).font(.caption).foregroundStyle(.red).lineLimit(1) }
            if player.platform == "youtube", let state = model.snapshot {
                let position = state.queue.firstIndex { $0.id == state.currentEntryId }
                if let item = state.queue.dropFirst(position.map { $0 + 1 } ?? 0).first {
                    Text("Up next · \(item.title)").font(.caption).lineLimit(1)
                }
            }
        }
    }

    private struct Action {
        let command: String
        let label: String
    }

    private func contextual(_ player: Snapshot.Playback) -> [Action] {
        var actions = [Action(command: "skipIntro", label: "Skip intro"), Action(command: "skipRecap", label: "Skip recap"),
                       Action(command: "nextEpisode", label: "Next episode")]
        if player.platform == "netflix" {
            actions.append(Action(command: player.capabilities.contains("audio") ? "audio" : "subtitles", label: "Audio & subtitles"))
        } else {
            actions.append(Action(command: "subtitles", label: "Subtitles"))
            actions.append(Action(command: "audio", label: "Audio"))
        }
        return actions.filter { player.capabilities.contains($0.command) }
    }

    private func control(_ label: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon).labelStyle(.iconOnly)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func time(_ seconds: Double) -> String {
        let whole = Int(min(359999, max(0, seconds)))
        return whole >= 3600
            ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
            : String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
