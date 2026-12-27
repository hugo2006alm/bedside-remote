package com.bedside.remote

import java.security.MessageDigest
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.Assert.*
import org.junit.Test

class TransportSecurityTest {
    @Test
    fun focusReadsOnlyOnVisibleValidatedSocketAndNeverSendsCommands() {
        server().use { pc ->
            val socket = java.util.concurrent.LinkedBlockingQueue<WebSocket>()
            val states = CountDownLatch(1)
            val presented = CountDownLatch(1)
            val commands = java.util.concurrent.atomic.AtomicInteger()
            pc.enqueue(
                MockResponse()
                    .withWebSocketUpgrade(
                        object : WebSocketListener() {
                            override fun onOpen(webSocket: WebSocket, response: Response) {
                                socket.add(webSocket)
                            }

                            override fun onMessage(webSocket: WebSocket, text: String) {
                                commands.incrementAndGet()
                            }

                            override fun onClosing(
                                webSocket: WebSocket,
                                code: Int,
                                reason: String,
                            ) {
                                webSocket.close(code, reason)
                            }
                        }
                    )
            )
            pc.enqueue(MockResponse().setBody("""{"version":1,"foregroundAppId":"spotify"}"""))
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
            val transport =
                RemoteTransport(
                    scope,
                    {},
                    { states.countDown() },
                    {},
                    {},
                    onFocus = {
                        if (it?.forSelected("desk") == DeskFocus.SPOTIFY) presented.countDown()
                    },
                )
            try {
                transport.connect(
                    PairedComputer(
                        "desk",
                        "Desk",
                        "127.0.0.1",
                        pc.port,
                        fingerprint,
                        "paired-token",
                    )
                )
                assertEquals("/ws", pc.takeRequest(5, TimeUnit.SECONDS)?.path)
                val peer = requireNotNull(socket.poll(5, TimeUnit.SECONDS))
                transport.setFocusVisible(true)
                assertNull(pc.takeRequest(200, TimeUnit.MILLISECONDS))
                transport.setFocusVisible(false)
                peer.send("""{"type":"state","version":1}""")
                assertTrue(states.await(5, TimeUnit.SECONDS))
                assertNull(pc.takeRequest(200, TimeUnit.MILLISECONDS))
                transport.setFocusVisible(true)
                val get = requireNotNull(pc.takeRequest(5, TimeUnit.SECONDS))
                assertEquals("GET", get.method)
                assertEquals("/context/v1", get.path)
                assertEquals("Bearer paired-token", get.getHeader("Authorization"))
                assertEquals("no-store", get.getHeader("Cache-Control"))
                assertTrue(presented.await(5, TimeUnit.SECONDS))
                transport.setFocusVisible(false)
                assertNull(pc.takeRequest(1200, TimeUnit.MILLISECONDS))
                assertEquals(0, commands.get())
            } finally {
                transport.disconnect()
                scope.cancel()
            }
        }
    }

    @Test
    fun contextTransportRejectsOversizeResponsesAndRedirects() = runBlocking {
        server().use { pc ->
            server().use { elsewhere ->
                // Chunk framing is an HTTP/1.1 wire feature, not an HTTP/2 body.
                val client =
                    RemoteTransport.pinnedClient(fingerprint, "127.0.0.1")
                        .newBuilder()
                        .protocols(listOf(okhttp3.Protocol.HTTP_1_1))
                        .build()
                val target =
                    PairedComputer(
                        "desk",
                        "Desk",
                        "127.0.0.1",
                        pc.port,
                        fingerprint,
                        "paired-token",
                    )
                val valid = """{"version":1,"foregroundAppId":"spotify"}"""
                try {
                    pc.enqueue(MockResponse().setChunkedBody(valid.padEnd(4096, ' '), 200))
                    assertEquals(FocusRead.Sample(DeskFocus.SPOTIFY), readFocus(client, target))
                    pc.enqueue(MockResponse().setChunkedBody(valid.padEnd(4097, ' '), 200))
                    assertEquals(FocusRead.Retry, readFocus(client, target))
                    pc.enqueue(
                        MockResponse()
                            .setResponseCode(307)
                            .addHeader("Location", "https://127.0.0.1:${elsewhere.port}/unexpected")
                    )
                    assertEquals(FocusRead.Retry, readFocus(client, target))
                    assertEquals(0, elsewhere.requestCount)
                    pc.enqueue(MockResponse().setResponseCode(403))
                    assertEquals(FocusRead.Denied, readFocus(client, target))
                    pc.enqueue(MockResponse().setResponseCode(404))
                    assertEquals(FocusRead.Unsupported, readFocus(client, target))
                } finally {
                    client.connectionPool.evictAll()
                    client.dispatcher.executorService.shutdown()
                }
            }
        }
    }

