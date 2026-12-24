package com.bedside.remote

import android.content.Context
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class PracticeGuideTest {
    @get:Rule val compose = createComposeRule()

    private class ActionProbe {
        val commands = mutableListOf<String>()
        val visibility = mutableListOf<String>()
        val localChanges = mutableListOf<String>()
        val actions =
            RemoteActions(
                focusVisible = { visibility += "focus:$it" },
                browserVisible = { visibility += "browser:$it" },
                key = { commands += "key" },
                stroke = { _, _ -> commands += "stroke" },
                navigate = { _, _ -> commands += "navigate" },
                desktopNavigate = { commands += "desktopNavigate" },
                launchApp = {
                    commands += "launchApp"
                    true
                },
                drag = { _, _, _ -> commands += "drag" },
                media = { commands += "media" },
                browser = { _, _, _ -> commands += "browser" },
                session = { commands += "session" },
                textForComputer = { _, _ ->
                    commands += "textForComputer"
                    null
                },
                pointer = { _, _ -> commands += "pointer" },
                click = { commands += "click" },
                scroll = { commands += "scroll" },
                enqueue = { _, _ -> commands += "enqueue" },
                queue = { commands += "queue" },
                remove = { commands += "remove" },
                move = { _, _ -> commands += "move" },
                select = { commands += "select" },
                checkComputers = { commands += "checkComputers" },
                forget = { commands += "forget" },
                updateEndpoint = { _, _, _ -> commands += "updateEndpoint" },
                pair = { _, _, _, _, _ -> commands += "pair" },
                cancelPairing = { commands += "cancelPairing" },
                haptics = { localChanges += "haptics" },
                invertVerticalScroll = { localChanges += "invertVerticalScroll" },
                reducedMotion = { localChanges += "reducedMotion" },
                lightTheme = { localChanges += "lightTheme" },
                sensitivity = { localChanges += "sensitivity" },
                dismissShare = { localChanges += "dismissShare" },
            )
    }

    @Test
    fun optionalBeforePairingAndReplayNeverSendsRealCommands() {
        val prefs =
            InstrumentationRegistry.getInstrumentation()
                .targetContext
                .getSharedPreferences("bedside-guide", Context.MODE_PRIVATE)
        val old = prefs.all["seen-v1"] as? Boolean
        prefs.edit().remove("seen-v1").commit()
        val instance = mutableIntStateOf(0)
        val probe = ActionProbe()
        try {
            compose.setContent {
                key(instance.intValue) { BedsideTheme { RemoteContent(AppState(), probe.actions) } }
            }
            compose.onNodeWithContentDescription("Try the remote").performClick()
            compose.onNodeWithContentDescription("Practice touchpad").performTouchInput {
                swipeRight()
            }
            compose.onNodeWithText("Skip").performClick()
            compose.runOnIdle { instance.intValue++ }
            compose.onNodeWithContentDescription("Try the remote").assertDoesNotExist()
            compose.onNodeWithText("Pair your computer to begin").assertExists()

            compose.onNodeWithContentDescription("More controls").performClick()
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Practice the controls").performScrollTo().performClick()
            compose.onNodeWithText("Move the pointer").assertIsDisplayed()
            compose.onNodeWithText("Next").performClick()
            compose.onNodeWithText("Practice text").performTextInput("Sample")
            compose.onNodeWithText("Send to practice screen").performScrollTo().performClick()
            compose.onNodeWithText("Sample").assertExists()
            compose.onNodeWithText("Next").performClick()
            compose.onNodeWithContentDescription("Pause practice player").performClick()
            compose.onNodeWithContentDescription("Resume practice player").assertExists()
            compose.onNodeWithText("Finish").performClick()
            compose.onNodeWithText("Make yourself comfortable.").assertIsDisplayed()
            compose.runOnIdle {
                assertEquals(emptyList<String>(), probe.commands)
                assertEquals(emptyList<String>(), probe.localChanges)
            }
        } finally {
            val edit = prefs.edit()
            if (old == null) edit.remove("seen-v1") else edit.putBoolean("seen-v1", old)
            edit.commit()
        }
    }

    @Test
    fun optionalConnectionHelpExplainsRecoveryWithoutSendingCommands() {
        val probe = ActionProbe()
        val pc = PairedComputer("desk", "Desk", "192.168.1.2", 8765, "", "")
        compose.setContent {
            BedsideTheme {
                RemoteContent(
                    AppState(
                        computers = listOf(pc),
                        selectedId = pc.deviceId,
                        status = ConnectionStatus.CONNECTED,
                    ),
                    probe.actions,
                )
            }
        }
        // Positive control: prove the connected fixture records a normal click.
        compose.onNodeWithText("Left click").performClick()
        compose.runOnIdle { assertEquals(listOf("click"), probe.commands) }
        compose.onNodeWithContentDescription("More controls").performClick()
        compose.onNodeWithText("Settings").performClick()
        val help = compose.onNodeWithText("Connection and access")
        compose.onNodeWithText("Pair safely").assertDoesNotExist()
        help.performScrollTo().performClick()
        listOf(
                "Pair safely",
                "Offline or reconnecting",
                "Authorization revoked",
                "Playback controls unavailable",
            )
            .forEach { compose.onNodeWithText(it).performScrollTo().assertIsDisplayed() }
        compose
            .onNodeWithText("tap Connect", substring = true)
            .performScrollTo()
            .assertIsDisplayed()
        compose
            .onNodeWithText("More → Windows controls", substring = true)
            .performScrollTo()
            .assertIsDisplayed()
        help.performScrollTo().performClick()
        compose.onNodeWithText("Pair safely").assertDoesNotExist()
        compose.runOnIdle {
            assertEquals(listOf("click"), probe.commands)
            assertEquals(emptyList<String>(), probe.localChanges)
        }
    }
}
