package com.bedside.remote

import android.graphics.Bitmap
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.test.*
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class RemoteAccessibilityTest {
    @get:Rule val compose = createComposeRule()

    /** Read actual window focus from the activity composition, not the idle clock. */
    @Composable
    private fun ObserveActivityFocus(history: CopyOnWriteArrayList<Boolean>) {
        val focused = LocalWindowInfo.current.isWindowFocused
        SideEffect { if (history.lastOrNull() != focused) history += focused }
    }

    private fun awaitActivityFocus(
        history: CopyOnWriteArrayList<Boolean>,
        focused: Boolean,
        stage: String,
    ) {
        try {
            compose.waitUntil(5_000) { history.lastOrNull() == focused }
        } catch (failure: ComposeTimeoutException) {
            throw AssertionError(
                "$stage: expected activity focus $focused, observed $history",
                failure,
            )
        }
    }

    private fun awaitBrowserRequest(
        history: CopyOnWriteArrayList<Boolean>,
        visible: Boolean,
        stage: String,
    ) {
        try {
            compose.waitUntil(5_000) { history.lastOrNull() == visible }
        } catch (failure: ComposeTimeoutException) {
            throw AssertionError(
                "$stage: expected scoped browser request $visible, observed $history",
                failure,
            )
        }
    }

    private fun awaitEnabledDpad(description: String): SemanticsNodeInteraction {
        // A dialog D-pad can exist in semantics before WindowManager gives its
        // window focus. Never invoke a disabled semantics action or repeat a tap.
        compose.waitUntil(5_000) {
            compose
                .onAllNodes(hasContentDescription(description) and isEnabled())
                .fetchSemanticsNodes()
                .size == 1
        }
        return compose
            .onNodeWithContentDescription(description)
            .performScrollTo()
            .assertIsDisplayed()
            .assertIsEnabled()
            .assertHasClickAction()
    }

    @Test
    fun scrollPreferenceUsesSettingsAndSurvivesAStoreReload() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val name = "test-scroll-" + java.util.UUID.randomUUID()
        val isolated =
            object : android.content.ContextWrapper(ctx) {
                override fun getSharedPreferences(key: String, mode: Int) =
                    ctx.getSharedPreferences(name, mode)
            }
        try {
            val store = SecureStore(isolated)
            val inverted = mutableStateOf(store.invertVerticalScroll)
            assertEquals(false, inverted.value)
            compose.setContent {
                BedsideTheme {
                    RemoteContent(
                        AppState(invertVerticalScroll = inverted.value),
                        RemoteActions(
                            invertVerticalScroll = {
                                store.invertVerticalScroll = it
                                inverted.value = it
                            }
                        ),
                    )
                }
            }
            compose.onNodeWithContentDescription("More controls").performClick()
            compose.onNodeWithText("Settings").performClick()
            val toggle = compose.onNodeWithContentDescription("Invert vertical scroll")
            toggle.performScrollTo().assertIsOff().performClick().assertIsOn()
            compose.runOnIdle {
                // Commit waits for the earlier asynchronous apply, then read the
                // actual isolated XML (a second SharedPreferences object is cached).
                check(ctx.getSharedPreferences(name, 0).edit().commit())
                val xml = File(ctx.applicationInfo.dataDir, "shared_prefs/$name.xml")
                val root =
                    javax.xml.parsers.DocumentBuilderFactory.newInstance()
                        .newDocumentBuilder()
                        .parse(xml)
                        .documentElement
                val values = root.getElementsByTagName("boolean")
                val pref =
                    (0 until values.length)
                        .map { values.item(it) as org.w3c.dom.Element }
                        .single { it.getAttribute("name") == "invertVerticalScroll" }
                assertEquals("true", pref.getAttribute("value"))
                assertEquals(true, SecureStore(isolated).invertVerticalScroll)
            }
        } finally {
            ctx.deleteSharedPreferences(name)
        }
    }

    @Test
    fun ambientPreferencePersistsAndDoesNotSendCommands() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val prefs = ctx.getSharedPreferences("bedside-presentation-v1", 0)
        val old = prefs.all["ambientAnimation"] as? Boolean
        prefs.edit().remove("ambientAnimation").commit()
        val instance = androidx.compose.runtime.mutableIntStateOf(0)
        var sends = 0
        try {
            compose.setContent {
                androidx.compose.runtime.key(instance.intValue) {
                    BedsideTheme {
                        RemoteContent(
                            AppState(reducedMotion = true),
                            RemoteActions(
                                media = { sends++ },
                                browser = { _, _, _ -> sends++ },
                                pointer = { _, _ -> sends++ },
                            ),
                        )
                    }
                }
            }
            compose.onNodeWithContentDescription("More controls").performClick()
            compose.onNodeWithText("Settings").performClick()
            compose
                .onNodeWithContentDescription("Ambient reflection")
                .performScrollTo()
                .assertIsOn()
                .performClick()
                .assertIsOff()
            compose.runOnIdle {
                check(prefs.edit().commit())
                assertEquals(false, prefs.getBoolean("ambientAnimation", true))
                instance.intValue++
            }
            compose.onNodeWithContentDescription("More controls").performClick()
            compose.onNodeWithText("Settings").performClick()
            compose
                .onNodeWithContentDescription("Ambient reflection")
                .performScrollTo()
                .assertIsOff()
            compose.runOnIdle { assertEquals(0, sends) }
        } finally {
            val edit = prefs.edit()
            if (old == null) edit.remove("ambientAnimation")
            else edit.putBoolean("ambientAnimation", old)
            edit.commit()
        }
    }

    @Test
    fun multipleAvailableComputersRequireAnExplicitChoice() {
        val first = PairedComputer("first", "Office PC", "192.168.1.2", 8765, "", "")
        val second = PairedComputer("second", "Bedroom PC", "192.168.1.3", 8765, "", "")
        var selected: String? = null
        compose.setContent {
            BedsideTheme {
                RemoteContent(
                    AppState(
                        computers = listOf(first, second),
                        reachableIds = setOf("first", "second"),
                    ),
                    RemoteActions(select = { selected = it.deviceId }),
                )
            }
        }
        compose.onNodeWithText("Choose which computer to control.").assertIsDisplayed()
        assertEquals(null, selected)
        compose.onAllNodesWithText("Connect")[1].performScrollTo().performClick()
        assertEquals("second", selected)
    }

    @Test
    fun remoteOpensOnTrackpadWithNoPermanentDirectionalPad() {
        compose.setContent {
            BedsideTheme {
                RemoteContent(AppState(status = ConnectionStatus.CONNECTED), RemoteActions())
            }
        }
        compose
            .onNodeWithContentDescription("Computer trackpad", substring = true)
            .assertIsDisplayed()
        compose.onNodeWithContentDescription("Type on computer").assertIsDisplayed()
        compose.onNodeWithContentDescription("Move up").assertDoesNotExist()
        compose.onNodeWithText("Touch").assertDoesNotExist()
    }

    @Test
    fun captureRemoteWithAndWithoutContextualPlayback() {
        val current = mutableStateOf(AppState())
        val light = mutableStateOf(false)
        compose.setContent {
            BedsideTheme(light.value) { RemoteContent(current.value, RemoteActions()) }
        }
        val connected = AppState(status = ConnectionStatus.CONNECTED)
        val youtube =
            Playback(
                platform = "youtube",
                tabId = 1,
                title = "A quiet evening",
                paused = false,
                position = 318.0,
                duration = 1200.0,
                ended = false,
                capabilities = listOf("playPause", "seek", "fullscreen"),
            )
        val netflix = youtube.copy(platform = "netflix", title = "Evening series · Episode 3")
        val netflixActions =
            netflix.copy(
                capabilities = netflix.capabilities + listOf("skipIntro", "nextEpisode", "audio")
            )
        val scenarios =
            listOf(
                Triple("disconnected", AppState(), null),
                Triple("idle", connected, null),
                Triple("youtube", connected, youtube),
                Triple("netflix", connected, netflix),
                Triple("netflix-actions", connected, netflixActions),
            )
        val output = InstrumentationRegistry.getArguments().getString("additionalTestOutputDir")
        for (lightMode in listOf(false, true)) {
            for ((name, base, playback) in scenarios) {
                compose.runOnIdle {
                    light.value = lightMode
                    current.value =
                        base.copy(
                            reducedMotion = true,
                            remote =
                                RemoteState(
                                    extensionConnected = playback != null,
                                    activeSessionId = playback?.let { "browser:1" },
                                    sessions =
                                        playback?.let {
                                            listOf(
                                                BrowserSession(
                                                    "browser:1",
                                                    1,
                                                    it.platform,
                                                    it.title,
                                                )
                                            )
                                        } ?: emptyList(),
                                    playback = playback,
                                ),
                            browserControl =
                                BrowserControlState(
                                    guarded = true,
                                    binding =
                                        playback?.let {
                                            BrowserBinding(
                                                "fixture-$name",
                                                "browser:1",
                                                "fixture-route",
                                            )
                                        },
                                    playback = playback,
                                ),
                        )
                }
                compose
                    .onNodeWithContentDescription("Computer trackpad", substring = true)
                    .assertIsDisplayed()
                if (playback != null) {
                    compose.onNodeWithContentDescription("Pause browser").assertDoesNotExist()
                    compose.onNodeWithContentDescription("Open media apps").performClick()
                    compose.onNodeWithText("Browser playback").performClick()
                    compose.onNodeWithContentDescription("Pause browser").assertIsDisplayed()
                    compose.onNodeWithContentDescription("Exit fullscreen").assertExists()
                }
                if (playback == netflixActions) compose.onNodeWithText("Skip intro").assertExists()
                if (output != null) {
                    val theme = if (lightMode) "light" else "dark"
                    val directory = File(output).apply { mkdirs() }
                    val screenshot = compose.onRoot().captureToImage().asAndroidBitmap()
                    File(directory, "remote-$theme-$name.png").outputStream().use {
                        screenshot.compress(Bitmap.CompressFormat.PNG, 100, it)
                    }
                }
                if (playback != null)
                    compose.onNodeWithContentDescription("Computer mouse").performClick()
            }
        }
    }

    @Test
    fun writeModeRetainsQuickSpace() {
        val sent = mutableListOf<String>()
        compose.setContent {
            BedsideTheme {
                KeyboardDialog(
                    AppState(status = ConnectionStatus.CONNECTED),
                    RemoteActions(key = { sent.add(it) }),
                    {},
                )
            }
        }
        compose.onNodeWithText("Space").performScrollTo().performClick()
        compose.runOnIdle { assertEquals(listOf("space"), sent) }
    }

    @Test
    fun keyStudioEmitsOneAtomicShortcutAndClearsTheModifier() {
        val received = mutableListOf<Pair<String, List<String>>>()
        compose.setContent {
            BedsideTheme {
                KeyboardDialog(
                    AppState(
                        status = ConnectionStatus.CONNECTED,
                        catalog = AgentCatalog(controls = listOf("keyStudio")),
                    ),
                    RemoteActions(stroke = { key, mods -> received += key to mods }),
                    {},
                )
            }
        }
        compose.onNodeWithText("PC keys").performClick()
        compose.onNodeWithText("Ctrl").performClick()
        compose.onNodeWithText("Home").performScrollTo().performClick()
        compose.onNodeWithText("Home").performScrollTo().performClick()
        compose.runOnIdle {
            assertEquals(
                listOf("lineHome" to listOf("ctrl"), "lineHome" to emptyList<String>()),
                received,
            )
        }
    }

    @Test
    fun keyboardKeepsRejectedDraftAndClearsOnlyAfterAcceptedAcknowledgement() {
        val state =
            mutableStateOf(AppState(status = ConnectionStatus.CONNECTED, selectedId = "desk"))
        var attempts = 0
        compose.setContent {
            BedsideTheme {
                KeyboardDialog(
                    state.value,
                    RemoteActions(
                        textForComputer = { target, _ ->
                            assertEquals("desk", target)
                            state.value = state.value.copy(textPending = true)
                            "command-${++attempts}"
                        }
                    ),
                    {},
                )
            }
        }
        compose.onNodeWithText("Text to send").performTextInput("Keep café 😀")
        compose.onNodeWithText("Send text").performClick()
        compose.onNodeWithText("Text to send").assertTextContains("Keep café 😀")
        compose.runOnIdle { state.value = state.value.copy(textPending = false, error = "Busy") }
        compose.onNodeWithText("Text to send").assertTextContains("Keep café 😀")
        compose.onNodeWithText("Send text").performClick()
        compose.runOnIdle { state.value = state.value.copy(acceptedTextId = "command-1") }
        compose.onNodeWithText("Text to send").assertTextContains("Keep café 😀")
        compose.runOnIdle {
            state.value = state.value.copy(textPending = false, acceptedTextId = "command-2")
        }
        compose
            .onNodeWithText("Text to send")
            .assert(
                SemanticsMatcher.expectValue(
                    androidx.compose.ui.semantics.SemanticsProperties.EditableText,
                    androidx.compose.ui.text.AnnotatedString(""),
                )
            )
    }

    @Test
    fun inlineEditorKeepsPadLiveAndDropsDraftOnComputerChange() {
        val state =
            mutableStateOf(AppState(status = ConnectionStatus.CONNECTED, selectedId = "desk"))
        val deliveries = mutableListOf<Pair<String, String>>()
        compose.setContent {
            BedsideTheme {
                RemoteContent(
                    state.value,
                    RemoteActions(
                        textForComputer = { pc, value ->
                            deliveries += pc to value
                            "first"
                        }
                    ),
                )
            }
        }
        compose.onNodeWithContentDescription("Type on computer").performClick()
        compose.onNodeWithTag("plate-draft").performTextInput("local draft")
        compose.onNodeWithContentDescription("Computer trackpad.", substring = true).assertExists()
        compose.runOnIdle { assertEquals(0, deliveries.size) }
        compose.onNodeWithContentDescription("Send text to computer").performClick()
        compose.runOnIdle { assertEquals(listOf("desk" to "local draft"), deliveries) }
        compose.onNodeWithTag("plate-draft").performTextReplacement("typed after sending")
        compose.runOnIdle { state.value = state.value.copy(acceptedTextId = "first") }
        compose.onNodeWithTag("plate-draft").assertTextContains("typed after sending")
        compose.runOnIdle { state.value = state.value.copy(selectedId = "another") }
        compose.onNodeWithTag("plate-draft").assertDoesNotExist()
        compose.onNodeWithContentDescription("Type on computer").performClick()
        compose
            .onNodeWithTag("plate-draft")
            .assert(
                SemanticsMatcher.expectValue(
                    androidx.compose.ui.semantics.SemanticsProperties.EditableText,
                    androidx.compose.ui.text.AnnotatedString(""),
                )
            )
        compose.runOnIdle { assertEquals(1, deliveries.size) }
    }

    @Test
    fun survivingBrowserCanBeSelectedWhenPreviousTargetDisappears() {
        var selected = ""
        val state =
            AppState(
                status = ConnectionStatus.CONNECTED,
                remote =
                    RemoteState(
                        extensionConnected = true,
                        sessions =
                            listOf(
                                BrowserSession("remaining:2", 2, "youtube", "Remaining paused tab")
                            ),
                    ),
            )
        compose.setContent {
            BedsideTheme { PlaybackPanel(state, RemoteActions(session = { selected = it })) }
        }
        compose.onNodeWithContentDescription("Choose browser tab").performClick()
        compose.onNodeWithText("Remaining paused tab").performClick()
        assertEquals("remaining:2", selected)
    }

    @Test
    fun fingerprintConfirmationHasOneNamedCheckboxTarget() {
        compose.setContent {
            BedsideTheme {
                PairDialog(false, null, null, { _, _, _, _, _ -> }, {}, { _, _ -> "AB".repeat(32) })
            }
        }
        compose
            .onNodeWithText("I compared all 64 fingerprint digits with Windows")
            .performScrollTo()
            .assertIsNotEnabled()
        compose
            .onNodeWithText("Computer IP address")
            .performScrollTo()
            .performTextInput("127.0.0.1")
        compose.waitUntil(5000) {
            compose
                .onAllNodesWithText("ABABABAB ".repeat(7) + "ABABABAB")
                .fetchSemanticsNodes()
                .isNotEmpty()
        }
        compose
            .onNodeWithText("I compared all 64 fingerprint digits with Windows")
            .performScrollTo()
            .assertHasClickAction()
            .performClick()
            .assertIsOn()
    }

    @Test
    fun gridButtonOpensDetectedMediaAppsOnConnectedComputer() {
        val spotify = MediaApp("spotify", "Spotify", "app")
        val launched = mutableListOf<AppLaunchSelection>()
        compose.setContent {
            BedsideTheme {
                RemoteContent(
                    AppState(
                        selectedId = "desk",
                        status = ConnectionStatus.CONNECTED,
                        catalog =
                            AgentCatalog(
                                apps =
                                    listOf(
                                        MediaApp("youtube", "YouTube", "browser"),
                                        spotify,
                                    )
                            ),
                    ),
                    RemoteActions(
                        launchApp = {
                            launched += it
                            true
                        }
                    ),
                )
            }
        }
        compose.onNodeWithContentDescription("Open media apps").performClick()
        compose.onNodeWithText("Open on your PC").assertExists()
        compose.onNodeWithText("Spotify").performClick()
        compose.runOnIdle {
            assertEquals(listOf(AppLaunchSelection("desk", spotify)), launched)
        }
    }

    @Test
    fun rejectedCatalogueChoiceStaysOpenAndNextTapUsesCurrentKind() {
        val browser = MediaApp("netflix", "Netflix", "browser")
        val app = MediaApp("netflix", "Netflix", "app")
        val rendered =
            mutableStateOf(
                AppState(
                    selectedId = "desk",
                    status = ConnectionStatus.CONNECTED,
                    catalog = AgentCatalog(apps = listOf(browser)),
                )
            )
        val attempts = mutableListOf<AppLaunchSelection>()
        var admit = false
        compose.setContent {
            BedsideTheme {
                RemoteContent(
                    rendered.value,
                    RemoteActions(
                        launchApp = {
                            attempts += it
                            admit
                        }
                    ),
                )
            }
        }
        compose.onNodeWithContentDescription("Open media apps").performClick()
        compose.onNodeWithText("Open on your PC").assertExists()
        compose.onNodeWithText("Browser").assertExists()
        compose.onNodeWithText("Netflix").performClick()
        compose.onNodeWithText("Open on your PC").assertExists()
        compose.runOnIdle {
            assertEquals(listOf(AppLaunchSelection("desk", browser)), attempts)
            rendered.value = rendered.value.copy(catalog = AgentCatalog(apps = listOf(app)))
            admit = true
        }
        compose.onNodeWithText("App").assertExists()
        compose.onNodeWithText("Netflix").performClick()
        compose.onNodeWithText("Open on your PC").assertDoesNotExist()
        compose.runOnIdle {
            assertEquals(
                listOf(AppLaunchSelection("desk", browser), AppLaunchSelection("desk", app)),
                attempts,
            )
        }
    }

    @Test
    fun netflixHasOneCombinedAudioAndSubtitlesControl() {
        var action = ""
        val playback =
            Playback(
                platform = "netflix",
                tabId = 1,
                title = "Series E03 Episode",
                paused = true,
                position = 0.0,
                duration = 0.0,
                ended = false,
                capabilities = listOf("audio", "subtitles"),
            )
        compose.setContent {
            BedsideTheme {
                PlaybackPanel(
                    AppState(
                        status = ConnectionStatus.CONNECTED,
                        remote = RemoteState(extensionConnected = true, playback = playback),
                        browserControl =
                            BrowserControlState(
                                binding = BrowserBinding("test", "session", null),
                                playback = playback,
                            ),
                    ),
                    RemoteActions(browser = { _, command, _ -> action = command }),
                )
            }
        }
        compose.onNodeWithText("Audio & subtitles").assertHasClickAction().performClick()
        assertEquals("audio", action)
        compose.onNodeWithText("Audio").assertDoesNotExist()
        compose.onNodeWithText("Subtitles").assertDoesNotExist()
    }

    @Test
    fun episodePriorityMovesOnlyAvailableControlsAndRetainsCapturedBinding() {
        val first = BrowserBinding("first", "session:1", "route:first")
        val playback =
            Playback(
                platform = "netflix",
                tabId = 1,
                title = "Episode",
                paused = true,
                position = 10.0,
                duration = 60.0,
                ended = false,
                capabilities = listOf("playPause", "seek", "skipIntro", "audio", "subtitles"),
            )
        val priority = mutableStateOf(false)
        val state =
            mutableStateOf(
                AppState(
                    status = ConnectionStatus.CONNECTED,
                    remote = RemoteState(extensionConnected = true, playback = playback),
                    browserControl = BrowserControlState(true, first, playback),
                )
            )
        val calls = mutableListOf<Triple<BrowserBinding?, String, Double?>>()
        compose.setContent {
            BedsideTheme {
                PlaybackPanel(
                    state.value,
                    RemoteActions(
                        browser = { binding, command, position ->
                            calls += Triple(binding, command, position)
                        }
                    ),
                    prioritizeEpisodeActions = priority.value,
                )
            }
        }
        val play = compose.onNodeWithContentDescription("Play browser")
        val skip = compose.onNodeWithText("Skip intro")
        assertEquals(
            true,
            play.fetchSemanticsNode().positionInRoot.y < skip.fetchSemanticsNode().positionInRoot.y,
        )
        compose.runOnIdle { priority.value = true }
        assertEquals(
            true,
            skip.fetchSemanticsNode().positionInRoot.y < play.fetchSemanticsNode().positionInRoot.y,
        )
        compose.onNodeWithText("Skip recap").assertDoesNotExist()
        compose.onNodeWithText("Next episode").assertDoesNotExist()
        compose.onNodeWithText("Audio & subtitles").performScrollTo().performClick()
        compose.runOnIdle {
            assertEquals(listOf(Triple(first, "audio", null)), calls)
            priority.value = false
        }
        compose.onNodeWithText("Audio & subtitles").performScrollTo().assertIsDisplayed()
        compose.runOnIdle {
            assertEquals(1, calls.size)
            state.value = state.value.copy(browserControl = BrowserControlState(guarded = true))
        }
        compose.onNodeWithText("Audio & subtitles").assertDoesNotExist()
        compose.onNodeWithText("Browser controls unavailable.", substring = true).assertExists()
    }

    @Test
    fun episodePriorityPreferenceDefaultsOffAndSurvivesAStoreReload() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val prefs = context.getSharedPreferences("bedside-presentation-v1", 0)
        val old = prefs.all["prioritizeEpisodeActions"] as? Boolean
        val instance = androidx.compose.runtime.mutableIntStateOf(0)
        prefs.edit().remove("prioritizeEpisodeActions").commit()
        try {
            compose.setContent {
                androidx.compose.runtime.key(instance.intValue) {
                    BedsideTheme { RemoteContent(AppState(), RemoteActions()) }
                }
            }
            compose.onNodeWithContentDescription("More controls").performClick()
            compose.onNodeWithText("Settings").performClick()
            compose
                .onNodeWithContentDescription("Show episode actions first")
                .performScrollTo()
                .assertIsOff()
                .performClick()
                .assertIsOn()
            compose.runOnIdle {
                check(prefs.edit().commit())
                assertEquals(true, prefs.getBoolean("prioritizeEpisodeActions", false))
                instance.intValue++
            }
            compose.onNodeWithContentDescription("More controls").performClick()
            compose.onNodeWithText("Settings").performClick()
            compose
                .onNodeWithContentDescription("Show episode actions first")
                .performScrollTo()
                .assertIsOn()
        } finally {
            val edit = prefs.edit()
            if (old == null) edit.remove("prioritizeEpisodeActions")
            else edit.putBoolean("prioritizeEpisodeActions", old)
            edit.commit()
        }
    }

    @Test
    fun dpadExposesNamedTouchTargetsAndSendsCorrectKey() {
        var key = ""
        compose.setContent { BedsideTheme { DPad(true) { key = it } } }
        compose
            .onNodeWithContentDescription("Move up")
            .assertIsEnabled()
            .assertHasClickAction()
            .performClick()
        assertEquals("up", key)
        compose.onNodeWithContentDescription("OK / Enter").performClick()
        assertEquals("enter", key)
    }

    @Test
    fun browserDpadSelectsElementsAndWindowsModeRetainsUniversalKeys() {
        val navigation = mutableListOf<Pair<BrowserBinding?, String>>()
        val keys = mutableListOf<String>()
        val activityFocus = CopyOnWriteArrayList<Boolean>()
        val browserVisibility = CopyOnWriteArrayList<Boolean>()
        val ticket = BrowserBinding("fixture", "browser:1", "opaque-route")
        val playback =
            Playback(
                "netflix",
                1,
                title = "Episode",
                paused = true,
                position = 1.0,
                duration = 10.0,
                ended = false,
                capabilities = listOf("playPause"),
            )
        val state =
            AppState(
                status = ConnectionStatus.CONNECTED,
                remote =
                    RemoteState(
                        extensionConnected = true,
                        activeSessionId = "browser:1",
                        sessions = listOf(BrowserSession("browser:1", 1, "netflix", "Episode")),
                        playback = playback,
                    ),
                browserControl = BrowserControlState(true, ticket, playback),
            )
        val actions =
            RemoteActions(
                browserVisible = { browserVisibility += it },
                key = { keys += it },
                navigate = { captured, value -> navigation += captured to value },
            )
        compose.setContent {
            ObserveActivityFocus(activityFocus)
            BedsideTheme { RemoteContent(state, actions) }
        }
        awaitActivityFocus(activityFocus, true, "Initial remote")
        compose.onNodeWithContentDescription("Open media apps").assertIsEnabled().performClick()
        compose.onNodeWithText("Open on your PC").assertIsDisplayed()
        awaitActivityFocus(activityFocus, false, "App-selector dialog")
        compose.onNodeWithText("Browser playback").assertIsEnabled().performClick()
        awaitActivityFocus(activityFocus, true, "Return from app selector")
        compose.onNodeWithText("Open on your PC").assertDoesNotExist()
        awaitBrowserRequest(browserVisibility, true, "Explicit playback")
        compose.onNodeWithText("Navigate").performScrollTo().assertIsEnabled().performClick()
        compose.onNodeWithText("Browser & Windows navigation").assertIsDisplayed()
        awaitActivityFocus(activityFocus, false, "Navigation dialog")
        val right = awaitEnabledDpad("Move right")
        awaitBrowserRequest(browserVisibility, true, "Focused browser-navigation dialog")
        compose.runOnIdle {
            assertEquals(emptyList<Pair<BrowserBinding?, String>>(), navigation)
            assertEquals(emptyList<String>(), keys)
        }
        right.performClick()
        compose.runOnIdle {
            assertEquals(listOf(ticket to "right"), navigation)
            assertEquals(emptyList<String>(), keys)
        }
        compose.onNodeWithText("Windows").performScrollTo().assertIsEnabled().performClick()
        awaitBrowserRequest(browserVisibility, false, "Windows navigation")
        awaitEnabledDpad("Move down").performClick()
        compose.runOnIdle { assertEquals(listOf("down"), keys) }
        awaitEnabledDpad("OK / Enter").performClick()
        compose.runOnIdle {
            assertEquals(listOf("down", "enter"), keys)
            assertEquals(listOf(ticket to "right"), navigation)
        }
        compose.onNodeWithContentDescription("Seek backward").assertDoesNotExist()
        compose.onNodeWithContentDescription("Seek forward").assertDoesNotExist()
    }

    @Test
    fun explicitPlaybackSurfaceOnlySendsCapturedCapabilitiesAndNeverFollowsSpotifyHint() {
        val pc = PairedComputer("desk", "Desk", "192.168.1.2", 8765, "", "")
        val ticket = BrowserBinding("first", "browser:1", "opaque-first")
        val playback =
            Playback(
                "netflix",
                1,
                title = "Episode",
                paused = true,
                position = 10.0,
                duration = 60.0,
                ended = false,
                capabilities = listOf("playPause", "seek", "skipIntro"),
            )
        val state =
            mutableStateOf(
                AppState(
                    computers = listOf(pc),
                    selectedId = pc.deviceId,
                    status = ConnectionStatus.CONNECTED,
                    remote =
                        RemoteState(
                            extensionConnected = true,
                            activeSessionId = "browser:1",
                            sessions = listOf(BrowserSession("browser:1", 1, "netflix", "Episode")),
                            playback = playback,
                        ),
                    browserControl = BrowserControlState(true, ticket, playback),
                    foregroundHint = ForegroundHint(pc.deviceId, DeskFocus.SPOTIFY),
                )
            )
        val commands = mutableListOf<Triple<BrowserBinding?, String, Double?>>()
        val browserVisibility = CopyOnWriteArrayList<Boolean>()
        val activityFocus = CopyOnWriteArrayList<Boolean>()
        val media = mutableListOf<String>()
        val actions =
            RemoteActions(
                browserVisible = { browserVisibility += it },
                browser = { route, command, position ->
                    commands += Triple(route, command, position)
                },
                media = { media += it },
            )
        compose.setContent {
            ObserveActivityFocus(activityFocus)
            BedsideTheme { RemoteContent(state.value, actions) }
        }
        awaitActivityFocus(activityFocus, true, "Initial remote")
        compose
            .onNodeWithContentDescription("Computer trackpad", substring = true)
            .assertIsDisplayed()
        compose.onNodeWithContentDescription("Play browser").assertDoesNotExist()
        compose.runOnIdle {
            assertEquals(emptyList<Triple<BrowserBinding?, String, Double?>>(), commands)
        }
        compose.onNodeWithContentDescription("Open media apps").assertIsEnabled().performClick()
        compose.onNodeWithText("Open on your PC").assertIsDisplayed()
        awaitActivityFocus(activityFocus, false, "App-selector dialog")
        compose.onNodeWithText("Browser playback").assertIsEnabled().performClick()
        awaitActivityFocus(activityFocus, true, "Return from app selector")
        compose.onNodeWithText("Open on your PC").assertDoesNotExist()
        awaitBrowserRequest(browserVisibility, true, "Explicit playback")
        compose.runOnIdle {
            assertEquals(emptyList<Triple<BrowserBinding?, String, Double?>>(), commands)
            assertEquals(emptyList<String>(), media)
        }
        compose
            .onNodeWithContentDescription("Browser forward 10 seconds")
            .assertIsEnabled()
            .performClick()
        compose.runOnIdle {
            assertEquals(Triple(ticket, "seek", 20.0), commands.single())
            assertEquals(true, browserVisibility.last())
            assertEquals(emptyList<String>(), media)
            val withoutSeek = playback.copy(capabilities = listOf("playPause"))
            state.value =
                state.value.copy(browserControl = BrowserControlState(true, ticket, withoutSeek))
        }
        compose.onNodeWithContentDescription("Playback position").assertDoesNotExist()
        compose.onNodeWithContentDescription("Browser forward 10 seconds").assertDoesNotExist()
        compose.onNodeWithContentDescription("Play browser").assertExists()
        // Opening an unrelated app selector revokes the explicit browser surface;
        // closing it re-requests that surface without transmitting a command.
        compose.onNodeWithContentDescription("Open media apps").assertIsEnabled().performClick()
        compose.onNodeWithText("Open on your PC").assertIsDisplayed()
        awaitActivityFocus(activityFocus, false, "Reopened app selector")
        awaitBrowserRequest(browserVisibility, false, "App selector owns focus")
        compose.runOnIdle { assertEquals(false, browserVisibility.last()) }
        compose.onNodeWithText("Close").assertIsEnabled().performClick()
        // Compose idle does not guarantee an actual WindowManager focus handoff.
        awaitActivityFocus(activityFocus, true, "Return from reopened app selector")
        compose.onNodeWithText("Open on your PC").assertDoesNotExist()
        awaitBrowserRequest(browserVisibility, true, "Restored explicit playback")
        compose.runOnIdle {
            assertEquals(true, browserVisibility.last())
            assertEquals(1, commands.size)
            state.value = state.value.copy(browserControl = BrowserControlState(guarded = true))
        }
        compose.onNodeWithContentDescription("Play browser").assertDoesNotExist()
        compose.onNodeWithContentDescription("Browser forward 10 seconds").assertDoesNotExist()
        compose.onNodeWithText("Browser controls unavailable.", substring = true).assertExists()
        compose.onNodeWithContentDescription("Computer mouse").performClick()
        compose
            .onNodeWithContentDescription("Computer trackpad", substring = true)
            .assertIsDisplayed()
        compose.runOnIdle {
            assertEquals(false, browserVisibility.last())
            assertEquals(1, commands.size)
        }
    }

    @Test
    fun disconnectedDpadCannotSendInput() {
        compose.setContent { BedsideTheme { DPad(false) {} } }
        compose.onNodeWithContentDescription("Move down").assertIsNotEnabled()
    }
}
