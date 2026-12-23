package com.bedside.remote

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

/** Never a remote command target or a browser session identifier. */
enum class DeskFocus {
    SPOTIFY
}

/** An asynchronous result stays bound to its sampled computer during selection changes. */
data class ForegroundHint(val deviceId: String, val app: DeskFocus) {
    fun forSelected(id: String?): DeskFocus? = if (deviceId == id) app else null
}

internal sealed interface FocusRead {
    data class Sample(val app: DeskFocus?) : FocusRead

    data object Retry : FocusRead

    data object Unsupported : FocusRead

    data object Denied : FocusRead
}

internal fun decodeFocus(status: Int, json: String = ""): FocusRead {
    if (status == 404) return FocusRead.Unsupported
    if (status == 401 || status == 403) return FocusRead.Denied
    if (status != 200 || json.toByteArray().size > 4096) return FocusRead.Retry
    val fields = runCatching { WireJson.parseToJsonElement(json) as? JsonObject }.getOrNull()
    if (
        fields == null ||
            fields.keys != setOf("version", "foregroundAppId") ||
            fields["version"] != JsonPrimitive(1)
    )
        return FocusRead.Retry
    return when (fields["foregroundAppId"]) {
        JsonNull -> FocusRead.Sample(null)
        JsonPrimitive("spotify") -> FocusRead.Sample(DeskFocus.SPOTIFY)
        else -> FocusRead.Retry
    }
}

/** Only constructed from the existing pinned WSS client; never contact another endpoint. */
internal suspend fun readFocus(http: OkHttpClient, target: PairedComputer): FocusRead =
    suspendCancellableCoroutine { continuation ->
        val call =
            http.newCall(
                Request.Builder()
                    .url(LocalEndpoint.baseUrl(target.host, target.port) + "/context/v1")
                    .header("Authorization", "Bearer ${target.token}")
                    .header("Cache-Control", "no-store")
                    .build()
            )
        call.timeout().timeout(3, TimeUnit.SECONDS)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(
            object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    continuation.resume(FocusRead.Retry)
                }

                override fun onResponse(call: Call, response: Response) {
                    val result =
                        try {
                            response.use {
                                if (it.code != 200) decodeFocus(it.code)
                                else {
                                    val source = it.body.source()
                                    if (source.request(4097)) FocusRead.Retry
                                    else decodeFocus(it.code, source.readUtf8())
                                }
                            }
                        } catch (_: IOException) {
                            FocusRead.Retry
                        }
                    continuation.resume(result)
                }
            }
        )
    }

/** At most one poll per visible, authenticated socket. Never retain a previous PC's result. */
internal class ForegroundReader(
    private val scope: CoroutineScope,
    private val publish: (DeskFocus?) -> Unit,
    private val sleep: suspend (Long) -> Unit = { delay(it) },
) {
    private var read: (suspend () -> FocusRead)? = null
    private var visible = false
    private var stopped = false
    private var lease = 0L
    private var job: Job? = null

    @Synchronized
    fun attach(reader: suspend () -> FocusRead) {
        if (read != null) return
        read = reader
        start()
    }

    @Synchronized
    fun visibility(value: Boolean) {
        if (visible == value) return
        visible = value
        if (visible) start() else clear()
    }

    @Synchronized
    fun reset() {
        read = null
        stopped = false
        clear()
    }

    private fun clear() {
        lease++
        job?.cancel()
        job = null
        publish(null)
    }

    private fun start() {
        val fetch = read ?: return
        if (!visible || stopped || job != null) return
        val id = ++lease
        job =
            scope.launch(start = CoroutineStart.LAZY) {
                var backoff = 2000L
                while (true) {
                    val result =
                        try {
                            fetch()
                        } catch (cancelled: CancellationException) {
                            throw cancelled
                        } catch (_: IOException) {
                            FocusRead.Retry
                        }
                    val wait =
                        synchronized(this@ForegroundReader) {
                            if (lease != id) return@launch
                            when (result) {
                                is FocusRead.Sample -> {
                                    publish(result.app)
                                    backoff = 2000
                                    1000L
                                }
                                FocusRead.Retry -> {
                                    publish(null)
                                    backoff.also { backoff = minOf(backoff * 2, 8000) }
                                }
                                FocusRead.Denied,
                                FocusRead.Unsupported -> {
                                    publish(null)
                                    stopped = true
                                    return@launch
                                }
                            }
                        }
                    sleep(wait)
                }
            }
        job?.start()
    }
}
