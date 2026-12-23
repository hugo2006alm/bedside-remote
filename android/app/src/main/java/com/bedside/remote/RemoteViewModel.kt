package com.bedside.remote

import android.app.Application
import android.os.Build
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

data class AppState(
    val computers: List<PairedComputer> = emptyList(),
    val discovered: List<DiscoveredComputer> = emptyList(),
    val selectedId: String? = null,
    val checkingComputers: Boolean = false,
    val reachableIds: Set<String>? = null,
    val status: ConnectionStatus = ConnectionStatus.DISCONNECTED,
    val remote: RemoteState = RemoteState(),
    val catalog: AgentCatalog = AgentCatalog(),
    val browserControl: BrowserControlState = BrowserControlState(),
    val spotifyControl: SpotifyControlState = SpotifyControlState(),
    val error: String? = null,
    val notice: String? = null,
    val pairing: Boolean = false,
    val sharedUrl: String? = null,
    val haptics: Boolean = false,
    val invertVerticalScroll: Boolean = false,
    val reducedMotion: Boolean = false,
    val lightTheme: Boolean = false,
    val sensitivity: Float = 1.5f,
    val textPending: Boolean = false,
    val acceptedTextId: String? = null,
    val videoPending: Boolean = false,
    val videoAccepted: Long = 0,
    val videoAcceptedUrl: String? = null,
    val foregroundHint: ForegroundHint? = null,
    val endpointSaving: Boolean = false,
    val dragRejected: Long = 0,
) {
    val connected: Boolean
        get() = status == ConnectionStatus.CONNECTED

    val foregroundApp: DeskFocus?
        get() = foregroundHint?.forSelected(selectedId)

    val selected: PairedComputer?
        get() = computers.firstOrNull { it.deviceId == selectedId }
}

class RemoteViewModel(application: Application) : AndroidViewModel(application) {
    private val store = SecureStore(application)
    private val computers = ComputerRepository(store::computers, store::save)
    private var submittedVideo: String? = null
    private val mutableState = MutableStateFlow(AppState())
    val state = mutableState.asStateFlow()
    private var foreground = false
    private var pairingJob: Job? = null
    private var computerCheck: Job? = null
    private val transport =
        RemoteTransport(
            viewModelScope,
            onStatus = { status ->
                mutableState.update {
                    it.copy(
                        status = status,
                        remote =
                            if (status == ConnectionStatus.CONNECTED) it.remote else RemoteState(),
                        catalog =
                            if (status == ConnectionStatus.CONNECTED) it.catalog else AgentCatalog(),
                    )
                }
            },
            onSpotify = { spotify -> mutableState.update { it.copy(spotifyControl = spotify) } },
            onBrowser = { browser -> mutableState.update { it.copy(browserControl = browser) } },
            onFocus = { hint -> mutableState.update { it.copy(foregroundHint = hint) } },
            onState = { remote -> mutableState.update { it.copy(remote = remote) } },
            onCatalog = { catalog -> mutableState.update { it.copy(catalog = catalog) } },
            onError = { error -> mutableState.update { it.copy(error = error) } },
            onAccepted = {},
            onResult = { id, action, ok ->
                mutableState.update {
                    when (action) {
                        "input.drag" -> if (ok) it else it.copy(dragRejected = it.dragRejected + 1)
                        "input.text" ->
                            it.copy(
                                textPending = false,
                                acceptedTextId = if (ok) id else it.acceptedTextId,
                            )
                        "youtube.enqueue" ->
                            it.copy(
                                videoPending = false,
                                videoAccepted = it.videoAccepted + if (ok) 1 else 0,
                                videoAcceptedUrl = if (ok) submittedVideo else it.videoAcceptedUrl,
                                sharedUrl =
                                    if (ok && it.sharedUrl == submittedVideo) null
                                    else it.sharedUrl,
                                notice =
                                    if (ok)
                                        "Video accepted by your computer. Check playback for autoplay restrictions."
                                    else it.notice,
                            )
                        else -> it
                    }
                }
            },
        )
    private val discovery =
        ComputerDiscovery(
            application,
            onDevices = { devices -> mutableState.update { it.copy(discovered = devices) } },
            onError = { error -> mutableState.update { it.copy(error = error) } },
        )

