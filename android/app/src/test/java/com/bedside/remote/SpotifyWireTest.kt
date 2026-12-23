package com.bedside.remote

import org.junit.Assert.*
import org.junit.Test

class SpotifyWireTest {
    private val route = "12345678-1234-1234-1234-123456789abc"
    private val body =
        """{"version":1,"target":{"routeId":"$route","playback":{"title":"Synthetic track","artist":"Synthetic artist","paused":true,"capabilities":["playPause","previous","next","seek"],"timeline":{"position":20,"duration":100,"min":10,"max":90}}}}"""

    @Test
    fun exactEnvelopeAndCapabilities() {
        val player = (decodeSpotifyTarget(200, body) as SpotifyRead.Sample).target!!
        assertEquals(route, player.routeId)
        assertTrue(player.playback.admits("playPause", null))
        assertTrue(player.playback.admits("seek", 10.0))
        assertTrue(player.playback.admits("seek", 90.0))
        assertFalse(player.playback.admits("seek", 9.99))
        assertFalse(player.playback.admits("seek", 100.0))
        assertFalse(player.playback.admits("seek", Double.NaN))
        assertFalse(player.playback.admits("next", 20.0))
        assertFalse(player.playback.admits("shuffle", null))
        assertEquals(
            SpotifyRead.Sample(null),
            decodeSpotifyTarget(200, """{"version":1,"target":null}"""),
        )
    }

    @Test
    fun malformedResponsesAndTerminalStatuses() {
        listOf(
                body.replace(route, route.uppercase()),
                body.replace(route, "00000000-0000-0000-0000-000000000000"),
                body.replace(""""seek"""", """"seek","seek""""),
                body.replace(""""seek"""", """"repeat""""),
                body.replace(""""max":90""", """"max":110"""),
                body.replace(""""paused":true""", """"paused":"true""""),
                body.replace(""""position":20""", """"position":true"""),
                body.replace(""""min":10""", """"min":90"""),
                body.replace(
                    """"title":"Synthetic track"""",
                    """"title":"Synthetic track","sessionId":"raw"""",
                ),
                body.replace(
                    """"timeline":{"position":20,"duration":100,"min":10,"max":90}""",
                    """"timeline":null""",
                ),
                "{}",
                body + " ".repeat(4096),
            )
            .forEach { assertEquals(it, SpotifyRead.Retry, decodeSpotifyTarget(200, it)) }
        listOf(401, 403, 404).forEach { assertEquals(SpotifyRead.Denied, decodeSpotifyTarget(it)) }
        listOf(302, 500).forEach { assertEquals(SpotifyRead.Retry, decodeSpotifyTarget(it)) }
    }

    @Test
    fun optionalTimelineDoesNotInventCapabilities() {
        val input =
            body
                .replace(""""playPause","previous","next","seek"""", """"playPause"""")
                .replace(
                    """"timeline":{"position":20,"duration":100,"min":10,"max":90}""",
                    """"timeline":null""",
                )
        val playback = (decodeSpotifyTarget(200, input) as SpotifyRead.Sample).target!!.playback
        assertNull(playback.timeline)
        assertTrue(playback.admits("playPause", null))
        assertFalse(playback.admits("next", null))
        assertFalse(playback.admits("seek", 20.0))
    }

    @Test
    fun gestureRevokedOnComputerVisibilityOrRevisionChanges() {
        val a = SpotifyBinding("1", "A", route)
        val b = SpotifyBinding("2", "A", route)
        assertTrue(a.admits(a, "A", true, true))
        assertFalse(a.admits(b, "A", true, true))
        assertFalse(a.admits(a, "B", true, true))
        assertFalse(a.admits(a, "A", false, true))
        assertFalse(a.admits(a, "A", true, false))
        assertFalse(a.admits(null, "A", true, true))
    }

    @Test
    fun autoFollowRespectsManualPinInteractionAndDisconnect() {
        val universal = ContextRemoteSurface.UNIVERSAL
        val spotify = ContextRemoteSurface.SPOTIFY
        val browser = ContextRemoteSurface.BROWSER
        assertEquals(spotify, spotifyFollowSurface(universal, true, true, false, true))
        assertEquals(universal, spotifyFollowSurface(universal, true, true, true, true))
        assertEquals(spotify, spotifyFollowSurface(spotify, true, false, true, true))
        assertEquals(universal, spotifyFollowSurface(spotify, true, false, false, true))
        assertEquals(browser, spotifyFollowSurface(browser, false, true, false, true))
        assertEquals(spotify, spotifyFollowSurface(spotify, false, false, false, true))
        assertEquals(universal, spotifyFollowSurface(spotify, false, true, true, false))
    }
}
