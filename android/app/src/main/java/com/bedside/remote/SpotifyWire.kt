package com.bedside.remote

import java.util.UUID
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull

@Serializable
data class SpotifyTimeline(
    val position: Double,
    val duration: Double,
    val min: Double,
    val max: Double,
) {
    val valid: Boolean
        get() =
            listOf(position, duration, min, max).all { it.isFinite() } &&
                duration > 0 &&
                duration <= 604800 &&
                position in 0.0..duration &&
                min >= 0 &&
                max <= duration &&
                max > min

    fun contains(value: Double): Boolean = valid && value.isFinite() && value in min..max
}

@Serializable
data class SpotifyPlayback(
    val title: String,
    val artist: String,
    val paused: Boolean,
    val capabilities: List<String>,
    val timeline: SpotifyTimeline? = null,
) {
    val valid: Boolean
        get() =
            title.length <= 128 &&
                artist.length <= 128 &&
                title.none { it.isISOControl() } &&
                artist.none { it.isISOControl() } &&
                capabilities.size in 1..4 &&
                capabilities.distinct().size == capabilities.size &&
                capabilities.all { it in setOf("playPause", "previous", "next", "seek") } &&
                (timeline == null || timeline.valid) &&
                ("seek" !in capabilities || timeline?.valid == true)

    fun admits(command: String, position: Double?): Boolean =
        valid &&
            command in capabilities &&
            if (command == "seek") position != null && timeline?.contains(position) == true
            else position == null
}

@Serializable data class SpotifyTarget(val routeId: String, val playback: SpotifyPlayback)

internal sealed interface SpotifyRead {
    data class Sample(val target: SpotifyTarget?) : SpotifyRead

    data object Retry : SpotifyRead

    data object Denied : SpotifyRead
}

internal fun decodeSpotifyTarget(status: Int, json: String = ""): SpotifyRead {
    if (status in setOf(401, 403, 404)) return SpotifyRead.Denied
    if (status != 200 || json.toByteArray().size > 4096) return SpotifyRead.Retry
    return runCatching {
            val fields = WireJson.parseToJsonElement(json) as JsonObject
            require(
                fields.keys == setOf("version", "target") && fields["version"] == JsonPrimitive(1)
            )
            if (fields["target"] == JsonNull) return SpotifyRead.Sample(null)
            val target = fields["target"] as JsonObject
            require(target.keys == setOf("routeId", "playback"))
            val route = target["routeId"] as JsonPrimitive
            require(
                route.isString &&
                    UUID.fromString(route.content).toString() == route.content &&
                    route.content != "00000000-0000-0000-0000-000000000000"
            )
            val playback = target["playback"] as JsonObject
            require(playback.keys == setOf("title", "artist", "paused", "capabilities", "timeline"))
            require(
                listOf("title", "artist").all { (playback[it] as? JsonPrimitive)?.isString == true }
            )
            val paused = playback["paused"] as JsonPrimitive
            require(!paused.isString && paused.content in setOf("true", "false"))
            require(
                (playback["capabilities"] as JsonArray).all { it is JsonPrimitive && it.isString }
            )
            if (playback["timeline"] != JsonNull) {
                val timeline = playback["timeline"] as JsonObject
                require(timeline.keys == setOf("position", "duration", "min", "max"))
                require(
                    timeline.values.all {
                        it is JsonPrimitive && !it.isString && it.doubleOrNull?.isFinite() == true
                    }
                )
            }
            val value = WireJson.decodeFromString<SpotifyTarget>(target.toString())
            require(value.playback.valid)
            SpotifyRead.Sample(value)
        }
        .getOrElse { SpotifyRead.Retry }
}

/** A local render/gesture token bound to the exact paired computer and opaque route. */
data class SpotifyBinding(val revision: String, val deviceId: String, val routeId: String) {
    fun admits(
        current: SpotifyBinding?,
        selectedDevice: String?,
        fresh: Boolean,
        visibleAndConnected: Boolean,
    ): Boolean = visibleAndConnected && fresh && current == this && deviceId == selectedDevice
}

data class SpotifyControlState(
    val binding: SpotifyBinding? = null,
    val playback: SpotifyPlayback? = null,
)

enum class ContextRemoteSurface {
    UNIVERSAL,
    BROWSER,
    SPOTIFY,
}

internal fun spotifyFollowSurface(
    current: ContextRemoteSurface,
    following: Boolean,
    verifiedSpotify: Boolean,
    blocked: Boolean,
    connected: Boolean,
): ContextRemoteSurface =
    if (!connected) ContextRemoteSurface.UNIVERSAL
    else if (!following || blocked) current
    else if (verifiedSpotify) ContextRemoteSurface.SPOTIFY else ContextRemoteSurface.UNIVERSAL