    init {
        viewModelScope.launch {
            try {
                computers.load { devices ->
                    mutableState.update {
                        it.copy(
                            computers = devices,
                            haptics = store.haptics,
                            invertVerticalScroll = store.invertVerticalScroll,
                            reducedMotion = store.reducedMotion,
                            lightTheme = store.lightTheme,
                            sensitivity = store.sensitivity,
                        )
                    }
                }
                if (foreground) checkComputers()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                showError(
                    "Stored pairing credentials cannot be opened. Clear app storage and pair again. ${failure.javaClass.simpleName}"
                )
            }
        }
    }

    fun onForeground() {
        foreground = true
        discovery.start()
        checkComputers()
    }

    fun onBackground() {
        foreground = false
        computerCheck?.cancel()
        discovery.stop()
        transport.disconnect()
    }

    fun checkComputers() {
        computerCheck?.cancel()
        transport.disconnect()
        val saved = mutableState.value.computers
        mutableState.update {
            it.copy(
                selectedId = null,
                checkingComputers = saved.size > 1,
                reachableIds = null,
                error = null,
            )
        }
        if (!foreground || saved.isEmpty()) return
        if (saved.size == 1) {
            select(saved.single())
            return
        }
        computerCheck =
            viewModelScope.launch {
                val reachable = coroutineScope {
                    saved
                        .map { computer ->
                            async {
                                try {
                                    transport.verifyEndpoint(computer, timeoutSeconds = 3)
                                    computer
                                } catch (cancelled: CancellationException) {
                                    throw cancelled
                                } catch (_: Exception) {
                                    null
                                }
                            }
                        }
                        .awaitAll()
                        .filterNotNull()
                }
                computerCheck = null
                val onlyComputer = reachable.singleOrNull()
                if (onlyComputer != null) select(onlyComputer)
                mutableState.update {
                    it.copy(
                        checkingComputers = false,
                        reachableIds = reachable.map { pc -> pc.deviceId }.toSet(),
                    )
                }
            }
    }

    fun select(computer: PairedComputer) {
        computerCheck?.cancel()
        mutableState.update {
            it.copy(selectedId = computer.deviceId, checkingComputers = false, error = null)
        }
        transport.connect(computer)
    }

    fun forget(computer: PairedComputer) =
        viewModelScope.launch {
            try {
                computers.update(
                    { current -> current.filterNot { it.deviceId == computer.deviceId } },
                    { remaining ->
                        val selected = mutableState.value.selectedId == computer.deviceId
                        if (selected) transport.disconnect()
                        mutableState.update {
                            it.copy(
                                computers = remaining,
                                selectedId = if (selected) null else it.selectedId,
                                notice =
                                    "Computer forgotten on this phone. Revoke the phone in the Windows app to invalidate its token.",
                            )
                        }
                        if (foreground && (selected || mutableState.value.checkingComputers))
                            checkComputers()
                    },
                )
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                showError(error.message ?: "Could not forget computer")
            }
        }

    fun updateEndpoint(computer: PairedComputer, host: String, port: String) {
        if (mutableState.value.endpointSaving) return
        mutableState.update { it.copy(endpointSaving = true, error = null) }
        viewModelScope.launch {
            try {
                val updated = computer.copy(host = host.trim(), port = port.toIntOrNull() ?: 0)
                LocalEndpoint.baseUrl(updated.host, updated.port)
                transport.verifyEndpoint(updated)
                computers.update(
                    { current ->
                        require(current.any { it.deviceId == computer.deviceId }) {
                            "Computer was forgotten. Pair it again."
                        }
                        current.map {
                            if (it.deviceId == computer.deviceId)
                                it.copy(host = updated.host, port = updated.port)
                            else it
                        }
                    },
                    { saved ->
                        mutableState.update {
                            it.copy(
                                computers = saved,
                                notice = "Computer address verified and saved",
                            )
                        }
                        if (foreground && mutableState.value.selectedId == computer.deviceId)
                            saved.first { it.deviceId == computer.deviceId }.let(transport::connect)
                    },
                )
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                showError(error.message?.take(300) ?: "Could not verify the new address")
            } finally {
                mutableState.update { it.copy(endpointSaving = false) }
            }
        }
    }

