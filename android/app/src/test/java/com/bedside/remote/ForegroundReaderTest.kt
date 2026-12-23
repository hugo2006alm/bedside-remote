package com.bedside.remote

import kotlin.coroutines.Continuation
import kotlin.coroutines.resume
import kotlin.coroutines.suspendCoroutine
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.Assert.*
import org.junit.Test

class ForegroundReaderTest {
    @Test
    fun queuedUiValueCannotBePresentedForAnotherSelection() {
        val hint = ForegroundHint("old-desk", DeskFocus.SPOTIFY)
        assertEquals(DeskFocus.SPOTIFY, hint.forSelected("old-desk"))
        assertNull(hint.forSelected("other-desk"))
        assertNull(hint.forSelected(null))
    }

    @Test
    fun exactSchemaAndTerminalStates() {
        assertEquals(
            FocusRead.Sample(DeskFocus.SPOTIFY),
            decodeFocus(200, """{"version":1,"foregroundAppId":"spotify"}"""),
        )
        assertEquals(
            FocusRead.Sample(null),
            decodeFocus(200, """{"foregroundAppId":null,"version":1}"""),
        )
        listOf(
                """{}""",
                """{"version":"1","foregroundAppId":"spotify"}""",
                """{"version":1,"foregroundAppId":"youtube"}""",
                """{"version":1,"foregroundAppId":"spotify","title":"private"}""",
                """{"version":2,"foregroundAppId":null}""",
                """{"version":1,"foregroundAppId":false}""",
                " ".repeat(4097),
                "[]",
            )
            .forEach { assertEquals(FocusRead.Retry, decodeFocus(200, it)) }
        assertEquals(FocusRead.Unsupported, decodeFocus(404))
        assertEquals(FocusRead.Denied, decodeFocus(401))
        assertEquals(FocusRead.Denied, decodeFocus(403))
        assertEquals(FocusRead.Retry, decodeFocus(302))
    }

    @Test
    fun noRequestUntilVisibleAndStateReceivedAndNoStaleResponseAcrossPCs() {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val seen = mutableListOf<DeskFocus?>()
        lateinit var old: Continuation<FocusRead>
        var calls = 0
        val reader = ForegroundReader(scope, { seen.add(it) })
        try {
            reader.attach {
                calls++
                suspendCoroutine { old = it }
            }
            assertEquals(0, calls)
            reader.visibility(true)
            reader.attach { error("Repeated WSS state must not start another poll") }
            assertEquals(1, calls)
            reader.reset()
            reader.attach { FocusRead.Unsupported }
            val afterSwitch = seen.toList()
            old.resume(FocusRead.Sample(DeskFocus.SPOTIFY))
            assertEquals(afterSwitch, seen)
            assertFalse(seen.contains(DeskFocus.SPOTIFY))
        } finally {
            reader.reset()
            scope.cancel()
        }
    }

    @Test
    fun sampleBackoffExpiryAndTerminalStopsUntilNewSocket() {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val seen = mutableListOf<DeskFocus?>()
        val waits = mutableListOf<Long>()
        val replies =
            listOf(
                    FocusRead.Sample(DeskFocus.SPOTIFY),
                    FocusRead.Retry,
                    FocusRead.Retry,
                    FocusRead.Retry,
                    FocusRead.Retry,
                    FocusRead.Sample(null),
                    FocusRead.Retry,
                    FocusRead.Denied,
                )
                .iterator()
        var calls = 0
        val reader = ForegroundReader(scope, { seen.add(it) }, { waits.add(it) })
        try {
            reader.visibility(true)
            assertEquals(0, calls)
            reader.attach {
                calls++
                replies.next()
            }
            assertEquals(listOf(1000L, 2000L, 4000L, 8000L, 8000L, 1000L, 2000L), waits)
            assertEquals(listOf(DeskFocus.SPOTIFY) + List(7) { null }, seen)
            reader.visibility(false)
            reader.visibility(true)
            assertEquals(8, calls)
            reader.reset()
            reader.attach {
                calls++
                FocusRead.Unsupported
            }
            assertEquals(9, calls)
        } finally {
            reader.reset()
            scope.cancel()
        }
    }

    @Test
    fun hidingWhileHttpIsInFlightDiscardsItsCompletion() {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val seen = mutableListOf<DeskFocus?>()
        var calls = 0
        lateinit var complete: Continuation<FocusRead>
        val reader = ForegroundReader(scope, { seen.add(it) })
        try {
            reader.visibility(true)
            reader.attach {
                calls++
                suspendCoroutine { complete = it }
            }
            reader.visibility(false)
            complete.resume(FocusRead.Sample(DeskFocus.SPOTIFY))
            assertEquals(listOf<DeskFocus?>(null), seen)
            reader.visibility(true)
            assertEquals(2, calls)
            complete.resume(FocusRead.Unsupported)
        } finally {
            reader.reset()
            scope.cancel()
        }
    }
}
