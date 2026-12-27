package com.bedside.remote

import org.junit.Assert.assertEquals
import org.junit.Test

class PracticeInputTest {
    @Test
    fun keepsShortTextAndWholeEmojiWhenTruncating() {
        assertEquals("Olá 🙂", practiceText("Olá 🙂"))
        assertEquals("a".repeat(118) + "🙂", practiceText("a".repeat(118) + "🙂tail"))
        assertEquals("a".repeat(119), practiceText("a".repeat(119) + "🙂tail"))
        assertEquals("a".repeat(120), practiceText("a".repeat(125)))
    }

    @Test
    fun pointerMovesRelativelyAndNeverLeavesPlate() {
        assertEquals(.75f, practicePosition(.5f, 25f, 100f), 0f)
        assertEquals(1f, practicePosition(.5f, 10000f, 100f), 0f)
        assertEquals(0f, practicePosition(.5f, -10000f, 100f), 0f)
        assertEquals(.5f, practicePosition(.5f, 25f, 0f), 0f)
        assertEquals(.5f, practicePosition(.5f, Float.NaN, 100f), 0f)
    }
}
