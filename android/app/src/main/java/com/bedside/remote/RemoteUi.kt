package com.bedside.remote

import android.content.Intent
import android.net.Uri
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.*
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

data class RemoteActions(
    val focusVisible: (Boolean) -> Unit = {},
    val browserVisible: (Boolean) -> Unit = {},
    val spotifySurface: (Boolean, Boolean) -> Unit = { _, _ -> },
    val spotify: (SpotifyBinding?, String, Double?) -> Unit = { _, _, _ -> },
    val key: (String) -> Unit = {},
    val stroke: (String, List<String>) -> Unit = { _, _ -> },
    val navigate: (BrowserBinding?, String) -> Unit = { _, _ -> },
    val desktopNavigate: (String) -> Unit = key,
    val launchApp: (String) -> Unit = {},
    val drag: (String, Float, Float) -> Unit = { _, _, _ -> },
    val media: (String) -> Unit = {},
    val browser: (BrowserBinding?, String, Double?) -> Unit = { _, _, _ -> },
    val session: (String) -> Unit = {},
    val textForComputer: (String, String) -> String? = { _, _ -> null },
    val pointer: (Float, Float) -> Unit = { _, _ -> },
    val click: (Boolean) -> Unit = {},
    val scroll: (Int) -> Unit = {},
    val enqueue: (String, String) -> Unit = { _, _ -> },
    val queue: (String) -> Unit = {},
    val remove: (String) -> Unit = {},
    val move: (String, Int) -> Unit = { _, _ -> },
    val select: (PairedComputer) -> Unit = {},
    val checkComputers: () -> Unit = {},
    val forget: (PairedComputer) -> Unit = {},
    val updateEndpoint: (PairedComputer, String, String) -> Unit = { _, _, _ -> },
    val pair: (String, String, String, String, Boolean) -> Unit = { _, _, _, _, _ -> },
    val cancelPairing: () -> Unit = {},
    val haptics: (Boolean) -> Unit = {},
    val invertVerticalScroll: (Boolean) -> Unit = {},
    val reducedMotion: (Boolean) -> Unit = {},
    val lightTheme: (Boolean) -> Unit = {},
    val sensitivity: (Float) -> Unit = {},
    val dismissShare: () -> Unit = {},
)

@Composable
fun BedsideApp(state: AppState, model: RemoteViewModel) {
    val device = state.selectedId
    val actions =
        remember(model, device) {
            val currentComputer = {
                device != null &&
                    model.state.value.connected &&
                    model.state.value.selectedId == device
            }
            RemoteActions(
                focusVisible = model::setFocusVisible,
                browserVisible = model::setBrowserVisible,
                spotifySurface = model::setSpotifySurface,
                spotify = { binding, command, position ->
                    if (currentComputer()) model.spotify(binding, command, position)
                },
                key = { key -> if (currentComputer()) model.key(key) },
                stroke = { key, mods -> if (currentComputer()) model.stroke(key, mods) },
                navigate = { binding, key -> if (currentComputer()) model.navigate(binding, key) },
                desktopNavigate = { key -> if (currentComputer()) model.desktopNavigate(key) },
                launchApp = { app -> if (currentComputer()) model.launchApp(app) },
                drag = { phase, dx, dy -> model.drag(device, phase, dx, dy) },
                media = { command -> if (currentComputer()) model.media(command) },
                browser = { binding, command, position ->
                    if (currentComputer()) model.browser(binding, command, position)
                },
                session = { id -> if (currentComputer()) model.session(id) },
                textForComputer = model::textForComputer,
                pointer = { dx, dy -> model.pointer(device, dx, dy) },
                click = { right -> model.click(device, right) },
                scroll = { delta -> model.scroll(device, delta) },
                enqueue = model::enqueue,
                queue = model::queue,
                remove = model::remove,
                move = model::move,
                select = model::select,
                checkComputers = model::checkComputers,
                forget = {
                    model.forget(it)
                    Unit
                },
                updateEndpoint = model::updateEndpoint,
                pair = model::pair,
                cancelPairing = model::cancelPairing,
                haptics = model::haptics,
                invertVerticalScroll = model::invertVerticalScroll,
                reducedMotion = model::reducedMotion,
                lightTheme = model::lightTheme,
                sensitivity = model::sensitivity,
                dismissShare = model::dismissShare,
            )
        }
    BedsideTheme(state.lightTheme) {
        CompositionLocalProvider(
            LocalReducedMotion provides state.reducedMotion,
            LocalHapticsEnabled provides state.haptics,
        ) {
            val snackbar = remember { SnackbarHostState() }
            LaunchedEffect(state.error) {
                state.error?.let {
                    snackbar.showSnackbar(
                        it,
                        withDismissAction = true,
                        duration = SnackbarDuration.Long,
                    )
                    model.dismissError()
                }
            }
            LaunchedEffect(state.notice) {
                state.notice?.let {
                    snackbar.showSnackbar(it, withDismissAction = true)
                    model.dismissNotice()
                }
            }
            RemoteContent(state, actions, snackbar)
        }
    }
}

private enum class Screen(val label: String, val icon: ImageVector) {
    REMOTE("Remote", Icons.Rounded.SettingsRemote),
    QUEUE("Queue", Icons.AutoMirrored.Rounded.QueueMusic),
    DEVICES("Devices", Icons.Rounded.DesktopWindows),
}

@Composable
fun RemoteContent(
    state: AppState,
    actions: RemoteActions,
    snackbar: SnackbarHostState = remember { SnackbarHostState() },
) {
    var screen by rememberSaveable { mutableStateOf(Screen.REMOTE) }
    var keyboard by rememberSaveable { mutableStateOf(false) }
    var settings by rememberSaveable { mutableStateOf(false) }
    val presentationPrefs = LocalContext.current.getSharedPreferences("bedside-presentation-v1", 0)
    var ambientEnabled by
        remember(presentationPrefs) {
            mutableStateOf(presentationPrefs.getBoolean("ambientAnimation", true))
        }
    val systemMotion = rememberSystemMotion()
    var resumed by remember { mutableStateOf(false) }
    var browserSurfaceRequested by remember { mutableStateOf(false) }
    androidx.lifecycle.compose.LifecycleResumeEffect(Unit) {
        resumed = true
        onPauseOrDispose { resumed = false }
    }
    val updatesScope = rememberCoroutineScope()
    var release by remember { mutableStateOf<AndroidUpdates.Release?>(null) }
    var checkingUpdate by remember { mutableStateOf(false) }
    var updateStatus by remember { mutableStateOf<String?>(null) }
    suspend fun checkUpdate(explicit: Boolean) {
        if (checkingUpdate) return
        checkingUpdate = true
        updateStatus = null
        try {
            release = AndroidUpdates.check()
            if (explicit && release == null)
                updateStatus = "This phone has the latest Android version."
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            if (explicit) updateStatus = "Could not check the official releases. Try again later."
        } finally {
            checkingUpdate = false
        }
    }
    LaunchedEffect(Unit) { if (!BuildConfig.DEBUG) checkUpdate(false) }
    val guidePrefs = LocalContext.current.getSharedPreferences("bedside-guide", 0)
    var guideSeen by
        remember(guidePrefs) { mutableStateOf(guidePrefs.getBoolean("seen-v1", false)) }
    var guide by rememberSaveable { mutableStateOf(false) }
    var returnToSettings by rememberSaveable { mutableStateOf(false) }
    var shareVisible by remember(state.sharedUrl) { mutableStateOf(state.sharedUrl != null) }
    val chooseComputer =
        state.computers.size > 1 &&
            ((state.reachableIds != null && state.selectedId == null) ||
                state.status == ConnectionStatus.RECONNECTING ||
                state.status == ConnectionStatus.REVOKED)
    val showFocus =
        screen == Screen.REMOTE &&
            !keyboard &&
            !settings &&
            !guide &&
            !shareVisible &&
            androidx.compose.ui.platform.LocalWindowInfo.current.isWindowFocused
    androidx.lifecycle.compose.LifecycleResumeEffect(actions.focusVisible, showFocus) {
        actions.focusVisible(showFocus)
        onPauseOrDispose { actions.focusVisible(false) }
    }
    val showBrowser =
        browserSurfaceRequested &&
            screen == Screen.REMOTE &&
            !keyboard &&
            !settings &&
            !guide &&
            !shareVisible
    androidx.lifecycle.compose.LifecycleResumeEffect(actions.browserVisible, showBrowser) {
        actions.browserVisible(showBrowser)
        onPauseOrDispose { actions.browserVisible(false) }
    }
    LaunchedEffect(chooseComputer) {
        if (chooseComputer && screen == Screen.REMOTE) screen = Screen.DEVICES
    }
    val reduceOptionalMotion =
        state.reducedMotion ||
            LocalReducedMotion.current ||
            !systemMotion.animations ||
            systemMotion.powerSaving
    CompositionLocalProvider(LocalReducedMotion provides reduceOptionalMotion) {
        Scaffold(
            containerColor = MaterialTheme.colorScheme.background,
            snackbarHost = { SnackbarHost(snackbar) },
            topBar = {
                if (screen != Screen.REMOTE) {
                    Row(
                        Modifier.statusBarsPadding().fillMaxWidth().padding(horizontal = 16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            screen.label,
                            modifier = Modifier.weight(1f),
                            style = MaterialTheme.typography.titleMedium,
                        )
                        IconButton(onClick = { settings = true }) {
                            Icon(Icons.Rounded.Tune, "Settings")
                        }
                    }
                }
            },
            bottomBar = {
                if (screen != Screen.REMOTE) {
                    Surface(
                        modifier =
                            Modifier.navigationBarsPadding()
                                .padding(horizontal = 12.dp, vertical = 6.dp),
                        shape = RoundedCornerShape(20.dp),
                        color = MaterialTheme.colorScheme.surface,
                        border =
                            BorderStroke(1.dp, MaterialTheme.colorScheme.outline.copy(alpha = .4f)),
                    ) {
                        Row(
                            Modifier.fillMaxWidth().padding(4.dp),
                            horizontalArrangement = Arrangement.SpaceEvenly,
                        ) {
                            Screen.entries.forEach { item ->
                                DockAction(
                                    item.icon,
                                    item.label,
                                    item.label,
                                    screen == item,
                                    true,
                                ) {
                                    screen = item
                                }
                            }
                        }
                    }
                }
            },
        ) { padding ->
            Column(Modifier.fillMaxSize().padding(padding)) {
                if (!state.connected) {
                    Surface(
                        onClick = { screen = Screen.DEVICES },
                        color = MaterialTheme.colorScheme.surfaceVariant,
                        modifier =
                            Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 6.dp),
                        shape = RoundedCornerShape(16.dp),
                    ) {
                        Row(
                            Modifier.padding(16.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            if (
                                state.status == ConnectionStatus.CONNECTING ||
                                    state.status == ConnectionStatus.RECONNECTING
                            ) {
                                CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                                Spacer(Modifier.width(12.dp))
                            }
                            Text(
                                if (state.computers.isEmpty()) "Pair your computer to begin"
                                else if (state.checkingComputers) "Checking paired computers…"
                                else if (state.selectedId == null) "Choose a computer"
                                else statusLabel(state.status),
                                style = MaterialTheme.typography.bodyMedium,
                                modifier = Modifier.weight(1f),
                            )
                            Icon(
                                Icons.AutoMirrored.Rounded.ArrowForward,
                                "Open devices",
                                Modifier.size(18.dp),
                            )
                        }
                    }
                }
                if (
                    screen == Screen.REMOTE &&
                        !guideSeen &&
                        state.computers.isEmpty() &&
                        !state.connected
                ) {
                    TextButton(
                        onClick = { guide = true },
                        modifier =
                            Modifier.fillMaxWidth().semantics {
                                contentDescription = "Try the remote"
                            },
                    ) {
                        Text("Try the remote")
                    }
                }
                if (state.sharedUrl != null && !shareVisible)
                    TextButton(
                        onClick = { shareVisible = true },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text("Shared YouTube video · choose action")
                    }
                // Do not retain a second interactive surface during a screen transition.
                when (screen) {
                    Screen.REMOTE ->
                        RemoteScreen(
                            state,
                            actions,
                            onKeyboard = { keyboard = true },
                            onSettings = { settings = true },
                            onQueue = { screen = Screen.QUEUE },
                            onDevices = { screen = Screen.DEVICES },
                            onGuide = { guide = true },
                            showGuide = !guideSeen && state.computers.isEmpty() && !state.connected,
                            onBrowserSurface = { browserSurfaceRequested = it },
                            motion =
                                PresentationMotion(
                                    visible = resumed && showFocus,
                                    connected = state.connected,
                                    ambientEnabled = ambientEnabled,
                                    systemAnimations = systemMotion.animations,
                                    powerSaving = systemMotion.powerSaving,
                                    reducedMotion =
                                        state.reducedMotion || LocalReducedMotion.current,
                                    modalOrTyping = false,
                                    interacting = false,
                                ),
                        )
                    Screen.QUEUE -> QueueScreen(state, actions)
                    Screen.DEVICES -> DevicesScreen(state, actions)
                }
            }
        }
        if (keyboard) KeyboardDialog(state, actions, onDismiss = { keyboard = false })
        if (settings)
            SettingsDialog(
                state,
                actions,
                release,
                checkingUpdate,
                updateStatus,
                ambientEnabled = ambientEnabled,
                onAmbientEnabled = {
                    ambientEnabled = it
                    presentationPrefs.edit().putBoolean("ambientAnimation", it).apply()
                },
                checkUpdate = { updatesScope.launch { checkUpdate(true) } },
                onPractice = {
                    settings = false
                    returnToSettings = true
                    guide = true
                },
                onDismiss = { settings = false },
            )
        if (guide) {
            PracticeGuide {
                guidePrefs.edit().putBoolean("seen-v1", true).apply()
                guideSeen = true
                guide = false
                settings = returnToSettings
                returnToSettings = false
            }
        }
        if (state.sharedUrl != null && shareVisible && !guide) {
            VideoDialog(
                state.sharedUrl,
                state.connected,
                actions.enqueue,
                pending = state.videoPending,
                accepted = state.videoAccepted,
                acceptedUrl = state.videoAcceptedUrl,
                error = state.error,
                onDismiss = { actions.dismissShare() },
                onDevices = {
                    shareVisible = false
                    screen = Screen.DEVICES
                },
            )
        }
    }
}

