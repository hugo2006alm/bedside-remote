package com.bedside.remote

import android.annotation.SuppressLint
import java.io.IOException
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Dns
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString

enum class ConnectionStatus {
    DISCONNECTED,
    CONNECTING,
    CONNECTED,
    RECONNECTING,
    REVOKED,
}

class RemoteTransport(
    private val scope: CoroutineScope,
    private val onStatus: (ConnectionStatus) -> Unit,
    private val onState: (RemoteState) -> Unit,
    private val onError: (String) -> Unit,
    private val onAccepted: (String) -> Unit,
    private val onResult: (String, String, Boolean) -> Unit = { _, _, _ -> },
    private val onCatalog: ((AgentCatalog) -> Unit)? = null,
    private val onFocus: ((ForegroundHint?) -> Unit)? = null,
    private val onBrowser: ((BrowserControlState) -> Unit)? = null,
    private val onSpotify: ((SpotifyControlState) -> Unit)? = null,
) {
    private val focus =
        onFocus?.let { publish ->
            ForegroundReader(
                scope,
                { app ->
                    publish(
                        app?.let { known -> computer?.deviceId?.let { ForegroundHint(it, known) } }
                    )
                },
            )
        }

    private var focusVisible = false
    private var spotifyObservationVisible = false
    private var spotifyControlsVisible = false
    private var spotifySupported = false
    private var receivedState = false
    private var spotifyState = SpotifyControlState()
    private var spotifyPoll: Job? = null
    private var spotifyExpiry: Job? = null
    private var spotifyRevision = 0L
    private var spotifyFreshUntil = 0L
    private var spotifyDenied = false

    @Synchronized
    fun setFocusVisible(visible: Boolean) {
        focusVisible = visible
        focus?.visibility(visible && !spotifySupported)
        if (!visible) stopSpotify() else refreshSpotify()
    }

    @Synchronized
    fun setSpotifySurface(observe: Boolean, controls: Boolean) {
        spotifyObservationVisible = observe
        spotifyControlsVisible = observe && controls
        if (!observe) stopSpotify() else refreshSpotify()
    }

    private fun clearSpotify() {
        spotifyExpiry?.cancel()
        spotifyFreshUntil = 0L
        spotifyState = SpotifyControlState()
        onSpotify?.invoke(spotifyState)
        if (spotifySupported) onFocus?.invoke(null)
    }

    private fun stopSpotify() {
        ++spotifyRevision
        spotifyPoll?.cancel()
        spotifyPoll = null
        clearSpotify()
    }

    private fun resetSpotify() {
        stopSpotify()
        spotifySupported = false
        receivedState = false
        spotifyDenied = false
        spotifyControlsVisible = false
        focus?.visibility(focusVisible)
    }

    private fun refreshSpotify() {
        if (
            !connected ||
                !receivedState ||
                !focusVisible ||
                !spotifyObservationVisible ||
                !spotifySupported ||
                spotifyDenied ||
                spotifyPoll != null ||
                onSpotify == null
        )
            return
        val target = computer ?: return
        val http = client ?: return
        val connection = generation
        val revision = spotifyRevision
        spotifyPoll =
            scope.launch(start = kotlinx.coroutines.CoroutineStart.LAZY) {
                var backoff = 2000L
                while (true) {
                    val sampledAt = System.nanoTime()
                    val response = readSpotifyTarget(http, target)
                    val wait =
                        synchronized(this@RemoteTransport) {
                            if (
                                generation != connection ||
                                    spotifyRevision != revision ||
                                    !connected ||
                                    !focusVisible ||
                                    !spotifyObservationVisible ||
                                    computer?.deviceId != target.deviceId
                            )
                                return@launch
                            when (response) {
                                is SpotifyRead.Sample -> {
                                    val value = response.target
                                    if (
                                        value == null ||
                                            System.nanoTime() - sampledAt >= 3_000_000_000L
                                    ) {
                                        clearSpotify()
                                    } else {
                                        val old = spotifyState.binding
                                        val binding =
                                            if (
                                                old?.routeId == value.routeId &&
                                                    old.deviceId == target.deviceId
                                            )
                                                old
                                            else
                                                SpotifyBinding(
                                                    UUID.randomUUID().toString(),
                                                    target.deviceId,
                                                    value.routeId,
                                                )
                                        spotifyState = SpotifyControlState(binding, value.playback)
                                        spotifyFreshUntil = sampledAt + 3_000_000_000L
                                        onSpotify.invoke(spotifyState)
                                        onFocus?.invoke(
                                            ForegroundHint(target.deviceId, DeskFocus.SPOTIFY)
                                        )
                                        spotifyExpiry?.cancel()
                                        val deadline = spotifyFreshUntil
                                        spotifyExpiry =
                                            scope.launch {
                                                delay(
                                                    ((deadline - System.nanoTime()) / 1_000_000L +
                                                            1)
                                                        .coerceAtLeast(1L)
                                                )
                                                synchronized(this@RemoteTransport) {
                                                    if (
                                                        generation == connection &&
                                                            spotifyRevision == revision &&
                                                            spotifyFreshUntil == deadline &&
                                                            System.nanoTime() >= deadline
                                                    )
                                                        clearSpotify()
                                                }
                                            }
                                    }
                                    backoff = 2000L
                                    1000L
                                }
                                SpotifyRead.Retry -> {
                                    clearSpotify()
                                    backoff.also { backoff = minOf(backoff * 2, 8000L) }
                                }
                                SpotifyRead.Denied -> {
                                    clearSpotify()
                                    spotifyDenied = true
                                    return@launch
                                }
                            }
                        }
                    delay(wait)
                }
            }
        spotifyPoll?.start()
    }

    private suspend fun readSpotifyTarget(http: OkHttpClient, target: PairedComputer): SpotifyRead =
        suspendCancellableCoroutine { continuation ->
            val call =
                http.newCall(
                    Request.Builder()
                        .url(LocalEndpoint.baseUrl(target.host, target.port) + "/spotify/target/v1")
                        .header("Authorization", "Bearer ${target.token}")
                        .header("Cache-Control", "no-store")
                        .build()
                )
            call.timeout().timeout(3, TimeUnit.SECONDS)
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(
                object : Callback {
                    override fun onFailure(call: Call, e: IOException) {
                        continuation.resume(SpotifyRead.Retry)
                    }

                    override fun onResponse(call: Call, response: Response) {
                        val result =
                            try {
                                response.use {
                                    if (it.code != 200) decodeSpotifyTarget(it.code)
                                    else {
                                        val source = it.body.source()
                                        if (source.request(4097)) SpotifyRead.Retry
                                        else decodeSpotifyTarget(it.code, source.readUtf8())
                                    }
                                }
                            } catch (_: IOException) {
                                SpotifyRead.Retry
                            }
                        continuation.resume(result)
                    }
                }
            )
        }

    private fun validSpotify(binding: SpotifyBinding): Boolean =
        binding.admits(
            spotifyState.binding,
            computer?.deviceId,
            System.nanoTime() < spotifyFreshUntil,
            connected &&
                focusVisible &&
                spotifyObservationVisible &&
                spotifyControlsVisible &&
                spotifySupported,
        )

    @Synchronized
    fun sendSpotify(binding: SpotifyBinding?, command: String, position: Double?) {
        if (
            binding == null ||
                !validSpotify(binding) ||
                spotifyState.playback?.admits(command, position) != true
        )
            return
        val fields =
            mutableMapOf<String, kotlinx.serialization.json.JsonElement>(
                "routeId" to JsonPrimitive(binding.routeId),
                "command" to JsonPrimitive(command),
            )
        if (position != null) fields["position"] = JsonPrimitive(position)
        send(
            "spotify.commandFor",
            JsonObject(fields),
            expectedDeviceId = binding.deviceId,
            spotifyBinding = binding,
        )
    }

    private enum class BrowserMode {
        UNKNOWN,
        LEGACY,
        GUARDED,
    }

    private var browserMode = BrowserMode.UNKNOWN
    private var browserState = BrowserControlState()
    private var browserVisible = false
    private var browserPoll: Job? = null
    private var browserExpiry: Job? = null
    private var browserRevision = 0L
    private var freshUntil = 0L
    private var selectedSession: String? = null
    private var selectedPlayback: Playback? = null
    private var selectingBrowser = false
    private var expectedBrowserSelection: String? = null

    @Synchronized
    fun setBrowserVisible(visible: Boolean) {
        if (browserVisible == visible) return
        browserVisible = visible
        if (!visible) stopBrowser() else refreshBrowser()
    }

    private fun publishBrowser(state: BrowserControlState) {
        browserState = state
        onBrowser?.invoke(state)
    }

    private fun clearBrowser() {
        browserExpiry?.cancel()
        freshUntil = 0
        publishBrowser(BrowserControlState(guarded = browserMode == BrowserMode.GUARDED))
    }

    private fun stopBrowser() {
        ++browserRevision
        browserPoll?.cancel()
        browserPoll = null
        clearBrowser()
    }

    private fun resetBrowser() {
        browserMode = BrowserMode.UNKNOWN
        selectedSession = null
        selectedPlayback = null
        selectingBrowser = false
        expectedBrowserSelection = null
        stopBrowser()
    }

    private fun refreshBrowser() {
        if (!connected || !browserVisible || selectingBrowser) return
        val selected = selectedSession ?: return clearBrowser()
        if (expectedBrowserSelection != null && expectedBrowserSelection != selected)
            return clearBrowser()
        expectedBrowserSelection = null
        if (browserMode == BrowserMode.LEGACY) {
            val session = selected
            val old = browserState.binding
            val binding =
                if (old?.sessionId == session && old.routeId == null) old
                else BrowserBinding(UUID.randomUUID().toString(), session, null)
            publishBrowser(BrowserControlState(binding = binding, playback = selectedPlayback))
            return
        }
        if (browserMode != BrowserMode.GUARDED || browserPoll != null) return
        val http = client ?: return
        val target = computer ?: return
        val connection = generation
        val revision = browserRevision
        browserPoll =
            scope.launch(start = kotlinx.coroutines.CoroutineStart.LAZY) {
                while (true) {
                    val sampledAt = System.nanoTime()
                    val response = readBrowserTarget(http, target)
                    synchronized(this@RemoteTransport) {
                        if (
                            generation != connection ||
                                browserRevision != revision ||
                                !connected ||
                                !browserVisible ||
                                selectingBrowser
                        )
                            return@launch
                        if (
                            response == null ||
                                !response.matches(selectedSession, selectedPlayback) ||
                                System.nanoTime() - sampledAt >= 3_000_000_000L
                        ) {
                            clearBrowser()
                        } else {
                            val old = browserState.binding
                            val binding =
                                if (
                                    old?.sessionId == response.sessionId &&
                                        old.routeId == response.routeId
                                )
                                    old
                                else
                                    BrowserBinding(
                                        UUID.randomUUID().toString(),
                                        response.sessionId,
                                        response.routeId,
                                    )
                            freshUntil = sampledAt + 3_000_000_000L
                            publishBrowser(BrowserControlState(true, binding, response.playback))
                            browserExpiry?.cancel()
                            browserExpiry =
                                scope.launch {
                                    delay(
                                        ((freshUntil - System.nanoTime()) / 1_000_000L + 1)
                                            .coerceAtLeast(1L)
                                    )
                                    synchronized(this@RemoteTransport) {
                                        if (
                                            generation == connection &&
                                                browserRevision == revision &&
                                                browserState.binding == binding &&
                                                System.nanoTime() >= freshUntil
                                        )
                                            clearBrowser()
                                    }
                                }
                        }
                    }
                    delay(1000)
                }
            }
        browserPoll?.start()
    }

    private fun validBrowser(binding: BrowserBinding): Boolean =
        connected &&
            browserVisible &&
            !selectingBrowser &&
            browserState.binding == binding &&
            selectedSession == binding.sessionId &&
            if (browserMode == BrowserMode.GUARDED)
                binding.routeId != null && System.nanoTime() < freshUntil
            else browserMode == BrowserMode.LEGACY && binding.routeId == null

    @Synchronized
    fun sendBrowser(
        binding: BrowserBinding?,
        command: String,
        position: Double?,
        navigation: Boolean = false,
    ) {
        if (binding == null || !validBrowser(binding)) return
        if (!navigation && command !in (browserState.playback?.capabilities ?: emptyList())) return
        val fields =
            mutableMapOf<String, kotlinx.serialization.json.JsonElement>(
                (if (navigation) "key" else "command") to
                    kotlinx.serialization.json.JsonPrimitive(command)
            )
        if (position != null)
            fields["position"] = kotlinx.serialization.json.JsonPrimitive(position)
        val route = binding.routeId
        if (route != null) {
            fields["sessionId"] = kotlinx.serialization.json.JsonPrimitive(binding.sessionId)
            fields["routeId"] = kotlinx.serialization.json.JsonPrimitive(route)
        }
        val action =
            (if (navigation) "browser.navigate" else "browser.command") +
                if (route != null) "For" else ""
        send(action, JsonObject(fields), browserBinding = binding)
    }

    private suspend fun readBrowserTarget(
        http: OkHttpClient,
        target: PairedComputer,
    ): BrowserTarget? = suspendCancellableCoroutine { continuation ->
        val call =
            http.newCall(
                Request.Builder()
                    .url(LocalEndpoint.baseUrl(target.host, target.port) + "/browser/target/v1")
                    .header("Authorization", "Bearer ${target.token}")
                    .header("Cache-Control", "no-store")
                    .build()
            )
        call.timeout().timeout(3, TimeUnit.SECONDS)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(
            object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    continuation.resume(null)
                }

                override fun onResponse(call: Call, response: Response) {
                    val result =
                        try {
                            response.use {
                                if (it.code != 200) null
                                else {
                                    val source = it.body.source()
                                    if (source.request(4097)) null
                                    else decodeBrowserTarget(it.code, source.readUtf8())
                                }
                            }
                        } catch (_: IOException) {
                            null
                        }
                    continuation.resume(result)
                }
            }
        )
    }

    private var socket: WebSocket? = null
    private var client: OkHttpClient? = null
    private var retry: Job? = null
    @Volatile private var computer: PairedComputer? = null
    private var generation = 0L
    private var sequence = 0L
    private var failures = 0
    private var connected = false

    private data class PendingCommand(
        val timeout: Job,
        val action: String,
        val browser: BrowserBinding? = null,
        val spotify: SpotifyBinding? = null,
    )

    private val pending = mutableMapOf<String, PendingCommand>()

    companion object {
        // This probe sends no HTTP request, code or credentials. Its result is an
        // untrusted candidate until the user compares it with the Windows screen.
        @SuppressLint("CustomX509TrustManager")
        suspend fun readFingerprint(host: String, port: Int): String =
            kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                val address = LocalEndpoint.address(host)
                require(port in 1..65535) { "Enter a valid port" }
                var candidate: X509Certificate? = null
                val trust =
                    object : X509TrustManager {
                        override fun checkClientTrusted(
                            chain: Array<out X509Certificate>?,
                            authType: String?,
                        ) = throw CertificateException("Client certificates are unsupported")

                        override fun checkServerTrusted(
                            chain: Array<out X509Certificate>?,
                            authType: String?,
                        ) {
                            val leaf =
                                chain?.firstOrNull()
                                    ?: throw CertificateException("Missing certificate")
                            leaf.checkValidity()
                            candidate = leaf
                        }

                        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
                    }
                val tls = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }
                java.net.Socket().use { connection ->
                    connection.connect(java.net.InetSocketAddress(address, port), 5000)
                    (tls.socketFactory.createSocket(connection, address.hostAddress, port, true)
                            as javax.net.ssl.SSLSocket)
                        .use { socket ->
                            socket.soTimeout = 5000
                            socket.enabledProtocols =
                                socket.supportedProtocols
                                    .filter { it == "TLSv1.3" || it == "TLSv1.2" }
                                    .toTypedArray()
                            socket.startHandshake()
                            java.security.MessageDigest.getInstance("SHA-256")
                                .digest(
                                    (candidate ?: throw CertificateException("Missing certificate"))
                                        .encoded
                                )
                                .joinToString("") { "%02X".format(it) }
                        }
                }
            }

        @SuppressLint(
            "CustomX509TrustManager"
        ) // Self-signed identity uses a user-verified DER pin; TLS tests prove mismatched pins send
        // no secret.
        fun pinnedClient(fingerprint: String, endpointHost: String? = null): OkHttpClient {
            val normalized = LocalEndpoint.normalizeFingerprint(fingerprint)
            val trust =
                object : X509TrustManager {
                    override fun checkClientTrusted(
                        chain: Array<out X509Certificate>?,
                        authType: String?,
                    ) = throw CertificateException("Client certificates are unsupported")

                    override fun checkServerTrusted(
                        chain: Array<out X509Certificate>?,
                        authType: String?,
                    ) {
                        val leaf =
                            chain?.firstOrNull()
                                ?: throw CertificateException("Missing server certificate")
                        leaf.checkValidity()
                        if (!LocalEndpoint.matchesPin(leaf, normalized))
                            throw CertificateException(
                                "Computer fingerprint mismatch; check Windows before pairing again"
                            )
                    }

                    override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
                }
            val context = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }
            return OkHttpClient.Builder()
                .sslSocketFactory(context.socketFactory, trust)
                // A user-verified certificate pin establishes this self-signed computer's identity.
                .hostnameVerifier { _, session ->
                    runCatching {
                            LocalEndpoint.matchesPin(
                                session.peerCertificates.first() as X509Certificate,
                                normalized,
                            )
                        }
                        .getOrDefault(false)
                }
                .dns(
                    object : Dns {
                        override fun lookup(hostname: String) =
                            listOf(
                                LocalEndpoint.address(
                                    if (hostname == "bedside.invalid" && endpointHost != null)
                                        endpointHost
                                    else hostname
                                )
                            )
                    }
                )
                .followRedirects(false)
                .proxy(java.net.Proxy.NO_PROXY)
                .followSslRedirects(false)
                .connectTimeout(10, TimeUnit.SECONDS)
                .readTimeout(5, TimeUnit.MINUTES)
                .callTimeout(5, TimeUnit.MINUTES)
                .pingInterval(20, TimeUnit.SECONDS)
                .build()
        }

        suspend fun pair(
            host: String,
            port: Int,
            fingerprint: String,
            code: String,
            deviceName: String,
        ): PairedComputer {
            require(code.matches(Regex("[0-9]{6}"))) { "Enter the six-digit pairing code" }
            require(deviceName.isNotBlank() && deviceName.length <= 80) {
                "Device name must be 1–80 characters"
            }
            val base = LocalEndpoint.baseUrl(host, port)
            val pin = LocalEndpoint.normalizeFingerprint(fingerprint)
            val client = pinnedClient(pin, host)
            try {
                val body =
                    WireJson.encodeToString(PairRequest(deviceName = deviceName, code = code))
                        .toRequestBody("application/json".toMediaType())
                val request = Request.Builder().url("$base/pair").post(body).build()
                val response = suspendCancellableCoroutine { continuation ->
                    val call = client.newCall(request)
                    continuation.invokeOnCancellation { call.cancel() }
                    call.enqueue(
                        object : Callback {
                            override fun onFailure(call: Call, e: IOException) {
                                if (continuation.isActive) continuation.resumeWithException(e)
                            }

                            override fun onResponse(call: Call, response: Response) {
                                if (continuation.isActive) continuation.resume(response)
                                else response.close()
                            }
                        }
                    )
                }
                response.use {
                    require(it.isSuccessful) {
                        when (it.code) {
                            429 ->
                                "Too many pairing attempts. Wait, then open pairing on Windows again."
                            403 ->
                                "Pairing refused or expired. Check the code and approve on Windows."
                            else ->
                                "Pairing failed (${it.code}). Open pairing and approve this phone on Windows."
                        }
                    }
                    val source = it.body?.source() ?: error("Empty pairing response")
                    source.request(65537)
                    require(source.buffer.size <= 65536) { "Oversized pairing response" }
                    val bytes = source.readByteArray()
                    val paired =
                        WireJson.decodeFromString<PairResponse>(bytes.toString(Charsets.UTF_8))
                    require(
                        paired.version == 1 &&
                            paired.deviceId.isNotBlank() &&
                            paired.token.length in 32..512
                    ) {
                        "Invalid pairing response"
                    }
                    return PairedComputer(
                        paired.deviceId,
                        paired.deviceName,
                        host.trim(),
                        port,
                        pin,
                        paired.token,
                    )
                }
            } finally {
                client.connectionPool.evictAll()
                client.dispatcher.executorService.shutdown()
            }
        }
    }

    suspend fun verifyEndpoint(target: PairedComputer, timeoutSeconds: Long = 10) =
        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            val http =
                pinnedClient(target.fingerprint, target.host)
                    .newBuilder()
                    .callTimeout(timeoutSeconds, TimeUnit.SECONDS)
                    .build()
            try {
                http
                    .newCall(
                        Request.Builder()
                            .url(LocalEndpoint.baseUrl(target.host, target.port) + "/health")
                            .build()
                    )
                    .execute()
                    .use { response ->
                        require(response.isSuccessful) { "Computer is unavailable at this address" }
                        val source = response.body?.source() ?: error("Empty computer response")
                        source.request(4097)
                        require(source.buffer.size <= 4096) { "Oversized computer response" }
                        require(
                            WireJson.parseToJsonElement(source.readUtf8())
                                .jsonObject["version"]
                                ?.jsonPrimitive
                                ?.content == "1"
                        ) {
                            "Unsupported computer protocol"
                        }
                    }
            } finally {
                http.connectionPool.evictAll()
                http.dispatcher.executorService.shutdown()
            }
        }

    @Synchronized
    fun connect(target: PairedComputer) {
        disconnect()
        computer = target
        failures = 0
        open()
    }

    @Synchronized
    private fun open() {
        val target = computer ?: return
        val current = ++generation
        resetBrowser()
        resetSpotify()
        onStatus(if (failures == 0) ConnectionStatus.CONNECTING else ConnectionStatus.RECONNECTING)
        try {
            val base = LocalEndpoint.baseUrl(target.host, target.port)
            val http = pinnedClient(target.fingerprint, target.host)
            client = http
            sequence = 0
            socket =
                http.newWebSocket(
                    Request.Builder()
                        .url("${base.replaceFirst("https", "wss")}/ws")
                        .header("Authorization", "Bearer ${target.token}")
                        .build(),
                    object : WebSocketListener() {
                        override fun onOpen(webSocket: WebSocket, response: Response) =
                            synchronized(this@RemoteTransport) {
                                if (generation != current) {
                                    webSocket.cancel()
                                    return@synchronized
                                }
                                connected = true
                                failures = 0
                                onStatus(ConnectionStatus.CONNECTED)
                                if (onCatalog != null || onBrowser != null)
                                    loadCatalog(http, target, current)
                            }

                        override fun onMessage(webSocket: WebSocket, text: String) =
                            synchronized(this@RemoteTransport) {
                                if (generation != current) return@synchronized
                                if (text.toByteArray().size > 65536) {
                                    webSocket.close(1009, "Message too large")
                                    return@synchronized
                                }
                                runCatching {
                                        val envelope = WireJson.parseToJsonElement(text).jsonObject
                                        require(
                                            envelope["version"]?.jsonPrimitive?.content == "1"
                                        ) {
                                            "Unsupported agent protocol"
                                        }
                                        when (envelope["type"]?.jsonPrimitive?.content) {
                                            "state" -> {
                                                val state =
                                                    WireJson.decodeFromString<RemoteState>(text)
                                                        .validate()
                                                if (
                                                    selectedSession != state.activeSessionId ||
                                                        selectedPlayback?.tabId !=
                                                            state.playback?.tabId ||
                                                        selectedPlayback?.platform !=
                                                            state.playback?.platform ||
                                                        (browserMode == BrowserMode.LEGACY &&
                                                            selectedPlayback?.videoId !=
                                                                state.playback?.videoId)
                                                )
                                                    stopBrowser()
                                                selectedSession = state.activeSessionId
                                                selectedPlayback = state.playback
                                                onState(state)
                                                refreshBrowser()
                                                if (connected) {
                                                    receivedState = true
                                                    if (!spotifySupported)
                                                        focus?.attach { readFocus(http, target) }
                                                    refreshSpotify()
                                                }
                                            }
                                            "ack" -> {
                                                val ack =
                                                    WireJson.decodeFromString<Acknowledgement>(text)
                                                val accepted =
                                                    pending.remove(ack.id)?.also {
                                                        it.timeout.cancel()
                                                    }
                                                if (accepted != null) {
                                                    if (accepted.action == "browser.select") {
                                                        selectingBrowser = false
                                                        refreshBrowser()
                                                    }
                                                    if (
                                                        accepted.browser != null &&
                                                            !validBrowser(accepted.browser)
                                                    )
                                                        return@synchronized
                                                    if (accepted.spotify != null) {
                                                        if (!validSpotify(accepted.spotify))
                                                            return@synchronized
                                                        clearSpotify()
                                                    }
                                                    if (!ack.ok)
                                                        onError(
                                                            ack.error?.take(300)
                                                                ?: "Computer could not execute that action"
                                                        )
                                                    else onAccepted(accepted.action)
                                                    onResult(ack.id, accepted.action, ack.ok)
                                                }
                                            }
                                            else -> error("Unsupported agent message")
                                        }
                                    }
                                    .onFailure {
                                        onError(it.message?.take(300) ?: "Invalid agent state")
                                        webSocket.close(1002, "Invalid protocol message")
                                    }
                            }

                        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                            webSocket.close(1003, "Text JSON required")
                        }

                        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                            webSocket.close(code, reason)
                        }

                        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                            lost(current, false, code == 1002 || code == 1003)
                        }

                        override fun onFailure(
                            webSocket: WebSocket,
                            t: Throwable,
                            response: Response?,
                        ) {
                            if (generation == current)
                                onError(
                                    if (response?.code == 401)
                                        "Device authorization expired or was revoked. Pair again on Windows."
                                    else
                                        "Connection lost. Check the computer, LAN and certificate fingerprint."
                                )
                            lost(current, response?.code == 401, response?.code == 403)
                            response?.close()
                        }
                    },
                )
        } catch (error: Exception) {
            onError(error.message ?: "Connection failed")
            lost(current, false, true)
        }
    }

    private fun loadCatalog(http: OkHttpClient, target: PairedComputer, current: Long) {
        val call =
            http.newCall(
                Request.Builder()
                    .url(LocalEndpoint.baseUrl(target.host, target.port) + "/apps")
                    .header("Authorization", "Bearer ${target.token}")
                    .build()
            )
        call.timeout().timeout(8, TimeUnit.SECONDS)
        call.enqueue(
            object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    /* Older agents keep universal controls. */
                }

                override fun onResponse(call: Call, response: Response) {
                    response.use {
                        if (it.code == 404) {
                            synchronized(this@RemoteTransport) {
                                if (generation == current && connected) {
                                    browserMode = BrowserMode.LEGACY
                                    refreshBrowser()
                                }
                            }
                            return
                        }
                        val catalog =
                            runCatching {
                                    require(it.isSuccessful)
                                    val source = it.body?.source() ?: error("Empty app catalog")
                                    source.request(65537)
                                    require(source.buffer.size <= 65536)
                                    decodeAgentCatalog(it.code, source.readUtf8())
                                }
                                .getOrNull() ?: return
                        synchronized(this@RemoteTransport) {
                            if (generation == current && connected) {
                                browserMode =
                                    if ("guardedBrowserV1" in catalog.controls) BrowserMode.GUARDED
                                    else BrowserMode.LEGACY
                                spotifySupported = "targetedSpotifyV1" in catalog.controls
                                if (spotifySupported) {
                                    focus?.reset()
                                    focus?.visibility(false)
                                    refreshSpotify()
                                } else focus?.visibility(focusVisible)
                                onCatalog?.invoke(catalog)
                                clearBrowser()
                                refreshBrowser()
                            }
                        }
                    }
                }
            }
        )
    }

    @Synchronized
    private fun lost(current: Long, revoked: Boolean, terminal: Boolean = false) {
        if (current != generation) return
        focus?.reset()
        resetBrowser()
        resetSpotify()
        connected = false
        pending.forEach { (id, item) ->
            item.timeout.cancel()
            onResult(id, item.action, false)
        }
        pending.clear()
        client?.connectionPool?.evictAll()
        client?.dispatcher?.executorService?.shutdown()
        if (revoked) {
            computer = null
            onStatus(ConnectionStatus.REVOKED)
            return
        }
        if (terminal) {
            computer = null
            onStatus(ConnectionStatus.DISCONNECTED)
            return
        }
        failures++
        onStatus(ConnectionStatus.RECONNECTING)
        retry?.cancel()
        retry =
            scope.launch {
                delay((1000L shl failures.coerceAtMost(5)).coerceAtMost(30000))
                open()
            }
    }

    @Synchronized
    fun send(
        action: String,
        payload: JsonObject,
        expectedDeviceId: String? = null,
        browserBinding: BrowserBinding? = null,
        spotifyBinding: SpotifyBinding? = null,
    ): String? {
        // The Windows agent implements these two media commands via the
        // selected browser, not a desktop key. New clients must use their
        // captured browser binding and explicit absolute seek instead.
        if (isRawBrowserRelativeSeek(action, (payload["command"] as? JsonPrimitive)?.content))
            return null
        if (
            action in
                setOf(
                    "browser.command",
                    "browser.commandFor",
                    "browser.navigate",
                    "browser.navigateFor",
                )
        ) {
            if (browserBinding == null || !validBrowser(browserBinding)) return null
            val route = browserBinding.routeId
            if (route != null) {
                if (
                    !action.endsWith("For") ||
                        payload["routeId"]?.jsonPrimitive?.content != route ||
                        payload["sessionId"]?.jsonPrimitive?.content != browserBinding.sessionId
                )
                    return null
            } else if (action.endsWith("For")) return null
            if (
                action.startsWith("browser.command") &&
                    payload["command"]?.jsonPrimitive?.content !in
                        (browserState.playback?.capabilities ?: emptyList())
            )
                return null
            if (
                action.startsWith("browser.navigate") &&
                    payload["key"]?.jsonPrimitive?.content !in
                        setOf("up", "down", "left", "right", "enter", "escape")
            )
                return null
        }
        if (action == "spotify.commandFor") {
            if (
                spotifyBinding == null ||
                    !validSpotify(spotifyBinding) ||
                    payload["routeId"]?.jsonPrimitive?.content != spotifyBinding.routeId ||
                    pending.values.any { it.action == action }
            )
                return null
            val command = (payload["command"] as? JsonPrimitive)?.content ?: return null
            if (payload["position"] != null && payload["position"] !is JsonPrimitive) return null
            val position =
                (payload["position"] as? JsonPrimitive)?.let {
                    if (it.isString) return null
                    it.doubleOrNull ?: return null
                }
            if (spotifyState.playback?.admits(command, position) != true) return null
        }
        if (action == "browser.select" && selectingBrowser) return null
        // Check the expected target under the same lock as the socket write.
        if (expectedDeviceId != null && expectedDeviceId != computer?.deviceId) return null
        if (!connected) {
            onError("Connect to your computer first")
            return null
        }
        if (pending.size >= 100) {
            onError("Computer is busy. Wait for pending actions to finish.")
            return null
        }
        val id = UUID.randomUUID().toString()
        val command =
            RemoteCommand(id = id, sequence = ++sequence, action = action, payload = payload)
        if (socket?.send(WireJson.encodeToString(command)) != true) {
            onError("Command could not be sent. Try again after reconnecting.")
            return null
        }
        if (action == "browser.select") {
            selectingBrowser = true
            expectedBrowserSelection = payload["sessionId"]?.jsonPrimitive?.content
            stopBrowser()
        }
        val timeout =
            scope.launch {
                delay(
                    if (action == "input.text") 315000
                    else if (
                        action.startsWith("browser.") ||
                            action.startsWith("queue.") ||
                            action == "youtube.enqueue"
                    )
                        25000
                    else 10000
                )
                synchronized(this@RemoteTransport) {
                    pending.remove(id)?.let { expired ->
                        if (expired.action == "browser.select") {
                            selectingBrowser = false
                            refreshBrowser()
                        }
                        if (expired.browser != null && !validBrowser(expired.browser))
                            return@synchronized
                        if (expired.spotify != null) {
                            if (!validSpotify(expired.spotify)) return@synchronized
                            clearSpotify()
                        }
                        onResult(id, expired.action, false)
                        onError(
                            "Computer did not acknowledge the action. Check its state before retrying."
                        )
                    }
                }
            }
        pending[id] = PendingCommand(timeout, action, browserBinding, spotifyBinding)
        return id
    }

    @Synchronized
    fun disconnect() {
        ++generation
        focus?.reset()
        resetBrowser()
        resetSpotify()
        computer = null
        connected = false
        retry?.cancel()
        pending.forEach { (id, item) ->
            item.timeout.cancel()
            onResult(id, item.action, false)
        }
        pending.clear()
        socket?.close(1000, "App inactive")
        socket = null
        client?.connectionPool?.evictAll()
        client?.dispatcher?.executorService?.shutdown()
        client = null
        onStatus(ConnectionStatus.DISCONNECTED)
    }
}