    fun pair(host: String, port: String, fingerprint: String, code: String, verified: Boolean) {
        if (mutableState.value.pairing) return
        if (!verified) {
            showError(
                "Compare the full certificate fingerprint with the Windows pairing screen first"
            )
            return
        }
        mutableState.update {
            it.copy(
                pairing = true,
                error = null,
                notice = "Approve this phone in the Windows pairing window.",
            )
        }
        pairingJob =
            viewModelScope.launch {
                try {
                    val computer =
                        withContext(Dispatchers.IO) {
                            RemoteTransport.pair(
                                host,
                                port.toIntOrNull() ?: 0,
                                fingerprint,
                                code,
                                Build.MODEL.take(80),
                            )
                        }
                    computers.update(
                        { current ->
                            current.filterNot {
                                it.fingerprint == computer.fingerprint ||
                                    (it.host == computer.host && it.port == computer.port)
                            } + computer
                        },
                        { saved ->
                            computerCheck?.cancel()
                            mutableState.update {
                                it.copy(
                                    computers = saved,
                                    selectedId = computer.deviceId,
                                    checkingComputers = false,
                                    pairing = false,
                                    notice = "Computer paired securely",
                                )
                            }
                            if (foreground) transport.connect(computer)
                        },
                    )
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: Exception) {
                    mutableState.update {
                        it.copy(error = error.message?.take(300) ?: "Pairing failed", notice = null)
                    }
                } finally {
                    mutableState.update { it.copy(pairing = false) }
                }
            }
    }

    fun setFocusVisible(visible: Boolean) = transport.setFocusVisible(visible)

    fun setSpotifySurface(observe: Boolean, controls: Boolean) =
        transport.setSpotifySurface(observe, controls)

    fun setBrowserVisible(visible: Boolean) = transport.setBrowserVisible(visible)

    fun cancelPairing() {
        pairingJob?.cancel()
        mutableState.update { it.copy(pairing = false, notice = null) }
    }

    fun receiveShare(text: String) {
        val url = YoutubeLinks.fromShare(text)
        if (url == null)
            showError("Share an HTTPS video link from the official YouTube app or website")
        else mutableState.update { it.copy(sharedUrl = url) }
    }

    fun dismissShare() {
        mutableState.update { it.copy(sharedUrl = null) }
    }

    fun dismissError() {
        mutableState.update { it.copy(error = null) }
    }

    fun dismissNotice() {
        mutableState.update { it.copy(notice = null) }
    }

    fun showError(message: String) {
        mutableState.update { it.copy(error = message) }
    }

    private fun command(action: String, vararg fields: Pair<String, JsonPrimitive>) =
        transport.send(action, JsonObject(mapOf(*fields)))

    private fun padCommand(
        device: String?,
        action: String,
        vararg fields: Pair<String, JsonPrimitive>,
    ) {
        if (device == null || mutableState.value.selectedId != device) return
        transport.send(action, JsonObject(mapOf(*fields)), expectedDeviceId = device)
    }

    fun stroke(key: String, modifiers: List<String>) {
        if ("keyStudio" !in mutableState.value.catalog.controls) return
        transport.send(
            "input.keystroke",
            JsonObject(
                mapOf(
                    "key" to JsonPrimitive(key),
                    "modifiers" to JsonArray(modifiers.map { JsonPrimitive(it) }),
                )
            ),
        )
    }

    fun key(key: String) {
        command("input.key", "key" to JsonPrimitive(key))
    }

    fun navigate(binding: BrowserBinding?, key: String) {
        transport.sendBrowser(binding, key, null, navigation = true)
    }

    fun desktopNavigate(key: String) {
        if ("desktopNavigation" in mutableState.value.catalog.controls)
            command("input.navigate", "key" to JsonPrimitive(key))
        else
            showError(
                "Update the Windows agent to use icon navigation. Touchpad and keyboard remain available."
            )
    }

    fun launchApp(appId: String) {
        if (mutableState.value.catalog.apps.none { it.appId == appId }) return
        command("app.launch", "appId" to JsonPrimitive(appId))
    }