private fun statusLabel(status: ConnectionStatus) =
    when (status) {
        ConnectionStatus.CONNECTED -> "Connected securely"
        ConnectionStatus.CONNECTING -> "Connecting securely…"
        ConnectionStatus.RECONNECTING -> "Reconnecting… Keep your computer awake"
        ConnectionStatus.REVOKED -> "Authorization revoked · pair again"
        ConnectionStatus.DISCONNECTED -> "Disconnected · choose a computer"
    }

@Composable
private fun DockAction(
    icon: ImageVector,
    label: String,
    description: String,
    selected: Boolean = false,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    pressedChanged: (Boolean) -> Unit = {},
    onClick: () -> Unit,
) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    LaunchedEffect(pressed) { pressedChanged(pressed) }
    DisposableEffect(Unit) { onDispose { pressedChanged(false) } }
    TextButton(
        onClick = onClick,
        enabled = enabled,
        interactionSource = source,
        modifier =
            modifier.heightIn(min = 48.dp).widthIn(min = 48.dp).semantics {
                contentDescription = description
                this.selected = selected
            },
        colors =
            ButtonDefaults.textButtonColors(
                containerColor =
                    if (selected) MaterialTheme.colorScheme.surfaceVariant else Color.Transparent,
                contentColor =
                    if (selected) MaterialTheme.colorScheme.primary
                    else MaterialTheme.colorScheme.onSurface,
            ),
        shape = RoundedCornerShape(13.dp),
        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 3.dp),
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(icon, null, Modifier.size(22.dp))
            Text(
                label,
                style = MaterialTheme.typography.labelMedium,
                maxLines = if (LocalDensity.current.fontScale >= 1.5f) 2 else 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun WindowsVolume(
    state: AppState,
    actions: RemoteActions,
    onPress: (String, Boolean) -> Unit = { _, _ -> },
) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            "Windows volume",
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.weight(1f),
        )
        Control(
            Icons.AutoMirrored.Rounded.VolumeDown,
            "Lower Windows volume",
            state.connected,
            pressedChanged = { onPress("volumeDown", it) },
        ) {
            actions.media("volumeDown")
        }
        Control(
            Icons.AutoMirrored.Rounded.VolumeOff,
            "Mute or unmute Windows",
            state.connected,
            pressedChanged = { onPress("volumeMute", it) },
        ) {
            actions.media("mute")
        }
        Control(
            Icons.AutoMirrored.Rounded.VolumeUp,
            "Raise Windows volume",
            state.connected,
            pressedChanged = { onPress("volumeUp", it) },
        ) {
            actions.media("volumeUp")
        }
    }
}

