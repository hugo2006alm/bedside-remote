import SwiftUI

struct DevicesView: View {
    let model: RemoteModel
    @State private var discovery = Discovery()
    @State private var host = ""
    @State private var port = "8765"
    @State private var pin = ""
    @State private var code = ""
    @State private var confirmed = false
    @State private var probeFailed = false

    private var pairingEndpoint: Endpoint? {
        guard let port = UInt16(port) else { return nil }
        return Endpoint(host.trimmingCharacters(in: .whitespacesAndNewlines), port)
    }

    var body: some View {
        Form {
            PanelHeading(title: "Your computers", detail: "Pick the PC to control, or pair a new one on the same local network.").listRowBackground(Color.clear)
            Section("Paired computers") {
                if model.computers.count > 1 && !model.connected {
                    if model.checkingComputers {
                        ProgressView("Checking paired computers…")
                    } else {
                        Text(model.reachableIDs?.isEmpty == true && model.current == nil
                             ? "No paired computers responded. Check the network or try again."
                             : "Choose which computer to control.")
                        Button("Check availability") { model.checkComputers() }
                    }
                }
                ForEach(sortedComputers) { computer in
                    Button {
                        model.select(computer.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(computer.name)
                                Text(computer.endpoint.host).font(.caption).foregroundStyle(.secondary)
                                if model.reachableIDs?.contains(computer.id) == true {
                                    Text("Available on this network").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if computer.id == model.selectedID {
                                Image(systemName: "checkmark").accessibilityLabel("Selected")
                            }
                        }
                    }
                    .accessibilityIdentifier("paired-computer-\(computer.id)")
                    .swipeActions {
                        Button("Forget", role: .destructive) { model.forget(computer.id) }
                    }
                }
                if model.current != nil { Button("Reconnect") { model.reconnect() } }
                Text("Revoke access in the Windows agent. Forget removes credentials from this iPhone.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Discovered computers") {
                ForEach(discovery.computers) { computer in
                    Button(computer.name) {
                        host = computer.endpoint.host
                        port = String(computer.endpoint.port)
                    }
                }
                if discovery.computers.isEmpty {
                    Text("No computers found. Allow local network access or enter the address shown on Windows.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("Pair a computer") {
                TextField("Computer IP address", text: $host)
                    .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Port", text: $port).keyboardType(.numberPad)
                TextField("SHA-256 fingerprint", text: $pin, axis: .vertical)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if probeFailed {
                    Text("Could not read the fingerprint. Check the address or enter it from Windows.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Toggle("I compared all 64 fingerprint digits with Windows", isOn: $confirmed)
                SecureField("Six-digit pairing code", text: $code).keyboardType(.numberPad)
                Button(model.pairing ? "Cancel pairing" : "Request Windows approval") {
                    if model.pairing { model.cancelPairing() }
                    else { model.pair(host: host, port: port, fingerprint: pin, code: code, confirmed: confirmed) }
                }
                .disabled(!model.pairing && (!confirmed || code.count != 6))
                Text("Open pairing in the Windows agent, compare the full fingerprint and approve this iPhone on the computer.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden).background(Desk.paper)
        .navigationTitle("Devices")
        .onAppear { discovery.start() }
        .onDisappear { discovery.stop() }
        .onChange(of: pairingEndpoint) { _, _ in
            confirmed = false
            pin = ""
            probeFailed = false
        }
        .onChange(of: pin) { _, _ in confirmed = false }
        .task(id: pairingEndpoint) { [endpoint = pairingEndpoint] in
            guard let endpoint else { return }
            // Let manual address entry settle before starting a probe.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, pairingEndpoint == endpoint, pin.isEmpty else { return }
            let candidate = await CertificateFingerprint.candidate(for: endpoint)
            guard !Task.isCancelled, pairingEndpoint == endpoint, pin.isEmpty else { return }
            if let candidate {
                confirmed = false
                pin = candidate.uppercased()
            } else {
                probeFailed = true
            }
        }
        .onChange(of: model.computers.count) { _, _ in
            if model.pairing {
                code = ""
                pin = ""
                confirmed = false
            }
        }
    }
    private var sortedComputers: [Computer] {
        guard let available = model.reachableIDs else { return model.computers }
        return model.computers.filter { available.contains($0.id) } +
            model.computers.filter { !available.contains($0.id) }
    }

}

struct QueueView: View {
    let model: RemoteModel
    @Binding var draft: String
    @State private var clear = false

    var body: some View {
        List {
            PanelHeading(title: "Up next", detail: "Add YouTube videos, change their order or play one now.").listRowBackground(Color.clear)
            Section("Add a YouTube video") {
                TextField("YouTube URL", text: $draft)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Play now") { enqueue("now") }.disabled(!canEnqueue)
                Button("Play next") { enqueue("next") }.disabled(!canEnqueue)
                Button("Add to queue") { enqueue("last") }.disabled(!canEnqueue)
            }
            Section("Playback queue") {
                if let state = model.snapshot {
                    ForEach(Array(state.queue.enumerated()), id: \.element.id) { index, item in
                        Label(item.title, systemImage: state.currentEntryId == item.id ? "play.circle" : "film")
                            .swipeActions {
                                Button("Remove", role: .destructive) { model.send("queue.remove", ["entryId": item.id]) }
                            }
                            .contextMenu {
                                if index > 0 { Button("Move up") { move(item.id, to: index - 1) } }
                                if index + 1 < state.queue.count { Button("Move down") { move(item.id, to: index + 1) } }
                            }
                    }
                    if !state.queue.isEmpty {
                        Button("Previous video") { model.send("queue.previous") }
                        Button("Next video") { model.send("queue.next") }
                        Button("Clear queue", role: .destructive) { clear = true }
                    }
                    if state.queue.isEmpty { Text("Nothing lined up yet. Add a YouTube link above.").foregroundStyle(.secondary) }
                } else {
                    Text("Connect to Windows to see the queue.")
                }
            }
        }
        .scrollContentBackground(.hidden).background(Desk.paper)
        .navigationTitle("Queue")
        .confirmationDialog("Clear the playback queue?", isPresented: $clear, titleVisibility: .visible) {
            Button("Clear queue", role: .destructive) { model.send("queue.clear") }
        }
    }

    private var canEnqueue: Bool {
        model.connected && youtubeURL(draft) != nil && !model.pendingActions.contains("youtube.enqueue")
    }

    private func enqueue(_ mode: String) {
        let submitted = draft
        guard let url = youtubeURL(submitted) else { return }
        model.send("youtube.enqueue", ["url": url, "mode": mode]) {
            if draft == submitted { draft = "" }
        }
    }

    private func move(_ id: String, to index: Int) {
        model.send("queue.move", ["entryId": id, "index": index])
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("theme") private var theme = "dark"
    @AppStorage("invertVerticalScroll") private var invertVerticalScroll = false
    @AppStorage("sensitivity") private var sensitivity = 1.5
    @AppStorage("haptics") private var haptics = false
    @AppStorage("ambientAnimation") private var ambientAnimation = true
    @AppStorage("reduceRemoteMotion") private var reduceRemoteMotion = false
    @AppStorage("reduceDockTransparency") private var reduceDockTransparency = false
    @AppStorage("prioritizeEpisodeActions") private var prioritizeEpisodeActions = false
    let updates: ReleaseUpdates
    @AppStorage("automaticUpdateChecks") private var automaticChecks = true

    var body: some View {
        NavigationStack {
            Form {
                PanelHeading(title: "Remote preferences", detail: "Tune the remote for your room and the way you move.").listRowBackground(Color.clear)
                Picker("Appearance", selection: $theme) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                Section("Controls and motion") {
                    Toggle("Ambient reflections", isOn: $ambientAnimation).accessibilityIdentifier("ambient-animation")
                    Toggle("Reduce remote motion", isOn: $reduceRemoteMotion).accessibilityIdentifier("reduce-remote-motion")
                    Toggle("Opaque control dock", isOn: $reduceDockTransparency).accessibilityIdentifier("opaque-dock")
                    Toggle("Show episode actions first", isOn: $prioritizeEpisodeActions).accessibilityIdentifier("prioritize-episode-actions")
                }
                Section("Pointer") {
                    Slider(value: $sensitivity, in: 0.5...3) { Text("Pointer sensitivity") }
                        .accessibilityValue(String(format: "%.1f×", sensitivity))
                    LabeledContent("Sensitivity", value: String(format: "%.1f×", sensitivity))
                    Toggle("Invert vertical scroll", isOn: $invertVerticalScroll)
                        .accessibilityIdentifier("invert-vertical-scroll")
                    Text(invertVerticalScroll ? "Two fingers down scrolls down." : "Two fingers down scrolls up.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Toggle("Haptic feedback", isOn: $haptics)
                }
                Section("Help") {
                    GuideLauncher(firstUse: false)
                    NavigationLink {
                        ConnectionHelpView()
                    } label: {
                        Label("Connection and access", systemImage: "lock.shield")
                    }.accessibilityIdentifier("connection-help")
                }
                Section("Updates") {
                    Toggle("Check automatically", isOn: $automaticChecks)
                    LabeledContent("Installed", value: ReleaseUpdates.installedVersion)
                    if let update = updates.available {
                        Text("\(update.version) is available").font(.headline)
                        Text("Open SideStore, then use My Apps to update Bedside Remote. Update the Windows agent too if a release adds new PC controls.").font(.footnote)
                        Link("Open official source in SideStore", destination: ReleaseUpdates.sideStoreURL)
                    }
                    if let status = updates.status { Text(status).font(.footnote) }
                    Button(updates.checking ? "Checking…" : "Check now") {
                        Task { await updates.check(explicit: true) }
                    }.disabled(updates.checking)
                    Link("SideStore setup and updates", destination: ReleaseUpdates.instructionsURL)
                }
            }
            .scrollContentBackground(.hidden).background(Desk.paper)
            .accessibilityIdentifier("remote-settings-form")
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

}

/// Optional, local help. It does not own a connection or send remote commands.
private struct ConnectionHelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                topic("Pair safely", "Compare all 64 characters of the fingerprint on the phone and in the Windows agent. If they match, enter the six-digit code and approve the phone on Windows. If they differ, do not pair.")
                topic("Offline or reconnecting", "Wake the computer, check Bedside Remote on Windows, and make sure both devices are on the same local network. Open More → Devices and choose your saved computer or tap Reconnect. Temporary loss does not require pairing again.")
                topic("Authorization revoked", "If Windows revokes access, pair again with a new code and Windows approval. Forget only removes the connection from this phone. Revoke access on Windows to end the phone’s authorization.")
                topic("Playback controls unavailable", "Use the touchpad or open More → Touch Bar. Windows media keys can affect another player.")
            }
            .frame(maxWidth: 540, alignment: .leading).padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Desk.paper)
        .accessibilityIdentifier("connection-help-page")
        .navigationTitle("Connection and access")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func topic(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(detail).font(.body)
        }
    }
}