    @Test
    fun mediaLaunchUsesOnlyTheCurrentlyConnectedComputer() {
        server().use { first ->
            server().use { second ->
                val openedFirst = CountDownLatch(1)
                val openedSecond = CountDownLatch(1)
                val receivedSecond = java.util.concurrent.LinkedBlockingQueue<String>()
                val firstCommands = java.util.concurrent.atomic.AtomicInteger()
                first.enqueue(
                    MockResponse()
                        .withWebSocketUpgrade(
                            object : WebSocketListener() {
                                override fun onOpen(webSocket: WebSocket, response: Response) {
                                    openedFirst.countDown()
                                }

                                override fun onMessage(webSocket: WebSocket, text: String) {
                                    firstCommands.incrementAndGet()
                                }

                                override fun onClosing(
                                    webSocket: WebSocket,
                                    code: Int,
                                    reason: String,
                                ) {
                                    webSocket.close(code, reason)
                                }
                            }
                        )
                )
                second.enqueue(
                    MockResponse()
                        .withWebSocketUpgrade(
                            object : WebSocketListener() {
                                override fun onOpen(webSocket: WebSocket, response: Response) {
                                    openedSecond.countDown()
                                }

                                override fun onMessage(webSocket: WebSocket, text: String) {
                                    receivedSecond.add(text)
                                }

                                override fun onClosing(
                                    webSocket: WebSocket,
                                    code: Int,
                                    reason: String,
                                ) {
                                    webSocket.close(code, reason)
                                }
                            }
                        )
                )
                val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
                val connected = java.util.concurrent.Semaphore(0)
                val transport =
                    RemoteTransport(
                        scope,
                        { if (it == ConnectionStatus.CONNECTED) connected.release() },
                        {},
                        {},
                        {},
                    )
                try {
                    transport.connect(
                        PairedComputer(
                            "first",
                            "First",
                            "127.0.0.1",
                            first.port,
                            fingerprint,
                            "first-token",
                        )
                    )
                    assertTrue(
                        openedFirst.await(5, TimeUnit.SECONDS) &&
                            connected.tryAcquire(5, TimeUnit.SECONDS)
                    )
                    transport.connect(
                        PairedComputer(
                            "second",
                            "Second",
                            "127.0.0.1",
                            second.port,
                            fingerprint,
                            "second-token",
                        )
                    )
                    assertTrue(
                        openedSecond.await(5, TimeUnit.SECONDS) &&
                            connected.tryAcquire(5, TimeUnit.SECONDS)
                    )
                    // Late samples / a cancellation from the first surface cannot move or
                    // release a button on the newly selected computer.
                    for (action in
                        listOf("input.pointer", "input.scroll", "input.click", "input.drag")) {
                        assertNull(transport.send(action, JsonObject(emptyMap()), "first"))
                    }
                    val installed = MediaApp("netflix", "Netflix", "app")
                    val current = AppLaunchSelection("second", installed)
                    val catalog = AgentCatalog(apps = listOf(installed))
                    assertNull(
                        transport.sendAppLaunch(AppLaunchSelection("first", installed)) { catalog }
                    )
                    assertNull(
                        transport.sendAppLaunch(
                            AppLaunchSelection("second", installed.copy(kind = "browser"))
                        ) {
                            catalog
                        }
                    )
                    assertNull(
                        transport.sendAppLaunch(
                            AppLaunchSelection("second", installed.copy(name = "Old name"))
                        ) {
                            catalog
                        }
                    )
                    assertNull(transport.sendAppLaunch(current) { AgentCatalog() })
                    assertNull(transport.sendAppLaunch(current) { null })
                    assertNotNull(transport.sendAppLaunch(current) { catalog })
                    val message =
                        WireJson.parseToJsonElement(
                                requireNotNull(receivedSecond.poll(5, TimeUnit.SECONDS))
                            )
                            .jsonObject
                    assertEquals("app.launch", message["action"]?.jsonPrimitive?.content)
                    assertEquals(
                        JsonObject(mapOf("appId" to JsonPrimitive("netflix"))),
                        message["payload"],
                    )
                    assertNull(receivedSecond.poll(200, TimeUnit.MILLISECONDS))
                    assertEquals(0, firstCommands.get())
                } finally {
                    transport.disconnect()
                    scope.cancel()
                }
            }
        }
    }

    @Test
    fun fingerprintProbeReadsCandidateWithoutSendingAnyHttpRequest() = runBlocking {
        server().use { server ->
            assertEquals(
                fingerprint.uppercase(),
                RemoteTransport.readFingerprint("127.0.0.1", server.port),
            )
            assertEquals(0, server.requestCount)
            assertNull(server.takeRequest(200, TimeUnit.MILLISECONDS))
        }
        assertTrue(runCatching { RemoteTransport.readFingerprint("8.8.8.8", 443) }.isFailure)
    }