@Composable
private fun RemoteScreen(
    state: AppState,
    actions: RemoteActions,
    onKeyboard: () -> Unit,
    onSettings: () -> Unit,
    onQueue: () -> Unit,
    onDevices: () -> Unit,
    onGuide: () -> Unit,
    showGuide: Boolean,
    onBrowserSurface: (Boolean) -> Unit,
    motion: PresentationMotion,
) {
    val device = state.selectedId
    val windowInfo = androidx.compose.ui.platform.LocalWindowInfo.current
    var secondary by remember(device, state.connected) { mutableStateOf(false) }
    var secondaryBrowser by remember(device, state.connected) { mutableStateOf(false) }
    var secondaryFocused by remember(device, state.connected) { mutableStateOf(false) }
    var appsVisible by remember(device, state.connected) { mutableStateOf(false) }
    var moreVisible by remember(device, state.connected) { mutableStateOf(false) }
    var surface by
        remember(device, state.connected) { mutableStateOf(ContextRemoteSurface.UNIVERSAL) }
    var followsSpotify by remember(device, state.connected) { mutableStateOf(true) }
    val playbackVisible = surface == ContextRemoteSurface.BROWSER
    val spotifyVisible = surface == ContextRemoteSurface.SPOTIFY
    val spotifyAvailable = "targetedSpotifyV1" in state.catalog.controls
    var editing by remember(device, state.connected) { mutableStateOf(false) }
    var draft by remember(device) { mutableStateOf(PlateDraft()) }
    val interactions =
        remember(device, state.connected, surface) { mutableStateMapOf<String, Boolean>() }
    val interacting = interactions.values.any { it }
    val contentHeld = interactions["pad"] == true || interactions["playback"] == true
    fun contentStillHeld() = interactions["pad"] == true || interactions["playback"] == true
    val browserAvailable = state.remote.playback != null || state.remote.sessions.isNotEmpty()
    val presentation =
        motion.copy(
            modalOrTyping = editing || secondary || appsVisible || moreVisible,
            interacting = interacting,
        )
    LaunchedEffect(state.acceptedTextId) { draft = draft.accepted(state.acceptedTextId) }
    val requestsBrowser =
        BrowserSurfacePresentation(
                playback = playbackVisible,
                editing = editing,
                apps = appsVisible,
                options = moreVisible,
                secondary = secondary,
                scopedBrowser = secondaryBrowser,
                remoteFocused = windowInfo.isWindowFocused,
                scopedDialogFocused = secondaryFocused,
            )
            .requestsBrowser
    LaunchedEffect(requestsBrowser) { onBrowserSurface(requestsBrowser) }
    DisposableEffect(Unit) { onDispose { onBrowserSurface(false) } }
    val spotifyObserve =
        motion.visible && windowInfo.isWindowFocused && !secondary && !appsVisible && !moreVisible
    val spotifyActionable = spotifyObserve && spotifyVisible && !editing
    val verifiedSpotify =
        state.spotifyControl.binding?.deviceId == device &&
            device != null &&
            state.spotifyControl.playback != null
    val contextBlocked = !spotifyObserve || editing || interacting
    LaunchedEffect(spotifyObserve, spotifyActionable) {
        actions.spotifySurface(spotifyObserve, spotifyActionable)
    }
    DisposableEffect(Unit) { onDispose { actions.spotifySurface(false, false) } }
    LaunchedEffect(state.connected, followsSpotify, verifiedSpotify, contextBlocked) {
        surface =
            spotifyFollowSurface(
                surface,
                followsSpotify,
                verifiedSpotify,
                contextBlocked,
                state.connected,
            )
    }
    val latestSpotifyActionable by rememberUpdatedState(spotifyActionable)
    val remoteInputEnabled = motion.visible && !secondary && !appsVisible && !moreVisible
    val latestRemoteInputEnabled by rememberUpdatedState(remoteInputEnabled)
    BoxWithConstraints(Modifier.fillMaxSize().imePadding().padding(horizontal = 12.dp)) {
        val compactHeight = maxHeight < 420.dp || LocalDensity.current.fontScale >= 1.5f
        val playbackHeroHeight = (maxHeight * .35f).coerceIn(144.dp, 305.dp)
        val canCompose = editing && state.connected && device != null
        val sideBySide = canCompose && maxHeight < 210.dp && maxWidth > 420.dp
        val sideComposerWidth = (maxWidth * .42f).coerceIn(170.dp, 300.dp)
        val composer: @Composable () -> Unit = {
            if (canCompose && device != null) {
                ContactComposer(
                    draft,
                    state.selected?.name,
                    state.textPending,
                    { draft = draft.edit(it) },
                ) {
                    if (draft.valid && !state.textPending) {
                        draft = draft.submitted(actions.textForComputer(device, draft.text))
                    }
                }
            }
        }
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Box(Modifier.fillMaxWidth().weight(1f)) {
                if (spotifyVisible && !editing) {
                    SpotifyPanel(
                        state,
                        actions.copy(
                            spotify = { ticket, command, position ->
                                if (latestSpotifyActionable && windowInfo.isWindowFocused)
                                    actions.spotify(ticket, command, position)
                            }
                        ),
                        modifier = Modifier.fillMaxSize(),
                        heroHeight = playbackHeroHeight,
                        motion = presentation,
                        onInteraction = { interactions["playback"] = it },
                    )
                } else if (playbackVisible && !editing) {
                    PlaybackPanel(
                        state,
                        actions.copy(
                            browser = { ticket, command, position ->
                                if (
                                    latestRemoteInputEnabled &&
                                        windowInfo.isWindowFocused &&
                                        playbackVisible &&
                                        !editing &&
                                        !appsVisible &&
                                        !secondary &&
                                        !moreVisible
                                )
                                    actions.browser(ticket, command, position)
                            }
                        ),
                        modifier = Modifier.fillMaxSize(),
                        heroHeight = playbackHeroHeight,
                        motion = presentation,
                        onInteraction = { interactions["playback"] = it },
                        onNavigation = {
                            if (!contentStillHeld()) {
                                secondaryBrowser = true
                                secondaryFocused = false
                                secondary = true
                            }
                        },
                    )
                } else if (sideBySide) {
                    Row(
                        Modifier.fillMaxSize(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Trackpad(
                            state,
                            actions,
                            Modifier.weight(1f).fillMaxHeight(),
                            ambient = presentation.ambient,
                            inputEnabled = remoteInputEnabled,
                            onInteraction = { interactions["pad"] = it },
                        )
                        Box(Modifier.width(sideComposerWidth)) { composer() }
                    }
                } else {
                    Column(
                        Modifier.fillMaxSize(),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Trackpad(
                            state,
                            actions,
                            Modifier.fillMaxWidth().weight(1f),
                            ambient = presentation.ambient,
                            inputEnabled = remoteInputEnabled,
                            onInteraction = { interactions["pad"] = it },
                        )
                        if (!editing) {
                            Row(
                                Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                ContextAction(
                                    "Left click",
                                    state.connected && remoteInputEnabled,
                                    Modifier.weight(1f),
                                    onPress = { interactions["left"] = it },
                                ) {
                                    actions.click(false)
                                }
                                ContextAction(
                                    "Right click",
                                    state.connected && remoteInputEnabled,
                                    Modifier.weight(1f),
                                    onPress = { interactions["right"] = it },
                                ) {
                                    actions.click(true)
                                }
                            }
                        }
                    }
                }
            }
            if (canCompose && !sideBySide) composer()
            if (!editing && !compactHeight)
                WindowsVolume(state, actions) { name, held -> interactions[name] = held }
            Surface(
                shape = RoundedCornerShape(22.dp),
                color = MaterialTheme.colorScheme.surface,
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline.copy(alpha = .55f)),
                modifier = Modifier.fillMaxWidth().padding(bottom = 4.dp),
            ) {
                Column(Modifier.padding(5.dp)) {
                    if (!editing && !compactHeight) {
                        Row(
                            Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            TextButton(
                                onClick = { if (!contentStillHeld()) onDevices() },
                                enabled = !contentHeld,
                                modifier = Modifier.weight(1f),
                                contentPadding = PaddingValues(horizontal = 5.dp),
                            ) {
                                Icon(Icons.Rounded.DesktopWindows, null, Modifier.size(18.dp))
                                Spacer(Modifier.width(6.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(
                                        state.selected?.name ?: "Choose computer",
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    if (
                                        !playbackVisible &&
                                            !spotifyVisible &&
                                            motion.visible &&
                                            state.connected &&
                                            state.foregroundApp == DeskFocus.SPOTIFY
                                    )
                                        Text(
                                            "Spotify in focus",
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            style = MaterialTheme.typography.labelSmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                }
                            }
                            if (browserAvailable || playbackVisible) {
                                TextButton(
                                    onClick = {
                                        if (!contentStillHeld()) {
                                            surface = ContextRemoteSurface.BROWSER
                                            followsSpotify = false
                                        }
                                    },
                                    enabled = state.connected && !contentHeld,
                                    modifier =
                                        Modifier.semantics {
                                            contentDescription = "Browser playback"
                                        },
                                    contentPadding = PaddingValues(horizontal = 5.dp),
                                ) {
                                    Icon(Icons.Rounded.PlayCircle, null, Modifier.size(18.dp))
                                    Spacer(Modifier.width(4.dp))
                                    Text(
                                        if (state.browserControl.binding != null)
                                            state.browserControl.playback
                                                ?.platform
                                                ?.replaceFirstChar { it.uppercase() } ?: "Browser"
                                        else "Browser",
                                        maxLines = 1,
                                    )
                                }
                            }
                            Icon(
                                Icons.Rounded.FiberManualRecord,
                                "Connection: ${statusLabel(state.status)}",
                                tint =
                                    if (state.connected) MaterialTheme.colorScheme.primary
                                    else MaterialTheme.colorScheme.outline,
                                modifier = Modifier.padding(horizontal = 6.dp).size(10.dp),
                            )
                        }
                        HorizontalDivider(
                            color = MaterialTheme.colorScheme.outline.copy(alpha = .35f)
                        )
                    }
                    if (editing) {
                        Row(
                            Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceEvenly,
                        ) {
                            Control(Icons.Rounded.KeyboardHide, "Hide text input", !contentHeld) {
                                if (!contentStillHeld()) editing = false
                            }
                            Control(Icons.Rounded.Keyboard, "Open keyboard", !contentHeld) {
                                if (!contentStillHeld()) {
                                    editing = false
                                    onKeyboard()
                                }
                            }
                        }
                    } else {
                        Row(
                            Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceEvenly,
                        ) {
                            DockAction(
                                Icons.Rounded.Mouse,
                                "Mouse",
                                "Computer mouse",
                                !playbackVisible && !spotifyVisible && !editing,
                                enabled = !contentHeld,
                                modifier = Modifier.weight(1f),
                                pressedChanged = { interactions["mouse"] = it },
                            ) {
                                if (!contentStillHeld()) {
                                    editing = false
                                    surface = ContextRemoteSurface.UNIVERSAL
                                    followsSpotify = false
                                }
                            }
                            DockAction(
                                Icons.Rounded.Apps,
                                "Apps",
                                "Open media apps",
                                playbackVisible || spotifyVisible,
                                state.connected && !contentHeld,
                                modifier = Modifier.weight(1f),
                                pressedChanged = { interactions["apps"] = it },
                            ) {
                                if (!contentStillHeld()) appsVisible = true
                            }
                            DockAction(
                                Icons.Rounded.Keyboard,
                                "Keyboard",
                                if (editing) "Hide text input" else "Type on computer",
                                editing,
                                state.connected && device != null && !contentHeld,
                                modifier = Modifier.weight(1f),
                                pressedChanged = { interactions["keyboard"] = it },
                            ) {
                                if (!contentStillHeld()) {
                                    surface = ContextRemoteSurface.UNIVERSAL
                                    editing = !editing
                                }
                            }
                            Box(Modifier.weight(1f)) {
                                DockAction(
                                    Icons.Rounded.Tune,
                                    "More",
                                    "More controls",
                                    moreVisible,
                                    enabled = !contentHeld,
                                    modifier = Modifier.fillMaxWidth(),
                                    pressedChanged = { interactions["more"] = it },
                                ) {
                                    if (!contentStillHeld()) moreVisible = true
                                }
                                DropdownMenu(
                                    expanded = moreVisible,
                                    onDismissRequest = { moreVisible = false },
                                ) {
                                    if (browserAvailable)
                                        DropdownMenuItem(
                                            text = { Text("Browser playback") },
                                            onClick = {
                                                moreVisible = false
                                                editing = false
                                                surface = ContextRemoteSurface.BROWSER
                                                followsSpotify = false
                                            },
                                            enabled = state.connected,
                                        )
                                    if (spotifyAvailable) {
                                        DropdownMenuItem(
                                            text = { Text("Spotify controls") },
                                            onClick = {
                                                moreVisible = false
                                                editing = false
                                                followsSpotify = false
                                                surface = ContextRemoteSurface.SPOTIFY
                                            },
                                            enabled = state.connected,
                                        )
                                        DropdownMenuItem(
                                            text = {
                                                Text(
                                                    if (followsSpotify)
                                                        "Following verified foreground"
                                                    else "Follow verified foreground"
                                                )
                                            },
                                            onClick = {
                                                moreVisible = false
                                                editing = false
                                                followsSpotify = true
                                            },
                                            enabled = state.connected && !followsSpotify,
                                        )
                                    }
                                    DropdownMenuItem(
                                        text = { Text("Windows controls") },
                                        onClick = {
                                            moreVisible = false
                                            editing = false
                                            secondaryBrowser = false
                                            secondaryFocused = false
                                            secondary = true
                                        },
                                        enabled = state.connected,
                                    )
                                    DropdownMenuItem(
                                        text = { Text("Back / Escape") },
                                        onClick = {
                                            moreVisible = false
                                            actions.key("escape")
                                        },
                                        enabled = state.connected,
                                    )
                                    DropdownMenuItem(
                                        text = { Text("Open keyboard") },
                                        onClick = {
                                            moreVisible = false
                                            editing = false
                                            onKeyboard()
                                        },
                                        enabled = state.connected,
                                    )
                                    DropdownMenuItem(
                                        text = { Text("Queue") },
                                        onClick = {
                                            moreVisible = false
                                            onQueue()
                                        },
                                    )
                                    DropdownMenuItem(
                                        text = { Text("Devices") },
                                        onClick = {
                                            moreVisible = false
                                            onDevices()
                                        },
                                    )
                                    DropdownMenuItem(
                                        text = { Text("Settings") },
                                        onClick = {
                                            moreVisible = false
                                            onSettings()
                                        },
                                    )
                                    if (showGuide)
                                        DropdownMenuItem(
                                            text = { Text("Try the remote") },
                                            onClick = {
                                                moreVisible = false
                                                onGuide()
                                            },
                                        )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if (appsVisible)
        MediaAppsDialog(
            state,
            actions,
            openPlayback =
                if (browserAvailable)
                    ({
                        appsVisible = false
                        editing = false
                        surface = ContextRemoteSurface.BROWSER
                        followsSpotify = false
                    })
                else null,
            openSpotify =
                if (spotifyAvailable)
                    ({
                        appsVisible = false
                        editing = false
                        followsSpotify = false
                        surface = ContextRemoteSurface.SPOTIFY
                    })
                else null,
            dismiss = { appsVisible = false },
        )
    if (secondary) {
        AlertDialog(
            onDismissRequest = {
                secondaryFocused = false
                secondary = false
            },
            title = {
                Text(if (secondaryBrowser) "Browser & Windows navigation" else "Windows controls")
            },
            text = {
                SecondaryControls(
                    state,
                    actions,
                    initialBrowser = secondaryBrowser,
                    onBrowserFocus = { secondaryFocused = it },
                )
            },
            confirmButton = {
                TextButton({
                    secondaryFocused = false
                    secondary = false
                }) {
                    Text("Close")
                }
            },
        )
    }
}

@Composable
private fun SecondaryControls(
    state: AppState,
    actions: RemoteActions,
    initialBrowser: Boolean = false,
    onBrowserFocus: (Boolean) -> Unit = {},
) {
    var browserNavigation by rememberSaveable { mutableStateOf(initialBrowser) }
    val window = androidx.compose.ui.platform.LocalWindowInfo.current
    LaunchedEffect(browserNavigation, window.isWindowFocused) {
        onBrowserFocus(browserNavigation && window.isWindowFocused)
    }
    DisposableEffect(Unit) { onDispose { onBrowserFocus(false) } }
    val hasBrowserTarget = state.browserControl.binding != null
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        if (initialBrowser || hasBrowserTarget || browserNavigation) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                FilterChip(
                    selected = !browserNavigation,
                    onClick = { browserNavigation = false },
                    label = { Text("Windows") },
                )
                FilterChip(
                    selected = browserNavigation,
                    enabled = initialBrowser || hasBrowserTarget,
                    onClick = { browserNavigation = true },
                    label = {
                        Text(
                            if (
                                hasBrowserTarget &&
                                    state.browserControl.playback?.platform == "netflix"
                            )
                                "Netflix"
                            else "Browser"
                        )
                    },
                )
            }
        }
        val displayedBinding = state.browserControl.binding
        key(if (browserNavigation) displayedBinding else null) {
            DPad(
                state.connected &&
                    window.isWindowFocused &&
                    (!browserNavigation || hasBrowserTarget),
                if (browserNavigation)
                    ({ key -> if (window.isWindowFocused) actions.navigate(displayedBinding, key) })
                else ({ key -> if (window.isWindowFocused) actions.desktopNavigate(key) }),
            )
        }
        TextButton(
            onClick = { if (window.isWindowFocused) actions.key("home") },
            enabled = state.connected && window.isWindowFocused,
        ) {
            Text("Windows Start")
        }
        Surface(
            shape = RoundedCornerShape(28.dp),
            color = MaterialTheme.colorScheme.surface,
            modifier = Modifier.fillMaxWidth(),
        ) {
            Column(
                Modifier.padding(vertical = 10.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    "Windows media",
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceEvenly,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Control(
                        Icons.Rounded.SkipPrevious,
                        "Previous media",
                        state.connected && window.isWindowFocused,
                    ) {
                        if (window.isWindowFocused) actions.media("previous")
                    }
                    Control(
                        Icons.Rounded.PlayArrow,
                        "Play or pause media",
                        state.connected && window.isWindowFocused,
                        prominent = true,
                    ) {
                        if (window.isWindowFocused) actions.media("playPause")
                    }
                    Control(
                        Icons.Rounded.SkipNext,
                        "Next media",
                        state.connected && window.isWindowFocused,
                    ) {
                        if (window.isWindowFocused) actions.media("next")
                    }
                }
                HorizontalDivider(
                    Modifier.padding(horizontal = 20.dp, vertical = 6.dp),
                    color = MaterialTheme.colorScheme.outline.copy(alpha = .2f),
                )
                Text(
                    "Windows volume",
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceEvenly,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Control(
                        Icons.AutoMirrored.Rounded.VolumeDown,
                        "Lower volume",
                        state.connected && window.isWindowFocused,
                    ) {
                        if (window.isWindowFocused) actions.media("volumeDown")
                    }
                    Control(
                        Icons.AutoMirrored.Rounded.VolumeOff,
                        "Mute or unmute",
                        state.connected && window.isWindowFocused,
                    ) {
                        if (window.isWindowFocused) actions.media("mute")
                    }
                    Control(
                        Icons.AutoMirrored.Rounded.VolumeUp,
                        "Raise volume",
                        state.connected && window.isWindowFocused,
                    ) {
                        if (window.isWindowFocused) actions.media("volumeUp")
                    }
                }
            }
        }
    }
}

@Composable
private fun MediaAppsDialog(
    state: AppState,
    actions: RemoteActions,
    openPlayback: (() -> Unit)? = null,
    openSpotify: (() -> Unit)? = null,
    dismiss: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text("Open on your PC") },
        text = {
            Column(
                Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (openPlayback != null)
                    OutlinedButton(
                        openPlayback,
                        enabled = state.connected,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Icon(Icons.Rounded.PlayCircle, null)
                        Spacer(Modifier.width(8.dp))
                        Text("Browser playback")
                    }
                if (openSpotify != null)
                    OutlinedButton(
                        openSpotify,
                        enabled = state.connected,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Icon(Icons.Rounded.MusicNote, null)
                        Spacer(Modifier.width(8.dp))
                        Text("Spotify controls")
                    }
                if (state.catalog.apps.isEmpty())
                    Text("Update the Windows agent and reconnect to load its media apps.")
                state.catalog.apps.forEach { app ->
                    OutlinedButton(
                        onClick = {
                            actions.launchApp(app.appId)
                            dismiss()
                        },
                        enabled = state.connected,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Icon(
                            if (app.appId == "spotify") Icons.Rounded.MusicNote
                            else Icons.Rounded.PlayCircle,
                            null,
                        )
                        Spacer(Modifier.width(12.dp))
                        Text(app.name, modifier = Modifier.weight(1f))
                        Text(
                            if (app.kind == "browser") "Browser" else "App",
                            style = MaterialTheme.typography.labelSmall,
                        )
                    }
                }
            }
        },
        confirmButton = { TextButton(dismiss) { Text("Close") } },
    )
}

@Composable
@Suppress("DEPRECATION") // D-pad arrows represent absolute Windows directions, including in RTL.
fun DPad(enabled: Boolean, onKey: (String) -> Unit) {
    BoxWithConstraints(
        Modifier.widthIn(max = 272.dp)
            .fillMaxWidth()
            .aspectRatio(1f)
            .background(MaterialTheme.colorScheme.surface, CircleShape)
            .padding(8.dp),
        contentAlignment = Alignment.Center,
    ) {
        val side = (maxWidth * .25f).coerceIn(48.dp, 64.dp).value.toInt()
        val center = (maxWidth * .32f).coerceIn(48.dp, 80.dp)
        Surface(
            Modifier.size((maxWidth * .5f).coerceAtMost(128.dp)),
            shape = CircleShape,
            color = MaterialTheme.colorScheme.background,
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline.copy(alpha = .18f)),
        ) {}
        Box(Modifier.align(Alignment.TopCenter)) {
            Control(Icons.Rounded.KeyboardArrowUp, "Move up", enabled, size = side) { onKey("up") }
        }
        Box(Modifier.align(Alignment.BottomCenter)) {
            Control(Icons.Rounded.KeyboardArrowDown, "Move down", enabled, size = side) {
                onKey("down")
            }
        }
        Box(Modifier.align(Alignment.CenterStart)) {
            Control(Icons.Rounded.KeyboardArrowLeft, "Move left", enabled, size = side) {
                onKey("left")
            }
        }
        Box(Modifier.align(Alignment.CenterEnd)) {
            Control(Icons.Rounded.KeyboardArrowRight, "Move right", enabled, size = side) {
                onKey("right")
            }
        }
        val haptic = LocalHapticFeedback.current
        val haptics = LocalHapticsEnabled.current
        FilledTonalButton(
            onClick = {
                if (haptics) haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                onKey("enter")
            },
            enabled = enabled,
            modifier = Modifier.size(center).semantics { contentDescription = "OK / Enter" },
            shape = CircleShape,
            contentPadding = PaddingValues(0.dp),
            colors =
                ButtonDefaults.filledTonalButtonColors(
                    containerColor = MaterialTheme.colorScheme.primary,
                    contentColor = MaterialTheme.colorScheme.onPrimary,
                ),
        ) {
            Text("OK", style = MaterialTheme.typography.titleMedium)
        }
    }
}

@Composable
private fun Control(
    icon: ImageVector,
    label: String,
    enabled: Boolean,
    prominent: Boolean = false,
    size: Int = 48,
    pressedChanged: (Boolean) -> Unit = {},
    onClick: () -> Unit,
) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    LaunchedEffect(pressed) { pressedChanged(pressed) }
    DisposableEffect(Unit) { onDispose { pressedChanged(false) } }
    val scale by
        animateFloatAsState(
            if (pressed) .93f else 1f,
            animationSpec = if (LocalReducedMotion.current) snap() else spring(),
            label = "Button press",
        )
    val haptic = LocalHapticFeedback.current
    val haptics = LocalHapticsEnabled.current
    IconButton(
        onClick = {
            if (haptics) haptic.performHapticFeedback(HapticFeedbackType.LongPress)
            onClick()
        },
        enabled = enabled,
        modifier =
            Modifier.size(size.dp)
                .scale(scale)
                .then(
                    if (prominent)
                        Modifier.background(
                            MaterialTheme.colorScheme.primary.copy(
                                alpha = if (enabled) 1f else .2f
                            ),
                            CircleShape,
                        )
                    else Modifier
                ),
        interactionSource = source,
    ) {
        Icon(
            icon,
            label,
            Modifier.size(if (prominent) 30.dp else 26.dp),
            tint =
                if (enabled) {
                    if (prominent) MaterialTheme.colorScheme.onPrimary
                    else MaterialTheme.colorScheme.onSurface
                } else MaterialTheme.colorScheme.onSurface.copy(alpha = .38f),
        )
    }
}

@Composable
private fun ContextAction(
    label: String,
    enabled: Boolean,
    modifier: Modifier,
    icon: ImageVector? = null,
    accent: Boolean = false,
    onPress: (Boolean) -> Unit = {},
    onClick: () -> Unit,
) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    LaunchedEffect(pressed) { onPress(pressed) }
    DisposableEffect(Unit) { onDispose { onPress(false) } }
    OutlinedButton(
        onClick = onClick,
        enabled = enabled,
        interactionSource = source,
        modifier = modifier.heightIn(min = 48.dp),
        border =
            if (accent) BorderStroke(1.dp, MaterialTheme.colorScheme.primary.copy(alpha = .6f))
            else
                BorderStroke(
                    1.dp,
                    MaterialTheme.colorScheme.outline.copy(alpha = if (enabled) .7f else .3f),
                ),
        contentPadding = PaddingValues(horizontal = 7.dp, vertical = 6.dp),
    ) {
        icon?.let {
            Icon(it, null, Modifier.size(20.dp))
            Spacer(Modifier.width(6.dp))
        }
        Text(label, maxLines = 2)
    }
}

@Composable
private fun CeramicTransport(
    icon: ImageVector,
    label: String,
    enabled: Boolean,
    size: Dp,
    primary: Boolean,
    light: Boolean,
    reduced: Boolean,
    pressedChanged: (Boolean) -> Unit,
    onClick: () -> Unit,
) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    LaunchedEffect(pressed) { pressedChanged(pressed) }
    DisposableEffect(Unit) { onDispose { pressedChanged(false) } }
    val pressScale by
        animateFloatAsState(
            if (pressed) .96f else 1f,
            animationSpec = if (reduced) snap() else spring(),
            label = "Ceramic press",
        )
    val rim = if (primary) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline
    val high = if (light) Color(0xFFF9F6ED) else Color(0xFF2C2B28)
    val low = if (light) Color(0xFFD8D3C7) else Color(0xFF151515)
    val haptic = LocalHapticFeedback.current
    val haptics = LocalHapticsEnabled.current
    IconButton(
        onClick = {
            if (haptics) haptic.performHapticFeedback(HapticFeedbackType.LongPress)
            onClick()
        },
        enabled = enabled,
        interactionSource = source,
        modifier =
            Modifier.size(size)
                .scale(pressScale)
                .shadow(if (primary) 8.dp else 4.dp, CircleShape)
                .clip(CircleShape)
                .background(Brush.radialGradient(listOf(high, low)))
                .border(
                    if (primary) 2.dp else 1.dp,
                    rim.copy(alpha = if (enabled) .95f else .3f),
                    CircleShape,
                ),
    ) {
        Icon(
            icon,
            label,
            modifier = Modifier.size(if (primary) 38.dp else 30.dp),
            tint =
                (if (primary) MaterialTheme.colorScheme.primary
                    else MaterialTheme.colorScheme.onSurface)
                    .copy(alpha = if (enabled) 1f else .38f),
        )
    }
}

@Composable
internal fun SpotifyPanel(
    state: AppState,
    actions: RemoteActions,
    modifier: Modifier = Modifier,
    heroHeight: Dp = 190.dp,
    motion: PresentationMotion =
        PresentationMotion(false, false, false, false, false, true, false, false),
    onInteraction: (Boolean) -> Unit = {},
) {
    val binding = state.spotifyControl.binding?.takeIf { it.deviceId == state.selectedId }
    val playback = state.spotifyControl.playback?.takeIf { binding != null }
    val enabled = state.connected && binding != null && motion.visible && !motion.modalOrTyping
    val scroll = rememberScrollState()
    var held by remember(binding) { mutableStateOf(false) }
    LaunchedEffect(held, scroll.isScrollInProgress) {
        onInteraction(held || scroll.isScrollInProgress)
    }
    DisposableEffect(Unit) { onDispose { onInteraction(false) } }
    Surface(
        modifier.fillMaxWidth(),
        shape = RoundedCornerShape(24.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline.copy(alpha = .46f)),
    ) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(scroll).padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (binding == null || playback == null) {
                Text("No confirmed Spotify player", style = MaterialTheme.typography.titleLarge)
                Text(
                    "Bring the supported Spotify app to the foreground or use the mouse. No command will be sent to a different player.",
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.bodyMedium,
                )
                return@Column
            }
            key(binding) {
                var seeking by remember(binding) { mutableStateOf<Float?>(null) }
                var captured by remember(binding) { mutableStateOf<SpotifyBinding?>(null) }
                val pressing = remember(binding) { mutableStateMapOf<String, Boolean>() }
                val sliderSource = remember(binding) { MutableInteractionSource() }
                val dragged by sliderSource.collectIsDraggedAsState()
                val pressed by sliderSource.collectIsPressedAsState()
                LaunchedEffect(
                    seeking != null || dragged || pressed || pressing.values.any { it }
                ) {
                    held = seeking != null || dragged || pressed || pressing.values.any { it }
                }
                val timeline =
                    playback.timeline?.takeIf { it.valid && "seek" in playback.capabilities }
                LaunchedEffect(timeline != null, enabled) {
                    if (timeline == null || !enabled) {
                        seeking = null
                        captured = null
                    }
                }
                Text(
                    playback.title.ifBlank { "Spotify" },
                    style = MaterialTheme.typography.titleLarge,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
                if (playback.artist.isNotBlank())
                    Text(
                        playback.artist,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                BoxWithConstraints(
                    Modifier.fillMaxWidth()
                        .height(heroHeight)
                        .etchedPlate(state.lightTheme, enabled),
                    contentAlignment = Alignment.Center,
                ) {
                    if (motion.ambient && !held && !scroll.isScrollInProgress)
                        AmbientReflection(Modifier.matchParentSize())
                    AcquisitionCue(
                        binding.revision,
                        motion.contextCue && !held && !scroll.isScrollInProgress,
                        Modifier.matchParentSize(),
                    )
                    val side = (maxWidth * .25f).coerceIn(48.dp, 78.dp)
                    val center = (maxWidth * .34f).coerceIn(64.dp, 112.dp)
                    val still =
                        motion.reducedMotion || !motion.systemAnimations || motion.powerSaving
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                        horizontalArrangement = Arrangement.SpaceEvenly,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if ("previous" in playback.capabilities)
                            CeramicTransport(
                                Icons.Rounded.SkipPrevious,
                                "Previous track",
                                enabled,
                                side,
                                false,
                                state.lightTheme,
                                still,
                                { pressing["previous"] = it },
                            ) {
                                actions.spotify(binding, "previous", null)
                            }
                        if ("playPause" in playback.capabilities)
                            CeramicTransport(
                                if (playback.paused) Icons.Rounded.PlayArrow
                                else Icons.Rounded.Pause,
                                if (playback.paused) "Play Spotify" else "Pause Spotify",
                                enabled,
                                center,
                                true,
                                state.lightTheme,
                                still,
                                { pressing["play"] = it },
                            ) {
                                actions.spotify(binding, "playPause", null)
                            }
                        if ("next" in playback.capabilities)
                            CeramicTransport(
                                Icons.Rounded.SkipNext,
                                "Next track",
                                enabled,
                                side,
                                false,
                                state.lightTheme,
                                still,
                                { pressing["next"] = it },
                            ) {
                                actions.spotify(binding, "next", null)
                            }
                    }
                }
                if (timeline != null) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text(timeLabel(seeking?.toDouble() ?: timeline.position))
                        Text(timeLabel(timeline.duration))
                    }
                    val range = timeline.min.toFloat()..timeline.max.toFloat()
                    // Float representation can collapse an extremely short range. Disable rather
                    // than
                    // constructing an invalid Slider. The server still checks the exact Double
                    // range.
                    if (range.start < range.endInclusive)
                        Slider(
                            value = (seeking ?: timeline.position.toFloat()).coerceIn(range),
                            onValueChange = {
                                if (captured == null) captured = binding
                                seeking = it
                            },
                            onValueChangeFinished = {
                                val ticket = captured
                                val position =
                                    seeking?.toDouble()?.coerceIn(timeline.min, timeline.max)
                                if (ticket != null && position != null)
                                    actions.spotify(ticket, "seek", position)
                                captured = null
                                seeking = null
                            },
                            valueRange = range,
                            enabled = enabled,
                            interactionSource = sliderSource,
                            modifier =
                                Modifier.semantics {
                                    contentDescription = "Spotify playback position"
                                },
                        )
                }
            }
        }
    }
}

