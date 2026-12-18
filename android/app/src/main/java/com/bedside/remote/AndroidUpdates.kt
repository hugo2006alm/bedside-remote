package com.bedside.remote

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request

internal object AndroidUpdates {
    internal data class Release(val tag: String) {
        val page = "https://github.com/hugo2006alm/bedside-remote/releases/tag/$tag"
    }

    @Serializable
    internal data class Candidate(
        val tag_name: String,
        val draft: Boolean,
        val assets: List<Asset>,
    )

    @Serializable
    internal data class Asset(val name: String, val state: String, val digest: String? = null)

    private val syntax =
        Regex(
            "(0|[1-9][0-9]{0,8})\\.(0|[1-9][0-9]{0,8})\\.(0|[1-9][0-9]{0,8})(?:-(alpha|beta)\\.([1-9][0-9]{0,8}))?"
        )
    private val digest = Regex("sha256:[a-f0-9]{64}")
    private val json = Json { ignoreUnknownKeys = true }
    private val client =
        OkHttpClient.Builder()
            .followRedirects(false)
            .followSslRedirects(false)
            .callTimeout(8, TimeUnit.SECONDS)
            .build()

    suspend fun check(): Release? =
        withContext(Dispatchers.IO) {
            val request =
                Request.Builder()
                    .url(
                        "https://api.github.com/repos/hugo2006alm/bedside-remote/releases?per_page=6"
                    )
                    .header("Accept", "application/vnd.github+json")
                    .header("User-Agent", "BedsideRemote")
                    .build()
            client.newCall(request).execute().use { reply ->
                if (reply.code != 200) throw IOException("Official release check failed.")
                val source = reply.body.source()
                if (source.request(256L * 1024 + 1))
                    throw IOException("Release index is too large.")
                select(
                    json.decodeFromString<List<Candidate>>(source.readUtf8()),
                    BuildConfig.VERSION_NAME,
                )
            }
        }

    internal fun select(candidates: List<Candidate>, installed: String): Release? {
        var best = numbers(installed) ?: error("Invalid installed version.")
        require(candidates.size <= 6)
        var found: Release? = null
        for (candidate in candidates) {
            val tag = candidate.tag_name
            if (candidate.draft || !tag.startsWith('v') || candidate.assets.size > 40) continue
            val order = numbers(tag.drop(1)) ?: continue
            val cmp = order.zip(best).map { (a, b) -> a.compareTo(b) }.firstOrNull { it != 0 } ?: 0
            if (cmp <= 0) continue
            val files =
                candidate.assets
                    .filter { it.state == "uploaded" && it.digest?.matches(digest) == true }
                    .map { it.name }
            if ("bedside-remote-android-$tag.apk" !in files || "SHA256SUMS.txt" !in files) continue
            best = order
            found = Release(tag)
        }
        // Never initiate package installs from an index response. Android verifies the app signer.
        return found
    }

    private fun numbers(version: String): List<Int>? =
        syntax.matchEntire(version)?.destructured?.let { (a, b, c, channel, count) ->
            listOf(
                a.toInt(),
                b.toInt(),
                c.toInt(),
                when (channel) {
                    "alpha" -> 0
                    "beta" -> 1
                    else -> 2
                },
                count.toIntOrNull() ?: 0,
            )
        }
}