    @Test
    fun transientCloseDoesNotRevokeValidPairing() {
        for (code in listOf(1008, 1013)) {
            server().use { server ->
                val reconnecting = CountDownLatch(1)
                val statuses =
                    java.util.Collections.synchronizedList(mutableListOf<ConnectionStatus>())
                server.enqueue(
                    MockResponse()
                        .withWebSocketUpgrade(
                            object : WebSocketListener() {
                                override fun onOpen(webSocket: WebSocket, response: Response) {
                                    webSocket.close(code, "Retry later")
                                }

                                override fun onClosing(
                                    webSocket: WebSocket,
                                    code: Int,
                                    reason: String,
                                ) {
                                    webSocket.close(code, reason)
                                }
                            }
                        )
                )
                val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
                val transport =
                    RemoteTransport(
                        scope,
                        {
                            statuses.add(it)
                            if (it == ConnectionStatus.RECONNECTING) reconnecting.countDown()
                        },
                        {},
                        {},
                        {},
                    )
                try {
                    transport.connect(
                        PairedComputer(
                            "phone",
                            "PC",
                            "127.0.0.1",
                            server.port,
                            fingerprint,
                            "test-token",
                        )
                    )
                    assertTrue(reconnecting.await(5, TimeUnit.SECONDS))
                    assertFalse(statuses.contains(ConnectionStatus.REVOKED))
                } finally {
                    transport.disconnect()
                    scope.cancel()
                }
            }
        }
    }

    @Test
    fun endpointEditVerifiesPinWithoutSendingStoredToken() = runBlocking {
        server().use { server ->
            server.enqueue(MockResponse().setBody("""{"version":1,"name":"PC"}"""))
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
            val transport = RemoteTransport(scope, {}, {}, {}, {})
            try {
                val computer =
                    PairedComputer(
                        "phone",
                        "PC",
                        "127.0.0.1",
                        server.port,
                        fingerprint,
                        "private-token",
                    )
                transport.verifyEndpoint(computer)
                val request = server.takeRequest(5, TimeUnit.SECONDS)!!
                assertEquals("/health", request.path)
                assertNull(request.getHeader("Authorization"))
                assertTrue(
                    runCatching {
                            transport.verifyEndpoint(computer.copy(fingerprint = "00".repeat(32)))
                        }
                        .isFailure
                )
                assertEquals(1, server.requestCount)
            } finally {
                transport.disconnect()
                scope.cancel()
            }
        }
    }

    @Test
    fun rejectedAcknowledgementReportsFailedDraftWithoutAcceptance() {
        server().use { server ->
            val opened = CountDownLatch(1)
            val rejected = CountDownLatch(1)
            var accepted = false
            server.enqueue(
                MockResponse()
                    .withWebSocketUpgrade(
                        object : WebSocketListener() {
                            override fun onMessage(webSocket: WebSocket, text: String) {
                                val id =
                                    WireJson.parseToJsonElement(text)
                                        .jsonObject["id"]!!
                                        .jsonPrimitive
                                        .content
                                webSocket.send(
                                    """{"version":1,"type":"ack","id":"$id","ok":false,"error":"Busy"}"""
                                )
                            }

                            override fun onClosing(
                                webSocket: WebSocket,
                                code: Int,
                                reason: String,
                            ) {
                                webSocket.close(code, reason)
                            }
                        }
                    )
            )
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
            val transport =
                RemoteTransport(
                    scope,
                    { if (it == ConnectionStatus.CONNECTED) opened.countDown() },
                    {},
                    {},
                    { accepted = true },
                    { _, action, ok -> if (action == "input.text" && !ok) rejected.countDown() },
                )
            try {
                transport.connect(
                    PairedComputer(
                        "phone",
                        "PC",
                        "127.0.0.1",
                        server.port,
                        fingerprint,
                        "test-token",
                    )
                )
                assertTrue(opened.await(5, TimeUnit.SECONDS))
                transport.send(
                    "input.text",
                    JsonObject(mapOf("text" to JsonPrimitive("Keep this draft"))),
                )
                assertTrue(rejected.await(5, TimeUnit.SECONDS))
                assertFalse(accepted)
            } finally {
                transport.disconnect()
                scope.cancel()
            }
        }
    }