@Composable
internal fun PlaybackPanel(
    state: AppState,
    actions: RemoteActions,
    modifier: Modifier = Modifier,
    heroHeight: Dp = 190.dp,
    motion: PresentationMotion =
        PresentationMotion(false, false, false, false, false, true, false, false),
    onInteraction: (Boolean) -> Unit = {},
    onNavigation: (() -> Unit)? = null,
) {
    val binding = state.browserControl.binding
    val enabled = state.connected && binding != null
    val playback =
        if (binding == null) null
        else if (state.browserControl.guarded) state.browserControl.playback
        else state.remote.playback
    var choosingTab by remember(state.selectedId) { mutableStateOf(false) }
    var contentHeld by remember(binding) { mutableStateOf(false) }
    val panelScroll = rememberScrollState()
    val scrolling = panelScroll.isScrollInProgress
    val canChooseTab =
        state.remote.sessions.isNotEmpty() &&
            (state.remote.sessions.size > 1 || state.remote.activeSessionId == null)
    val hasSafePlayer = state.remote.extensionConnected && playback != null && binding != null
    LaunchedEffect(canChooseTab, hasSafePlayer) {
        if (!canChooseTab) choosingTab = false
        if (!hasSafePlayer) contentHeld = false
    }
    LaunchedEffect(choosingTab, contentHeld, scrolling) {
        onInteraction(choosingTab || contentHeld || scrolling)
    }
    DisposableEffect(Unit) { onDispose { onInteraction(false) } }
    Surface(
        modifier.fillMaxWidth(),
        shape = RoundedCornerShape(24.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline.copy(alpha = .46f)),
    ) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(panelScroll).padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(
                        playback?.platform?.replaceFirstChar { it.uppercase() }
                            ?: "Browser playback",
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.primary,
                    )
                    playback
                        ?.title
                        ?.takeIf { it.isNotBlank() }
                        ?.let {
                            Text(
                                it,
                                style = MaterialTheme.typography.titleLarge,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                }
                if (canChooseTab) {
                    Box {
                        IconButton(
                            onClick = { if (!contentHeld) choosingTab = true },
                            enabled = state.connected && !contentHeld,
                        ) {
                            Icon(Icons.Rounded.Tab, "Choose browser tab")
                        }
                        DropdownMenu(choosingTab, onDismissRequest = { choosingTab = false }) {
                            state.remote.sessions.forEach { session ->
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            "${if (session.sessionId == state.remote.activeSessionId) "● " else ""}${session.title}",
                                            maxLines = 2,
                                        )
                                    },
                                    onClick = {
                                        actions.session(session.sessionId)
                                        choosingTab = false
                                    },
                                )
                            }
                        }
                    }
                }
            }
            if (!state.remote.extensionConnected || playback == null || binding == null) {
                Text(
                    "Browser controls unavailable. Use the mouse or choose a browser tab.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                return@Column
            }
            // The keyed subtree revokes an in-flight gesture on a route change. A release
            // can only use its captured binding, never the freshly rendered target.
            key(binding) {
                var seeking by remember(binding) { mutableStateOf<Float?>(null) }
                var gestureBinding by remember(binding) { mutableStateOf<BrowserBinding?>(null) }
                val pressing = remember(binding) { mutableStateMapOf<String, Boolean>() }
                val sliderSource = remember(binding) { MutableInteractionSource() }
                val sliderDragged by sliderSource.collectIsDraggedAsState()
                val sliderPressed by sliderSource.collectIsPressedAsState()
                val held =
                    seeking != null || sliderDragged || sliderPressed || pressing.values.any { it }
                LaunchedEffect(held) { contentHeld = held }
                val caps = playback.capabilities
                val seekable = browserSeekAvailable(caps, playback.duration)
                LaunchedEffect(seekable, motion.visible, choosingTab) {
                    if (!seekable || !motion.visible || choosingTab) {
                        seeking = null
                        gestureBinding = null
                    }
                }
                if (seekable || "playPause" in caps) {
                    BoxWithConstraints(
                        Modifier.fillMaxWidth()
                            .height(heroHeight)
                            .etchedPlate(state.lightTheme, enabled),
                        contentAlignment = Alignment.Center,
                    ) {
                        if (motion.ambient && !held && !choosingTab && !scrolling)
                            AmbientReflection(Modifier.matchParentSize())
                        AcquisitionCue(
                            binding.revision,
                            motion.contextCue && !held && !choosingTab && !scrolling,
                            Modifier.matchParentSize(),
                        )
                        val side = (maxWidth * .25f).coerceIn(48.dp, 78.dp)
                        val center = (maxWidth * .34f).coerceIn(64.dp, 112.dp)
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                            horizontalArrangement = Arrangement.SpaceEvenly,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            if (seekable)
                                CeramicTransport(
                                    Icons.Rounded.Replay10,
                                    "Browser back 10 seconds",
                                    enabled,
                                    side,
                                    false,
                                    state.lightTheme,
                                    motion.reducedMotion ||
                                        !motion.systemAnimations ||
                                        motion.powerSaving,
                                    { pressing["back"] = it },
                                ) {
                                    actions.browser(
                                        binding,
                                        "seek",
                                        (playback.position - 10).coerceAtLeast(0.0),
                                    )
                                }
                            if ("playPause" in caps)
                                CeramicTransport(
                                    if (playback.paused) Icons.Rounded.PlayArrow
                                    else Icons.Rounded.Pause,
                                    if (playback.paused) "Play browser" else "Pause browser",
                                    enabled,
                                    center,
                                    true,
                                    state.lightTheme,
                                    motion.reducedMotion ||
                                        !motion.systemAnimations ||
                                        motion.powerSaving,
                                    { pressing["play"] = it },
                                ) {
                                    actions.browser(binding, "playPause", null)
                                }
                            if (seekable)
                                CeramicTransport(
                                    Icons.Rounded.Forward10,
                                    "Browser forward 10 seconds",
                                    enabled,
                                    side,
                                    false,
                                    state.lightTheme,
                                    motion.reducedMotion ||
                                        !motion.systemAnimations ||
                                        motion.powerSaving,
                                    { pressing["forward"] = it },
                                ) {
                                    actions.browser(
                                        binding,
                                        "seek",
                                        (playback.position + 10).coerceAtMost(
                                            if (playback.duration > 0) playback.duration
                                            else Double.MAX_VALUE
                                        ),
                                    )
                                }
                        }
                    }
                }
                if (seekable) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text(
                            timeLabel(seeking?.toDouble() ?: playback.position),
                            style = MaterialTheme.typography.bodySmall,
                        )
                        Text(
                            timeLabel(playback.duration),
                            style = MaterialTheme.typography.bodySmall,
                        )
                    }
                    Slider(
                        value =
                            seeking
                                ?: playback.position
                                    .toFloat()
                                    .coerceIn(0f, playback.duration.toFloat()),
                        onValueChange = {
                            if (seeking == null) gestureBinding = binding
                            seeking = it
                        },
                        onValueChangeFinished = {
                            seeking?.let { position ->
                                gestureBinding?.let {
                                    actions.browser(it, "seek", position.toDouble())
                                }
                            }
                            seeking = null
                            gestureBinding = null
                        },
                        valueRange = 0f..playback.duration.toFloat(),
                        enabled = enabled,
                        interactionSource = sliderSource,
                        modifier = Modifier.semantics { contentDescription = "Playback position" },
                    )
                } else if (playback.duration <= 0 || !playback.duration.isFinite())
                    Text("Live or duration unavailable", style = MaterialTheme.typography.bodySmall)
                val contextual = buildList {
                    if ("skipIntro" in caps) add("skipIntro" to "Skip intro")
                    if ("skipRecap" in caps) add("skipRecap" to "Skip recap")
                    if (playback.platform == "netflix") {
                        if ("audio" in caps || "subtitles" in caps)
                            add(
                                (if ("audio" in caps) "audio" else "subtitles") to
                                    "Audio & subtitles"
                            )
                    } else {
                        if ("subtitles" in caps) add("subtitles" to "Subtitles")
                        if ("audio" in caps) add("audio" to "Audio")
                    }
                    if ("nextEpisode" in caps) add("nextEpisode" to "Next episode")
                }
                val skip = contextual.filter { it.first in setOf("skipIntro", "skipRecap") }
                skip.forEach { (command, label) ->
                    key(command) {
                        ContextAction(
                            label,
                            enabled,
                            Modifier.fillMaxWidth(),
                            Icons.Rounded.FastForward,
                            accent = true,
                            onPress = { pressing[command] = it },
                        ) {
                            actions.browser(binding, command, null)
                        }
                    }
                }
                val secondary = contextual.filterNot { it in skip }
                val largeText = LocalDensity.current.fontScale >= 1.5f
                secondary.chunked(if (largeText) 1 else 2).forEach { group ->
                    Row(
                        Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        group.forEach { (command, label) ->
                            key(command) {
                                ContextAction(
                                    label,
                                    enabled,
                                    Modifier.weight(1f),
                                    if (command == "nextEpisode") Icons.Rounded.SkipNext
                                    else Icons.Rounded.Subtitles,
                                    onPress = { pressing[command] = it },
                                ) {
                                    actions.browser(binding, command, null)
                                }
                            }
                        }
                    }
                }
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceEvenly,
                ) {
                    if (onNavigation != null)
                        TextButton(
                            onClick = onNavigation,
                            enabled = enabled,
                            modifier = Modifier.heightIn(min = 48.dp),
                        ) {
                            Icon(Icons.Rounded.Explore, null, Modifier.size(20.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("Navigate")
                        }
                    if ("fullscreen" in caps)
                        Control(
                            Icons.Rounded.FullscreenExit,
                            "Exit fullscreen",
                            enabled,
                            pressedChanged = { pressing["fullscreen"] = it },
                        ) {
                            actions.browser(binding, "fullscreen", null)
                        }
                }
                playback.error?.let {
                    Text(
                        it,
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodyMedium,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (playback.platform == "youtube") {
                    val next =
                        state.remote.queue.indexOfFirst {
                            it.entryId == state.remote.currentEntryId
                        } + 1
                    state.remote.queue.getOrNull(next)?.let {
                        Text(
                            "Up next · ${it.title}",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 2,
                        )
                    }
                }
            }
        }
    }
}

