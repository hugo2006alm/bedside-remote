package com.bedside.remote

import org.junit.Assert.*
import org.junit.Test

class PlateDraftTest {
    @Test
    fun onlyMatchingAckClearsDraft() {
        val sent = PlateDraft().edit("Olá").submitted("a")
        assertEquals("Olá", sent.accepted("b").text)
        assertEquals("Olá", sent.accepted(null).text)
        assertEquals("", sent.accepted("a").text)
    }

    @Test
    fun staleAckPreservesEvenIdenticalRetypedText() {
        val draft = PlateDraft().edit("ok").submitted("a").edit("ok!").edit("ok")
        assertEquals("ok", draft.accepted("a").text)
    }

    @Test
    fun failedSendDoesNotClearDraftAndNewSendMatchesNewId() {
        val sent = PlateDraft().edit("again").submitted(null)
        assertEquals("again", sent.accepted(null).text)
        val new = sent.submitted("b")
        assertEquals("again", new.accepted("a").text)
        assertEquals("", new.accepted("b").text)
    }

    @Test
    fun utf16BoundMatchesAgent() {
        assertFalse(PlateDraft().valid)
        val maximum = "🎸".repeat(2048)
        assertTrue(PlateDraft().edit(maximum).valid)
        assertFalse(PlateDraft().edit(maximum + "!").valid)
    }
}