    @Test
    fun guardedBrowserUsesRenderedRouteAndNeverFallsBackAfterStaleState() {
        server().use { pc ->
            val peers = java.util.concurrent.LinkedBlockingQueue<WebSocket>()
            val commands = java.util.concurrent.LinkedBlockingQueue<JsonObject>()
            val ui = java.util.concurrent.atomic.AtomicReference(BrowserControlState())
            val errors = java.util.concurrent.LinkedBlockingQueue<String>()
            val routeA = "12345678-1234-1234-1234-123456789abc"
            val routeB = "12345678-1234-1234-1234-123456789abd"
            val routeC = "12345678-1234-1234-1234-123456789abe"
            fun playback(tab: Int, cap: String = "\"seek\",\"playPause\"") =
                """{"platform":"netflix","tabId":$tab,"title":"Episode","paused":true,"position":10,"duration":60,"ended":false,"capabilities":[$cap]}"""
            fun state(tab: Int) =
                """{"type":"state","version":1,"extensionConnected":true,"activeSessionId":"peer:$tab","sessions":[{"sessionId":"peer:$tab","tabId":$tab,"platform":"netflix","title":"Episode"}],"playback":${playback(tab)}}"""
            fun target(tab: Int, route: String, cap: String = "\"seek\",\"playPause\"") =
                """{"version":1,"target":{"sessionId":"peer:$tab","routeId":"$route","playback":${playback(tab, cap)}}}"""
            val response = java.util.concurrent.atomic.AtomicReference(target(1, routeA))
            val serverListener =
                object : WebSocketListener() {
                    override fun onOpen(webSocket: WebSocket, response: Response) {
                        peers.add(webSocket)
                    }

                    override fun onMessage(webSocket: WebSocket, text: String) {
                        commands.add(WireJson.parseToJsonElement(text).jsonObject)
                    }

                    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                        webSocket.close(code, reason)
                    }
                }
            pc.dispatcher =
                object : okhttp3.mockwebserver.Dispatcher() {
                    override fun dispatch(
                        request: okhttp3.mockwebserver.RecordedRequest
                    ): MockResponse =
                        when (request.path) {
                            "/ws" -> MockResponse().withWebSocketUpgrade(serverListener)
                            "/apps" ->
                                MockResponse()
                                    .setBody(
                                        """{"version":1,"controls":["guardedBrowserV1"],"apps":[]}"""
                                    )
                            "/browser/target/v1" -> {
                                assertEquals(
                                    "Bearer paired-token",
                                    request.getHeader("Authorization"),
                                )
                                assertEquals("no-store", request.getHeader("Cache-Control"))
                                MockResponse().setBody(response.get())
                            }
                            else -> MockResponse().setResponseCode(404)
                        }
                }
            fun waitFor(predicate: () -> Boolean) {
                val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(6)
                while (!predicate() && System.nanoTime() < deadline) Thread.sleep(10)
                assertTrue(predicate())
            }
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
            val transport =
                RemoteTransport(scope, {}, {}, { errors.add(it) }, {}, onBrowser = { ui.set(it) })
            try {
                transport.connect(
                    PairedComputer(
                        "desk",
                        "Desk",
                        "127.0.0.1",
                        pc.port,
                        fingerprint,
                        "paired-token",
                    )
                )
                val peer = requireNotNull(peers.poll(5, TimeUnit.SECONDS))
                peer.send(state(1))
                transport.setBrowserVisible(true)
                waitFor { ui.get().binding?.routeId == routeA }
                val a = requireNotNull(ui.get().binding)
                assertNull(
                    transport.send(
                        "browser.command",
                        JsonObject(mapOf("command" to JsonPrimitive("playPause"))),
                    )
                )
                assertNull(
                    transport.send(
                        "media.command",
                        JsonObject(mapOf("command" to JsonPrimitive("seekForward"))),
                    )
                )
                assertNull(
                    transport.send(
                        "media.command",
                        JsonObject(mapOf("command" to JsonPrimitive("seekBackward"))),
                    )
                )
                assertNull(a.relativeSeek)
                transport.sendBrowser(a, "seekBack10", null)
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                transport.sendBrowser(a, "seek", 11.0)
                val sent = requireNotNull(commands.poll(5, TimeUnit.SECONDS))
                assertEquals("browser.commandFor", sent["action"]?.jsonPrimitive?.content)
                assertEquals(
                    routeA,
                    sent["payload"]?.jsonObject?.get("routeId")?.jsonPrimitive?.content,
                )
                assertEquals(
                    "peer:1",
                    sent["payload"]?.jsonObject?.get("sessionId")?.jsonPrimitive?.content,
                )
                response.set(target(2, routeB))
                peer.send(state(2))
                waitFor { ui.get().binding?.routeId == routeB }
                val b = requireNotNull(ui.get().binding)
                transport.sendBrowser(a, "seek", 12.0)
                transport.sendBrowser(a, "right", null, navigation = true)
                peer.send(
                    """{"version":1,"type":"ack","id":${sent["id"]},"ok":false,"error":"old target"}"""
                )
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                assertNull(errors.poll(250, TimeUnit.MILLISECONDS))
                transport.sendBrowser(b, "left", null, navigation = true)
                assertEquals(
                    "browser.navigateFor",
                    commands.poll(5, TimeUnit.SECONDS)?.get("action")?.jsonPrimitive?.content,
                )
                // Same tab reload/source replacement, same selected session.
                response.set(target(2, routeC, "\"playPause\""))
                waitFor { ui.get().binding?.routeId == routeC }
                val c = requireNotNull(ui.get().binding)
                transport.sendBrowser(b, "playPause", null)
                transport.sendBrowser(c, "seek", 12.0)
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                response.set("""{"version":1,"target":null}""")
                waitFor { ui.get().guarded && ui.get().binding == null }
                transport.sendBrowser(c, "playPause", null)
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                // Same lease returns after a loss: old render remains revoked.
                response.set(target(2, routeC))
                waitFor { ui.get().binding?.routeId == routeC }
                assertNotEquals(c, ui.get().binding)
                transport.sendBrowser(c, "playPause", null)
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                val beforeMismatch = requireNotNull(ui.get().binding)
                response.set(target(2, routeC).replace("\"tabId\":2", "\"tabId\":3"))
                waitFor { ui.get().binding == null }
                transport.sendBrowser(beforeMismatch, "playPause", null)
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                response.set(target(2, routeC))
                waitFor { ui.get().binding?.routeId == routeC }
                val beforeHide = requireNotNull(ui.get().binding)
                transport.setBrowserVisible(false)
                transport.sendBrowser(beforeHide, "playPause", null)
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
            } finally {
                transport.disconnect()
                scope.cancel()
            }
        }
    }

    @Test
    fun negotiatedRelativeNetflixStepIsExactAndLosesAuthorityWithTheBinding() {
        server().use { pc ->
            val peers = java.util.concurrent.LinkedBlockingQueue<WebSocket>()
            val commands = java.util.concurrent.LinkedBlockingQueue<JsonObject>()
            val requests = java.util.concurrent.LinkedBlockingQueue<String>()
            val ui = java.util.concurrent.atomic.AtomicReference(BrowserControlState())
            val errors = java.util.concurrent.LinkedBlockingQueue<String>()
            val route = "12345678-1234-1234-1234-123456789abc"
            val player =
                """{"platform":"netflix","tabId":1,"title":"Episode","paused":true,"position":1,"duration":600,"ended":false,"capabilities":["seek","playPause"]}"""
            val state =
                """{"type":"state","version":1,"extensionConnected":true,"activeSessionId":"peer:1","sessions":[{"sessionId":"peer:1","tabId":1,"platform":"netflix","title":"Episode"}],"playback":$player}"""
            fun target(relative: Boolean) =
                """{"version":2,"target":{"sessionId":"peer:1","routeId":"$route","playback":$player,"relativeSeek":$relative}}"""
            val response = java.util.concurrent.atomic.AtomicReference(target(true))
            pc.dispatcher =
                object : okhttp3.mockwebserver.Dispatcher() {
                    override fun dispatch(
                        request: okhttp3.mockwebserver.RecordedRequest
                    ): MockResponse =
                        when (request.path) {
                            "/ws" ->
                                MockResponse()
                                    .withWebSocketUpgrade(
                                        object : WebSocketListener() {
                                            override fun onOpen(
                                                webSocket: WebSocket,
                                                response: Response,
                                            ) {
                                                peers.add(webSocket)
                                            }

                                            override fun onMessage(
                                                webSocket: WebSocket,
                                                text: String,
                                            ) {
                                                commands.add(
                                                    WireJson.parseToJsonElement(text).jsonObject
                                                )
                                            }

                                            override fun onClosing(
                                                webSocket: WebSocket,
                                                code: Int,
                                                reason: String,
                                            ) {
                                                webSocket.close(code, reason)
                                            }
                                        }
                                    )
                            "/apps" ->
                                MockResponse()
                                    .setBody(
                                        """{"version":1,"controls":["guardedBrowserV1","relativeSeekV1"],"apps":[]}"""
                                    )
                            "/browser/target/v2" -> {
                                assertEquals(
                                    "Bearer paired-token",
                                    request.getHeader("Authorization"),
                                )
                                assertEquals("no-store", request.getHeader("Cache-Control"))
                                requests.add("v2")
                                MockResponse().setBody(response.get())
                            }
                            "/browser/target/v1" -> {
                                requests.add("v1")
                                MockResponse().setResponseCode(404)
                            }
                            else -> MockResponse().setResponseCode(404)
                        }
                }
            fun waitFor(predicate: () -> Boolean) {
                val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(6)
                while (!predicate() && System.nanoTime() < deadline) Thread.sleep(10)
                assertTrue(predicate())
            }
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
            val transport =
                RemoteTransport(scope, {}, {}, { errors.add(it) }, {}, onBrowser = { ui.set(it) })
            try {
                transport.connect(
                    PairedComputer(
                        "desk",
                        "Desk",
                        "127.0.0.1",
                        pc.port,
                        fingerprint,
                        "paired-token",
                    )
                )
                val peer = requireNotNull(peers.poll(5, TimeUnit.SECONDS))
                peer.send(state)
                transport.setBrowserVisible(true)
                waitFor { ui.get().binding?.relativeSeek == true }
                val ready = requireNotNull(ui.get().binding)
                transport.sendBrowser(ready, "seekBack10", 89.0)
                assertNull(
                    transport.send(
                        "browser.commandFor",
                        JsonObject(
                            mapOf(
                                "sessionId" to JsonPrimitive(ready.sessionId),
                                "routeId" to JsonPrimitive(route),
                                "command" to JsonPrimitive("seekBack10"),
                                "delta" to JsonPrimitive(-10),
                            )
                        ),
                        browserBinding = ready,
                    )
                )
                assertNull(
                    transport.send(
                        "browser.command",
                        JsonObject(mapOf("command" to JsonPrimitive("seekBack10"))),
                    )
                )
                assertNull(
                    transport.send(
                        "media.command",
                        JsonObject(mapOf("command" to JsonPrimitive("seekForward10"))),
                    )
                )
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                transport.sendBrowser(ready, "seekBack10", null)
                val sent = requireNotNull(commands.poll(5, TimeUnit.SECONDS))
                assertEquals("browser.commandFor", sent["action"]?.jsonPrimitive?.content)
                assertEquals(
                    JsonObject(
                        mapOf(
                            "sessionId" to JsonPrimitive("peer:1"),
                            "routeId" to JsonPrimitive(route),
                            "command" to JsonPrimitive("seekBack10"),
                        )
                    ),
                    sent["payload"],
                )
                response.set(target(false))
                waitFor { ui.get().binding?.relativeSeek == false }
                val unsupported = requireNotNull(ui.get().binding)
                assertNotEquals(ready, unsupported)
                transport.sendBrowser(ready, "seekForward10", null)
                transport.sendBrowser(unsupported, "seekForward10", null)
                peer.send(
                    """{"version":1,"type":"ack","id":${sent["id"]},"ok":false,"error":"expired step"}"""
                )
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                assertNull(errors.poll(250, TimeUnit.MILLISECONDS))
                transport.sendBrowser(unsupported, "seek", 30.0)
                val absolute = requireNotNull(commands.poll(5, TimeUnit.SECONDS))
                assertEquals(JsonPrimitive(30.0), absolute["payload"]?.jsonObject?.get("position"))
                response.set(target(true))
                waitFor { ui.get().binding?.relativeSeek == true }
                val nextReady = requireNotNull(ui.get().binding)
                assertNotEquals(ready, nextReady)
                transport.sendBrowser(ready, "seekBack10", null)
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                transport.sendBrowser(nextReady, "seekForward10", null)
                val forward = requireNotNull(commands.poll(5, TimeUnit.SECONDS))
                assertEquals(
                    JsonPrimitive("seekForward10"),
                    forward["payload"]?.jsonObject?.get("command"),
                )
                peer.send(
                    """{"version":1,"type":"ack","id":${forward["id"]},"ok":false,"error":"step unavailable"}"""
                )
                assertEquals("step unavailable", errors.poll(5, TimeUnit.SECONDS))
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                // Malformed v2 must not silently become a valid legacy target.
                response.set(target(true).replace("\"version\":2", "\"version\":1"))
                waitFor { ui.get().guarded && ui.get().binding == null }
                transport.sendBrowser(nextReady, "seekForward10", null)
                assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                assertFalse(requests.contains("v1"))
            } finally {
                transport.disconnect()
                scope.cancel()
            }
        }
    }

    @Test
    fun browserStepOfferPreservesAbsoluteOnlyOnOlderOrOtherPlayers() {
        val v1 =
            """{"version":1,"target":{"sessionId":"peer:1","routeId":"12345678-1234-1234-1234-123456789abc","playback":{"platform":"netflix","tabId":1,"title":"Episode","paused":true,"position":1,"duration":2,"ended":false,"capabilities":["seek"]}}}"""
        val v2 =
            v1.replace("\"version\":1", "\"version\":2")
                .replace("\"playback\":", "\"relativeSeek\":true,\"playback\":")
        assertNull(decodeBrowserTarget(200, v2))
        assertNull(decodeBrowserTarget(200, v1, expectedVersion = 2))
        val ready = requireNotNull(decodeBrowserTarget(200, v2, expectedVersion = 2))
        for (invalid in
            listOf(
                v2.replace("\"relativeSeek\":true,", ""),
                v2.replace("\"relativeSeek\":true", "\"relativeSeek\":null"),
                v2.replace("\"relativeSeek\":true", "\"relativeSeek\":\"true\""),
                v2.replace("\"relativeSeek\":true", "\"relativeSeek\":1"),
                v2.replace("\"netflix\"", "\"youtube\""),
                v2.replace("\"seek\"", "\"playPause\""),
            )) {
            assertNull(decodeBrowserTarget(200, invalid, expectedVersion = 2))
        }
        val legacy = BrowserBinding("old", "peer:1", ready.routeId)
        val supported = BrowserBinding("new", "peer:1", ready.routeId, relativeSeek = true)
        val unsupported = BrowserBinding("disabled", "peer:1", ready.routeId, relativeSeek = false)
        assertEquals(
            BrowserStep("seekBack10", null),
            BrowserStep.make(false, ready.playback, supported),
        )
        assertEquals(
            BrowserStep("seekForward10", null),
            BrowserStep.make(true, ready.playback.copy(paused = false), supported),
        )
        assertNull(BrowserStep.make(true, ready.playback, unsupported))
        assertEquals(BrowserStep("seek", 0.0), BrowserStep.make(false, ready.playback, legacy))
        assertEquals(BrowserStep("seek", 2.0), BrowserStep.make(true, ready.playback, legacy))
        assertEquals(
            BrowserStep("seek", 2.0),
            BrowserStep.make(true, ready.playback.copy(platform = "youtube"), unsupported),
        )
        assertEquals(BrowserMode.UNKNOWN, BrowserMode.negotiate(listOf("relativeSeekV1")))
        assertEquals(BrowserMode.LEGACY, BrowserMode.negotiate(listOf("other")))
        assertEquals(1, BrowserMode.negotiate(listOf("guardedBrowserV1")).targetVersion)
        assertEquals(
            2,
            BrowserMode.negotiate(listOf("guardedBrowserV1", "relativeSeekV1")).targetVersion,
        )
    }

    @Test
    fun browserTargetParserRejectsMalformedAndOversizedResponses() {
        val valid =
            """{"version":1,"target":{"sessionId":"peer:1","routeId":"12345678-1234-1234-1234-123456789abc","playback":{"platform":"netflix","tabId":1,"title":"Episode","paused":true,"position":0,"duration":1,"ended":false,"capabilities":["seek"]}}}"""
        assertNotNull(decodeBrowserTarget(200, valid))
        assertNull(decodeBrowserTarget(404, valid))
        assertNull(decodeBrowserTarget(200, valid.padEnd(4097, ' ')))
        assertNull(decodeBrowserTarget(200, valid.replace("123456789abc", "123456789ABC")))
        assertNull(decodeBrowserTarget(200, valid.replace("\"seek\"", "\"arbitrary\"")))
        assertNull(
            decodeBrowserTarget(
                200,
                valid.replace("\"title\":\"Episode\"", "\"title\":\"Episode\",\"thumbnail\":null"),
            )
        )
        assertNull(decodeBrowserTarget(200, valid.replace("\"seek\"", "\"seek\",\"seek\"")))

        assertNull(
            decodeBrowserTarget(
                200,
                valid.replace("\"title\":\"Episode\"", "\"title\":\"Episode\",\"src\":\"private\""),
            )
        )
    }

    @Test
    fun catalogNegotiationRejectsCoercedOrDuplicateControlMarkers() {
        val valid = """{"version":1,"controls":["guardedBrowserV1"],"apps":[]}"""
        assertNotNull(decodeAgentCatalog(200, valid))
        assertNotNull(decodeAgentCatalog(200, valid.replace("guardedBrowserV1", "futureControl")))
        assertNull(decodeAgentCatalog(200, valid.replace("\"guardedBrowserV1\"", "true")))
        assertNull(
            decodeAgentCatalog(
                200,
                valid.replace("\"guardedBrowserV1\"", "\"guardedBrowserV1\",\"guardedBrowserV1\""),
            )
        )
        assertNull(
            decodeAgentCatalog(
                200,
                valid.replace("[]", """[{"appId":"youtube","name":"YouTube","kind":"invalid"}]"""),
            )
        )
        assertNull(decodeAgentCatalog(200, valid.padEnd(65537, ' ')))
    }

    @Test
    fun legacyRequiresAnExplicitValidCatalogAndManualBrowserTicket() {
        for (catalog in listOf("""{"version":1,"controls":[],"apps":[]}""", "{}")) {
            server().use { pc ->
                val peers = java.util.concurrent.LinkedBlockingQueue<WebSocket>()
                val commands = java.util.concurrent.LinkedBlockingQueue<JsonObject>()
                val ui = java.util.concurrent.atomic.AtomicReference(BrowserControlState())
                val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
                pc.enqueue(
                    MockResponse()
                        .withWebSocketUpgrade(
                            object : WebSocketListener() {
                                override fun onOpen(webSocket: WebSocket, response: Response) {
                                    peers.add(webSocket)
                                }

                                override fun onMessage(webSocket: WebSocket, text: String) {
                                    commands.add(WireJson.parseToJsonElement(text).jsonObject)
                                }

                                override fun onClosing(
                                    webSocket: WebSocket,
                                    code: Int,
                                    reason: String,
                                ) {
                                    webSocket.close(code, reason)
                                }
                            }
                        )
                )
                pc.enqueue(MockResponse().setBody(catalog))
                val transport = RemoteTransport(scope, {}, {}, {}, {}, onBrowser = { ui.set(it) })
                try {
                    transport.connect(
                        PairedComputer(
                            "desk",
                            "Desk",
                            "127.0.0.1",
                            pc.port,
                            fingerprint,
                            "paired-token",
                        )
                    )
                    val peer = requireNotNull(peers.poll(5, TimeUnit.SECONDS))
                    assertEquals("/ws", pc.takeRequest(5, TimeUnit.SECONDS)?.path)
                    assertEquals("/apps", pc.takeRequest(5, TimeUnit.SECONDS)?.path)
                    peer.send(
                        """{"type":"state","version":1,"extensionConnected":true,"activeSessionId":"peer:1","sessions":[{"sessionId":"peer:1","tabId":1,"platform":"netflix","title":"Episode"}],"playback":{"platform":"netflix","tabId":1,"title":"Episode","paused":true,"position":1,"duration":2,"ended":false,"capabilities":["playPause"]}}"""
                    )
                    transport.setBrowserVisible(true)
                    if (catalog == "{}") {
                        assertNull(pc.takeRequest(500, TimeUnit.MILLISECONDS))
                        assertNull(ui.get().binding)
                        transport.sendBrowser(
                            BrowserBinding("forged", "peer:1", null),
                            "playPause",
                            null,
                        )
                        assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                    } else {
                        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
                        while (ui.get().binding == null && System.nanoTime() < deadline) Thread
                            .sleep(10)
                        val ticket = requireNotNull(ui.get().binding)
                        assertNull(ticket.routeId)
                        assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                        transport.sendBrowser(ticket, "playPause", null)
                        assertEquals(
                            "browser.command",
                            commands
                                .poll(5, TimeUnit.SECONDS)
                                ?.get("action")
                                ?.jsonPrimitive
                                ?.content,
                        )
                        // No guarded endpoint polling or automatic navigation in a legacy
                        // connection.
                        assertNull(pc.takeRequest(250, TimeUnit.MILLISECONDS))
                        transport.setBrowserVisible(false)
                        transport.sendBrowser(ticket, "playPause", null)
                        assertNull(commands.poll(250, TimeUnit.MILLISECONDS))
                    }
                } finally {
                    transport.disconnect()
                    scope.cancel()
                }
            }
        }
    }

    private val certificate =
        HeldCertificate.Builder()
            .commonName("Bedside test")
            .addSubjectAlternativeName("127.0.0.1")
            .build()
    private val fingerprint =
        MessageDigest.getInstance("SHA-256").digest(certificate.certificate.encoded).joinToString(
            ""
        ) {
            "%02x".format(it.toInt() and 255)
        }

    private fun server() =
        MockWebServer().apply {
            useHttps(
                HandshakeCertificates.Builder()
                    .heldCertificate(certificate)
                    .build()
                    .sslSocketFactory(),
                false,
            )
            start()
        }

    @Test
    fun pinnedPairingSendsSecretOnlyToVerifiedComputer() = runBlocking {
        server().use { server ->
            server.enqueue(
                MockResponse()
                    .setBody(
                        """{"version":1,"deviceId":"phone","token":"${"a".repeat(64)}","deviceName":"Bedroom PC"}"""
                    )
            )
            val paired =
                RemoteTransport.pair("127.0.0.1", server.port, fingerprint, "123456", "Test phone")
            assertEquals("Bedroom PC", paired.name)
            assertEquals(fingerprint, paired.fingerprint)
            val request = server.takeRequest(5, TimeUnit.SECONDS)!!
            assertEquals("/pair", request.path)
            assertTrue(request.body.readUtf8().contains("123456"))
            assertNull(request.getHeader("Authorization"))
        }
    }

    @Test
    fun mismatchedPinNeverSendsPairingSecret() = runBlocking {
        server().use { server ->
            val result = runCatching {
                RemoteTransport.pair(
                    "127.0.0.1",
                    server.port,
                    "00".repeat(32),
                    "123456",
                    "Test phone",
                )
            }
            assertTrue(result.isFailure)
            assertEquals(0, server.requestCount)
        }
    }

    @Test
    fun websocketAuthenticatesAndSequencesCommands() {
        server().use { server ->
            val opened = CountDownLatch(1)
            val received = CountDownLatch(2)
            val accepted = CountDownLatch(2)
            val commands = java.util.Collections.synchronizedList(mutableListOf<String>())
            server.enqueue(
                MockResponse()
                    .withWebSocketUpgrade(
                        object : WebSocketListener() {
                            override fun onOpen(webSocket: WebSocket, response: Response) {
                                webSocket.send(
                                    WireJson.encodeToString(RemoteState.serializer(), RemoteState())
                                )
                            }

                            override fun onClosing(
                                webSocket: WebSocket,
                                code: Int,
                                reason: String,
                            ) {
                                webSocket.close(code, reason)
                            }

                            override fun onMessage(webSocket: WebSocket, text: String) {
                                commands.add(text)
                                val id =
                                    WireJson.parseToJsonElement(text)
                                        .jsonObject["id"]!!
                                        .jsonPrimitive
                                        .content
                                webSocket.send(
                                    """{"version":1,"type":"ack","id":"$id","ok":true}"""
                                )
                                received.countDown()
                            }
                        }
                    )
            )
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
            val transport =
                RemoteTransport(
                    scope,
                    { if (it == ConnectionStatus.CONNECTED) opened.countDown() },
                    {},
                    {},
                    { accepted.countDown() },
                )
            try {
                transport.connect(
                    PairedComputer(
                        "phone",
                        "PC",
                        "127.0.0.1",
                        server.port,
                        fingerprint,
                        "token-for-loopback-test",
                    )
                )
                assertTrue(opened.await(5, TimeUnit.SECONDS))
                // A stale composer must not type on the newly selected socket, nor reserve a
                // sequence.
                assertNull(
                    transport.send(
                        "input.text",
                        JsonObject(mapOf("text" to JsonPrimitive("old draft"))),
                        "another-device",
                    )
                )
                transport.send(
                    "input.key",
                    JsonObject(mapOf("key" to JsonPrimitive("up"))),
                    "phone",
                )
                transport.send("input.key", JsonObject(mapOf("key" to JsonPrimitive("enter"))))
                assertTrue(received.await(5, TimeUnit.SECONDS))
                assertTrue(accepted.await(5, TimeUnit.SECONDS))
                val request = server.takeRequest(5, TimeUnit.SECONDS)!!
                assertEquals("Bearer token-for-loopback-test", request.getHeader("Authorization"))
                assertEquals("/ws", request.path)
                assertEquals(
                    listOf("1", "2"),
                    commands.map {
                        WireJson.parseToJsonElement(it)
                            .jsonObject["sequence"]!!
                            .jsonPrimitive
                            .content
                    },
                )
                transport.disconnect()
                assertNull(
                    transport.send("input.key", JsonObject(mapOf("key" to JsonPrimitive("up"))))
                )
            } finally {
                transport.disconnect()
                scope.cancel()
            }
        }
    }
}