private fun timeLabel(seconds: Double): String {
    val total = seconds.toLong().coerceAtLeast(0)
    return if (total >= 3600) "%d:%02d:%02d".format(total / 3600, total / 60 % 60, total % 60)
    else "%d:%02d".format(total / 60, total % 60)
}

@Composable
private fun Trackpad(
    state: AppState,
    actions: RemoteActions,
    modifier: Modifier,
    ambient: Boolean = false,
    inputEnabled: Boolean = true,
    onInteraction: (Boolean) -> Unit = {},
) {
    val enabled = state.connected && inputEnabled
    var dragHeld by remember(state.selectedId) { mutableStateOf(false) }
    // Keep the original target through the final release, even during recomposition.
    LaunchedEffect(dragHeld, enabled, state.selectedId) {
        if (dragHeld && enabled)
            while (true) {
                kotlinx.coroutines.delay(500)
                actions.drag("move", 0f, 0f)
            }
    }
    Box(
        modifier
            .fillMaxWidth()
            .etchedPlate(state.lightTheme, state.connected)
            .semantics {
                contentDescription =
                    "Computer trackpad. Slide to move, double-tap and hold to drag, tap two fingers for right click, slide two fingers to scroll."
                if (!enabled) disabled()
                customActions =
                    listOf(
                        CustomAccessibilityAction("Left click") {
                            if (enabled) {
                                actions.click(false)
                                true
                            } else false
                        },
                        CustomAccessibilityAction("Right click") {
                            if (enabled) {
                                actions.click(true)
                                true
                            } else false
                        },
                        CustomAccessibilityAction("Scroll up") {
                            if (enabled) {
                                actions.scroll(120)
                                true
                            } else false
                        },
                        CustomAccessibilityAction("Scroll down") {
                            if (enabled) {
                                actions.scroll(-120)
                                true
                            } else false
                        },
                    )
            }
            .pointerInput(
                state.selectedId,
                enabled,
                state.sensitivity,
                state.catalog.controls,
                state.invertVerticalScroll,
                state.dragRejected,
            ) {
                if (!enabled) return@pointerInput
                val gesture =
                    TrackpadGesture(
                        viewConfiguration.touchSlop,
                        viewConfiguration.doubleTapTimeoutMillis,
                        viewConfiguration.longPressTimeoutMillis,
                        invertVerticalScroll = state.invertVerticalScroll,
                        dragSupported = "drag" in state.catalog.controls,
                    ) { action ->
                        when (action) {
                            is TrackpadAction.Move -> actions.pointer(action.dx, action.dy)
                            is TrackpadAction.Scroll -> actions.scroll(action.delta)
                            is TrackpadAction.Click -> actions.click(action.right)
                            is TrackpadAction.Drag ->
                                actions.drag(action.phase, action.dx, action.dy)
                        }
                    }
                try {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        down.consume()
                        onInteraction(true)
                        gesture.down(down.uptimeMillis, down.position.x, down.position.y)
                        dragHeld = gesture.dragging
                        var previousCount = 1
                        do {
                            val event = awaitPointerEvent()
                            val pressed = event.changes.filter { it.pressed }
                            val delta =
                                if (pressed.size == previousCount && pressed.isNotEmpty())
                                    pressed
                                        .map { it.positionChange() }
                                        .fold(Offset.Zero) { sum, change -> sum + change } /
                                        pressed.size.toFloat()
                                else Offset.Zero
                            gesture.move(pressed.size, delta.x, delta.y)
                            previousCount = pressed.size
                            event.changes.forEach { it.consume() }
                            if (pressed.isEmpty())
                                gesture.up(event.changes.maxOf { it.uptimeMillis })
                            dragHeld = gesture.dragging
                        } while (event.changes.any { it.pressed })
                        onInteraction(false)
                    }
                } finally {
                    gesture.cancel()
                    dragHeld = false
                    onInteraction(false)
                }
            },
        contentAlignment = Alignment.BottomStart,
    ) {
        if (ambient) AmbientReflection(Modifier.matchParentSize())
        if (!state.connected)
            Text(
                "Pair a computer to start",
                Modifier.padding(18.dp),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodySmall,
            )
        else
            Text(
                "Slide to move · Tap to click",
                Modifier.padding(18.dp),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodySmall,
            )
    }
}

