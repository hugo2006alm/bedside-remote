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

    @Test
    fun optionalBeforePairingAndReplayNeverSendsRealCommands() {
        val prefs =
            InstrumentationRegistry.getInstrumentation()
                .targetContext
                .getSharedPreferences("bedside-guide", Context.MODE_PRIVATE)
        val old = prefs.all["seen-v1"] as? Boolean
        prefs.edit().remove("seen-v1").commit()
        val instance = mutableIntStateOf(0)
        var commands = 0
        try {
            compose.setContent {
                key(instance.intValue) {
                    BedsideTheme {
                        RemoteContent(
                            AppState(),
                            RemoteActions(
                                media = { commands++ },
                                pointer = { _, _ -> commands++ },
                                click = { commands++ },
                                browser = { _, _, _ -> commands++ },
                            ),
                        )
                    }
                }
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
            compose.runOnIdle { assertEquals(0, commands) }
        } finally {
            val edit = prefs.edit()
            if (old == null) edit.remove("seen-v1") else edit.putBoolean("seen-v1", old)
            edit.commit()
        }
    }
}