    fun drag(device: String?, phase: String, dx: Float, dy: Float) {
        if ("drag" !in mutableState.value.catalog.controls) return
        padCommand(
            device,
            "input.drag",
            "phase" to JsonPrimitive(phase),
            "dx" to JsonPrimitive((dx * mutableState.value.sensitivity).coerceIn(-1000f, 1000f)),
            "dy" to JsonPrimitive((dy * mutableState.value.sensitivity).coerceIn(-1000f, 1000f)),
        )
    }

    fun media(command: String) {
        this.command("media.command", "command" to JsonPrimitive(command))
    }

    fun browser(binding: BrowserBinding?, command: String, position: Double?) {
        transport.sendBrowser(binding, command, position)
    }

    fun spotify(binding: SpotifyBinding?, command: String, position: Double?) {
        transport.sendSpotify(binding, command, position)
    }

    fun session(id: String) {
        command("browser.select", "sessionId" to JsonPrimitive(id))
    }

    fun textForComputer(expectedDeviceId: String, value: String): String? {
        val state = mutableState.value
        if (
            !state.connected ||
                state.selectedId != expectedDeviceId ||
                value.isEmpty() ||
                state.textPending
        )
            return null
        if (value.length > 4096) {
            showError("Send up to 4096 UTF-16 units at a time")
            return null
        }
        mutableState.update { it.copy(textPending = true) }
        val id =
            transport.send(
                "input.text",
                JsonObject(mapOf("text" to JsonPrimitive(value))),
                expectedDeviceId,
            )
        if (id == null) mutableState.update { it.copy(textPending = false) }
        return id
    }

    fun pointer(device: String?, dx: Float, dy: Float) {
        padCommand(
            device,
            "input.pointer",
            "dx" to JsonPrimitive((dx * mutableState.value.sensitivity).coerceIn(-1000f, 1000f)),
            "dy" to JsonPrimitive((dy * mutableState.value.sensitivity).coerceIn(-1000f, 1000f)),
        )
    }

    fun click(device: String?, right: Boolean) {
        padCommand(device, "input.click", "button" to JsonPrimitive(if (right) "right" else "left"))
    }

    fun scroll(device: String?, delta: Int) {
        if (delta != 0)
            padCommand(
                device,
                "input.scroll",
                "delta" to JsonPrimitive(delta.coerceIn(-1200, 1200)),
            )
    }

    fun enqueue(url: String, mode: String) {
        if (mutableState.value.videoPending) return
        val canonical =
            YoutubeLinks.canonical(url)
                ?: run {
                    showError("Enter a valid official HTTPS YouTube video link")
                    return
                }
        submittedVideo = canonical
        mutableState.update { it.copy(videoPending = true) }
        if (
            command(
                "youtube.enqueue",
                "url" to JsonPrimitive(canonical),
                "mode" to JsonPrimitive(mode),
            ) == null
        )
            mutableState.update { it.copy(videoPending = false) }
    }

    fun queue(action: String) {
        command("queue.$action")
    }

    fun remove(entryId: String) {
        command("queue.remove", "entryId" to JsonPrimitive(entryId))
    }

    fun move(entryId: String, index: Int) {
        command("queue.move", "entryId" to JsonPrimitive(entryId), "index" to JsonPrimitive(index))
    }

    fun haptics(value: Boolean) {
        store.haptics = value
        mutableState.update { it.copy(haptics = value) }
    }

    fun invertVerticalScroll(value: Boolean) {
        store.invertVerticalScroll = value
        mutableState.update { it.copy(invertVerticalScroll = value) }
    }

    fun reducedMotion(value: Boolean) {
        store.reducedMotion = value
        mutableState.update { it.copy(reducedMotion = value) }
    }

    fun lightTheme(value: Boolean) {
        store.lightTheme = value
        mutableState.update { it.copy(lightTheme = value) }
    }

    fun sensitivity(value: Float) {
        store.sensitivity = value
        mutableState.update { it.copy(sensitivity = value) }
    }

    override fun onCleared() {
        discovery.stop()
        transport.disconnect()
        super.onCleared()
    }
}