@Composable
private fun QueueScreen(state: AppState, actions: RemoteActions) {
    var add by rememberSaveable { mutableStateOf(false) }
    var clear by rememberSaveable { mutableStateOf(false) }
    Column(
        Modifier.fillMaxSize().padding(horizontal = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(
            Modifier.fillMaxWidth().padding(top = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f)) {
                Text("Up next.", style = MaterialTheme.typography.headlineMedium)
                Text(
                    "${state.remote.queue.size} videos · saved on your computer",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            IconButton({ add = true }) { Icon(Icons.Rounded.Add, "Add YouTube video") }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            TextButton(
                { actions.queue("previous") },
                enabled = state.connected && state.remote.queue.isNotEmpty(),
            ) {
                Text("Previous")
            }
            TextButton(
                { actions.queue("next") },
                enabled = state.connected && state.remote.queue.isNotEmpty(),
            ) {
                Text("Next")
            }
            TextButton(
                { clear = true },
                enabled = state.connected && state.remote.queue.isNotEmpty(),
            ) {
                Text("Clear")
            }
        }
        if (state.remote.queue.isEmpty()) {
            Column(
                Modifier.fillMaxWidth().weight(1f),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                Icon(
                    Icons.AutoMirrored.Rounded.QueueMusic,
                    null,
                    Modifier.size(48.dp),
                    tint = MaterialTheme.colorScheme.primary,
                )
                Spacer(Modifier.height(20.dp))
                Text(
                    if (state.connected) "Make an evening of it." else "Your queue will be here.",
                    style = MaterialTheme.typography.titleLarge,
                )
                Text(
                    if (state.connected) "Share a video from YouTube or paste its link."
                    else "Connect to sync the queue from your computer.",
                    modifier = Modifier.padding(16.dp),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Button({ add = true }) { Text("Add a video") }
            }
        } else
            LazyColumn(
                verticalArrangement = Arrangement.spacedBy(8.dp),
                contentPadding = PaddingValues(bottom = 24.dp),
            ) {
                itemsIndexed(state.remote.queue, key = { _, item -> item.entryId }) { index, item ->
                    Surface(
                        modifier =
                            if (LocalReducedMotion.current) Modifier else Modifier.animateItem(),
                        shape = RoundedCornerShape(20.dp),
                        color =
                            if (item.entryId == state.remote.currentEntryId)
                                MaterialTheme.colorScheme.surfaceVariant
                            else MaterialTheme.colorScheme.surface,
                    ) {
                        Column(Modifier.fillMaxWidth().padding(16.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(
                                    if (item.entryId == state.remote.currentEntryId) "PLAYING"
                                    else "%02d".format(index + 1),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.padding(end = 12.dp),
                                )
                                Text(
                                    item.title.ifBlank { item.videoId },
                                    style = MaterialTheme.typography.titleMedium,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                                Control(
                                    Icons.Rounded.KeyboardArrowUp,
                                    "Move ${item.title} earlier",
                                    state.connected && index > 0,
                                ) {
                                    actions.move(item.entryId, index - 1)
                                }
                                Control(
                                    Icons.Rounded.KeyboardArrowDown,
                                    "Move ${item.title} later",
                                    state.connected && index < state.remote.queue.lastIndex,
                                ) {
                                    actions.move(item.entryId, index + 1)
                                }
                                Control(
                                    Icons.Rounded.Close,
                                    "Remove ${item.title}",
                                    state.connected,
                                ) {
                                    actions.remove(item.entryId)
                                }
                            }
                        }
                    }
                }
            }
    }
    if (add)
        VideoDialog(
            "",
            state.connected,
            actions.enqueue,
            onDismiss = { add = false },
            pending = state.videoPending,
            accepted = state.videoAccepted,
            acceptedUrl = state.videoAcceptedUrl,
            error = state.error,
        )
    if (clear)
        AlertDialog(
            onDismissRequest = { clear = false },
            title = { Text("Clear the queue?") },
            text = { Text("This removes every queued video from your computer.") },
            confirmButton = {
                TextButton({
                    actions.queue("clear")
                    clear = false
                }) {
                    Text("Clear queue")
                }
            },
            dismissButton = { TextButton({ clear = false }) { Text("Keep queue") } },
        )
}

@Composable
private fun DevicesScreen(state: AppState, actions: RemoteActions) {
    var add by rememberSaveable { mutableStateOf(false) }
    var discovered by remember { mutableStateOf<DiscoveredComputer?>(null) }
    var forget by remember { mutableStateOf<PairedComputer?>(null) }
    var editing by remember { mutableStateOf<PairedComputer?>(null) }
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Text("A familiar place.", style = MaterialTheme.typography.headlineMedium)
        Text(
            "Pair once. Settle in whenever you like.",
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (state.computers.isEmpty())
            Text(
                "On Windows, open Bedside Remote → Pair a phone. Keep both devices on the same private network.",
                modifier = Modifier.padding(vertical = 12.dp),
            )
        if (state.computers.size > 1 && !state.connected) {
            Text(
                when {
                    state.checkingComputers -> "Checking paired computers on this network…"
                    state.reachableIds?.isEmpty() == true && state.selectedId == null ->
                        "No paired computers responded. Check the network or try again."
                    else -> "Choose which computer to control."
                }
            )
            TextButton(actions.checkComputers, enabled = !state.checkingComputers) {
                Text("Check availability")
            }
        }
        state.computers
            .sortedByDescending { it.deviceId in state.reachableIds.orEmpty() }
            .forEach { computer ->
                Surface(
                    shape = RoundedCornerShape(24.dp),
                    color = MaterialTheme.colorScheme.surface,
                ) {
                    Column(
                        Modifier.fillMaxWidth().padding(18.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(computer.name, style = MaterialTheme.typography.titleLarge)
                        Text(
                            "${computer.host}:${computer.port}",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        if (
                            computer.deviceId != state.selectedId &&
                                computer.deviceId in state.reachableIds.orEmpty()
                        )
                            Text(
                                "Available on this network",
                                style = MaterialTheme.typography.bodySmall,
                            )
                        if (computer.deviceId == state.selectedId)
                            Text(
                                statusLabel(state.status),
                                color = MaterialTheme.colorScheme.primary,
                                style = MaterialTheme.typography.bodySmall,
                            )
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                            TextButton({ editing = computer }) { Text("Edit address") }
                            TextButton({ forget = computer }) { Text("Forget") }
                            FilledTonalButton({ actions.select(computer) }) {
                                Text(
                                    if (computer.deviceId == state.selectedId && state.connected)
                                        "Reconnect"
                                    else "Connect"
                                )
                            }
                        }
                    }
                }
            }
        Button(
            {
                discovered = null
                add = true
            },
            Modifier.fillMaxWidth(),
        ) {
            Icon(Icons.Rounded.Add, null)
            Spacer(Modifier.width(8.dp))
            Text("Pair a computer manually")
        }
        Text(
            "NEARBY COMPUTERS",
            style = MaterialTheme.typography.labelSmall,
            modifier = Modifier.padding(top = 16.dp),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (state.discovered.isEmpty())
            Text(
                "Looking on your local network…\nDiscovery may be blocked by Wi-Fi isolation or Windows Firewall. Manual pairing is always available.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        state.discovered.forEach { computer ->
            OutlinedCard(
                onClick = {
                    discovered = computer
                    add = true
                },
                modifier = Modifier.fillMaxWidth(),
            ) {
                Row(
                    Modifier.padding(18.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    Icon(Icons.Rounded.DesktopWindows, null)
                    Column(Modifier.weight(1f)) {
                        Text(computer.name, style = MaterialTheme.typography.titleMedium)
                        Text(
                            "${computer.host}:${computer.port}",
                            style = MaterialTheme.typography.bodySmall,
                        )
                    }
                    Icon(Icons.Rounded.Add, "Pair ${computer.name}")
                }
            }
        }
        Text(
            "The certificate fingerprint must match Windows. Discovery never verifies a computer's identity.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
    if (add)
        PairDialog(
            state.pairing,
            state.error,
            discovered,
            actions.pair,
            onDismiss = {
                actions.cancelPairing()
                add = false
            },
        )
    LaunchedEffect(state.pairing, state.notice) {
        if (!state.pairing && state.notice == "Computer paired securely") add = false
    }
    editing?.let { computer ->
        EndpointDialog(computer, state.endpointSaving, state.error, actions.updateEndpoint) {
            editing = null
        }
    }
    LaunchedEffect(state.endpointSaving, state.computers) {
        if (
            !state.endpointSaving &&
                editing != null &&
                state.computers.firstOrNull { it.deviceId == editing?.deviceId } != editing
        )
            editing = null
    }
    forget?.let { computer ->
        AlertDialog(
            onDismissRequest = { forget = null },
            title = { Text("Forget ${computer.name}?") },
            text = {
                Text(
                    "Removes its credentials from this phone. Also revoke this phone in the Windows app to invalidate authorization."
                )
            },
            confirmButton = {
                TextButton({
                    actions.forget(computer)
                    forget = null
                }) {
                    Text("Forget computer")
                }
            },
            dismissButton = { TextButton({ forget = null }) { Text("Cancel") } },
        )
    }
}

@Composable
private fun EndpointDialog(
    computer: PairedComputer,
    saving: Boolean,
    error: String?,
    onSave: (PairedComputer, String, String) -> Unit,
    onDismiss: () -> Unit,
) {
    var host by rememberSaveable(computer.deviceId) { mutableStateOf(computer.host) }
    var port by rememberSaveable(computer.deviceId) { mutableStateOf(computer.port.toString()) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Update computer address") },
        text = {
            Column(
                Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(
                    "Use the address shown in Windows. Its saved certificate is checked before saving; pairing stays intact."
                )
                OutlinedTextField(
                    host,
                    { host = it },
                    label = { Text("Computer IP address") },
                    enabled = !saving,
                    singleLine = true,
                )
                OutlinedTextField(
                    port,
                    { port = it },
                    label = { Text("Port") },
                    enabled = !saving,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                )
                if (saving) LinearProgressIndicator(Modifier.fillMaxWidth())
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            TextButton({ onSave(computer, host, port) }, enabled = !saving && host.isNotBlank()) {
                Text("Verify and save")
            }
        },
        dismissButton = { TextButton(onDismiss) { Text("Cancel") } },
    )
}

@Composable
internal fun PairDialog(
    pairing: Boolean,
    error: String?,
    discovered: DiscoveredComputer?,
    onPair: (String, String, String, String, Boolean) -> Unit,
    onDismiss: () -> Unit,
    readFingerprint: suspend (String, Int) -> String = RemoteTransport::readFingerprint,
) {
    var host by rememberSaveable(discovered?.host) { mutableStateOf(discovered?.host ?: "") }
    var port by
        rememberSaveable(discovered?.port) { mutableStateOf((discovered?.port ?: 8765).toString()) }
    var fingerprint by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var verified by remember { mutableStateOf(false) }
    var readingFingerprint by remember { mutableStateOf(false) }
    var fingerprintError by remember { mutableStateOf<String?>(null) }
    var fingerprintRefresh by remember { mutableIntStateOf(0) }
    LaunchedEffect(host, port, fingerprintRefresh) {
        fingerprint = ""
        verified = false
        fingerprintError = null
        val number = port.toIntOrNull() ?: return@LaunchedEffect
        if (runCatching { LocalEndpoint.baseUrl(host, number) }.isFailure) return@LaunchedEffect
        kotlinx.coroutines.delay(400)
        readingFingerprint = true
        try {
            fingerprint = readFingerprint(host, number)
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            fingerprintError =
                "Could not read the certificate. Check the address and Windows agent, then retry."
        } finally {
            readingFingerprint = false
        }
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Pair securely.") },
        text = {
            Column(
                Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(
                    "Open pairing on Windows. The certificate fingerprint is read automatically. Compare it with Windows, enter the temporary code and approve this phone there."
                )
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                OutlinedTextField(
                    host,
                    {
                        host = it
                        verified = false
                    },
                    label = { Text("Computer IP address") },
                    enabled = !pairing,
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                )
                OutlinedTextField(
                    port,
                    {
                        port = it
                        verified = false
                    },
                    label = { Text("Port") },
                    enabled = !pairing,
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                )
                OutlinedTextField(
                    fingerprint.chunked(8).joinToString(" "),
                    {},
                    readOnly = true,
                    label = { Text("SHA-256 fingerprint to compare") },
                    enabled = !pairing,
                    minLines = 2,
                    modifier = Modifier.fillMaxWidth(),
                    keyboardOptions = KeyboardOptions(autoCorrectEnabled = false),
                )
                Text(
                    "Read from the network; identity is unverified until you compare with Windows.",
                    style = MaterialTheme.typography.bodySmall,
                )
                if (readingFingerprint) LinearProgressIndicator(Modifier.fillMaxWidth())
                fingerprintError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                TextButton({ fingerprintRefresh++ }, enabled = !pairing && !readingFingerprint) {
                    Text("Read fingerprint again")
                }
                Row(
                    Modifier.toggleable(
                        value = verified,
                        enabled = !pairing && !readingFingerprint && fingerprint.isNotBlank(),
                        role = Role.Checkbox,
                        onValueChange = { verified = it },
                    ),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Checkbox(
                        verified,
                        null,
                        enabled = !pairing && !readingFingerprint && fingerprint.isNotBlank(),
                    )
                    Text(
                        "I compared all 64 fingerprint digits with Windows",
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
                OutlinedTextField(
                    code,
                    { code = it.filter(Char::isDigit).take(6) },
                    label = { Text("Six-digit code") },
                    enabled = !pairing,
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
                )
                if (pairing) {
                    LinearProgressIndicator(Modifier.fillMaxWidth())
                    Text(
                        "Waiting for approval on Windows…",
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
            }
        },
        confirmButton = {
            TextButton(
                { onPair(host, port, fingerprint, code, verified) },
                enabled =
                    !pairing &&
                        verified &&
                        code.length == 6 &&
                        host.isNotBlank() &&
                        runCatching { LocalEndpoint.normalizeFingerprint(fingerprint) }.isSuccess,
            ) {
                Text("Pair computer")
            }
        },
        dismissButton = { TextButton(onDismiss) { Text("Cancel") } },
    )
}

@Composable
private fun VideoDialog(
    initialUrl: String,
    connected: Boolean,
    enqueue: (String, String) -> Unit,
    onDismiss: () -> Unit,
    onDevices: (() -> Unit)? = null,
    error: String? = null,
    pending: Boolean = false,
    accepted: Long = 0,
    acceptedUrl: String? = null,
) {
    val acceptedAtOpen = remember { accepted }
    var submitted by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(accepted) {
        if (accepted != acceptedAtOpen && submitted != null && submitted == acceptedUrl) onDismiss()
    }
    var url by rememberSaveable(initialUrl) { mutableStateOf(initialUrl) }
    val valid = YoutubeLinks.canonical(url) != null
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("An evening, queued.") },
        text = {
            Column(
                Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                OutlinedTextField(
                    url,
                    { url = it },
                    label = { Text("YouTube video link") },
                    enabled = !pending,
                    modifier = Modifier.fillMaxWidth(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                    isError = url.isNotBlank() && !valid,
                    supportingText = { Text("Official HTTPS YouTube video links only") },
                )
                if (pending) LinearProgressIndicator(Modifier.fillMaxWidth())
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                if (!connected) {
                    Text("Connect to your computer before sending this video.")
                    onDevices?.let { TextButton(it) { Text("Choose a computer") } }
                }
                listOf("now" to "Play now", "next" to "Play next", "last" to "Add to queue")
                    .forEach { (mode, label) ->
                        Button(
                            {
                                submitted = YoutubeLinks.canonical(url)
                                enqueue(url, mode)
                            },
                            Modifier.fillMaxWidth(),
                            enabled = connected && valid && !pending,
                        ) {
                            Text(label)
                        }
                    }
            }
        },
        confirmButton = { TextButton(onDismiss) { Text("Close") } },
    )
}

@Composable
private fun SettingsDialog(
    state: AppState,
    actions: RemoteActions,
    release: AndroidUpdates.Release?,
    checkingUpdate: Boolean,
    updateStatus: String?,
    ambientEnabled: Boolean,
    onAmbientEnabled: (Boolean) -> Unit,
    checkUpdate: () -> Unit,
    onPractice: () -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    var licenses by remember { mutableStateOf<String?>(null) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Make yourself comfortable.") },
        text = {
            Column(
                Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                TextButton(onClick = onPractice) { Text("Practice the controls") }
                SettingToggle(
                    "Haptic feedback",
                    "Subtle touch feedback; off by default",
                    state.haptics,
                    actions.haptics,
                )
                SettingToggle(
                    "Reduce motion",
                    "Immediate transitions; system animation settings also apply",
                    state.reducedMotion,
                    actions.reducedMotion,
                )
                SettingToggle(
                    "Ambient reflection",
                    "Subtle light while this remote is visible and idle; pauses in power saver",
                    ambientEnabled,
                    onAmbientEnabled,
                )
                SettingToggle(
                    "Light appearance",
                    "Midnight appearance is the default",
                    state.lightTheme,
                    actions.lightTheme,
                )
                SettingToggle(
                    "Invert vertical scroll",
                    if (state.invertVerticalScroll) "Two fingers down scrolls down."
                    else "Two fingers down scrolls up.",
                    state.invertVerticalScroll,
                    actions.invertVerticalScroll,
                )
                Text("Pointer sensitivity", style = MaterialTheme.typography.titleSmall)
                Slider(
                    state.sensitivity,
                    actions.sensitivity,
                    valueRange = .5f..3f,
                    modifier = Modifier.semantics { contentDescription = "Pointer sensitivity" },
                )
                HorizontalDivider()
                Text(
                    "Bedside Remote ${BuildConfig.VERSION_NAME}\nProtocol 1",
                    style = MaterialTheme.typography.bodySmall,
                )
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (release != null) {
                        Text(
                            "${release.tag} is available.",
                            style = MaterialTheme.typography.titleSmall,
                        )
                        Text(
                            "Open the official release for the signed APK. Android verifies the signing key during installation.",
                            style = MaterialTheme.typography.bodySmall,
                        )
                        TextButton({
                            runCatching {
                                context.startActivity(
                                    Intent(Intent.ACTION_VIEW, Uri.parse(release.page))
                                )
                            }
                        }) {
                            Text("View official release")
                        }
                    }
                    if (updateStatus != null)
                        Text(updateStatus, style = MaterialTheme.typography.bodySmall)
                    TextButton(onClick = checkUpdate, enabled = !checkingUpdate) {
                        Text(if (checkingUpdate) "Checking…" else "Check for updates")
                    }
                }
                TextButton({
                    licenses =
                        context.assets.open("licenses/DM-Sans-OFL.txt").bufferedReader().use {
                            it.readText()
                        } +
                            "\n\n" +
                            context.assets.open("licenses/Manrope-OFL.txt").bufferedReader().use {
                                it.readText()
                            }
                }) {
                    Text("Font licenses")
                }
            }
        },
        confirmButton = { TextButton(onDismiss) { Text("Done") } },
    )
    licenses?.let { text ->
        AlertDialog(
            onDismissRequest = { licenses = null },
            title = { Text("Font licenses") },
            text = {
                Text(
                    text,
                    Modifier.verticalScroll(rememberScrollState()),
                    style = MaterialTheme.typography.bodySmall,
                )
            },
            confirmButton = { TextButton({ licenses = null }) { Text("Done") } },
        )
    }
}

@Composable
private fun SettingToggle(
    title: String,
    subtitle: String,
    checked: Boolean,
    onChange: (Boolean) -> Unit,
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            Text(
                subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Switch(checked, onChange, modifier = Modifier.semantics { contentDescription = title })
    }
}

@Preview(name = "Midnight remote", showBackground = true, widthDp = 393, heightDp = 852)
@Composable
private fun RemotePreview() {
    BedsideTheme { RemoteContent(AppState(status = ConnectionStatus.CONNECTED), RemoteActions()) }
}

@Preview(
    name = "Large text and daylight",
    showBackground = true,
    widthDp = 393,
    heightDp = 852,
    fontScale = 1.5f,
)
@Composable
private fun LargeTextPreview() {
    BedsideTheme(light = true) { RemoteContent(AppState(lightTheme = true), RemoteActions()) }
}
