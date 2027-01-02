package com.bedside.remote

import android.animation.ValueAnimator
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.accessibility.AccessibilityManager
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat

internal data class SystemMotionState(val animations: Boolean, val powerSaving: Boolean)

/** Event-based local system observation; no polling, remote traffic or extra permission. */
@Composable
internal fun rememberSystemMotion(): SystemMotionState {
    val context = LocalContext.current.applicationContext
    val power = remember(context) { context.getSystemService(PowerManager::class.java) }
    val accessibility =
        remember(context) { context.getSystemService(AccessibilityManager::class.java) }
    fun sample() =
        SystemMotionState(
            ValueAnimator.areAnimatorsEnabled() && accessibility?.isTouchExplorationEnabled != true,
            power?.isPowerSaveMode != false,
        )
    var state by remember(context) { mutableStateOf(sample()) }
    DisposableEffect(context) {
        var observerHealthy = false
        fun changed() {
            if (observerHealthy) state = sample()
        }
        val receiver =
            object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) {
                    changed()
                }
            }
        val observer =
            object : ContentObserver(Handler(Looper.getMainLooper())) {
                override fun onChange(selfChange: Boolean) {
                    changed()
                }
            }
        val exploration = AccessibilityManager.TouchExplorationStateChangeListener { changed() }
        val explorationRegistered =
            runCatching {
                    accessibility?.addTouchExplorationStateChangeListener(exploration) == true
                }
                .getOrDefault(false)
        val powerRegistered =
            runCatching {
                    ContextCompat.registerReceiver(
                        context,
                        receiver,
                        IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED),
                        ContextCompat.RECEIVER_NOT_EXPORTED,
                    )
                }
                .isSuccess
        val scaleRegistered =
            runCatching {
                    context.contentResolver.registerContentObserver(
                        Settings.Global.getUriFor(Settings.Global.ANIMATOR_DURATION_SCALE),
                        false,
                        observer,
                    )
                }
                .isSuccess
        observerHealthy = explorationRegistered && powerRegistered && scaleRegistered
        state = if (observerHealthy) sample() else SystemMotionState(false, true)
        onDispose {
            observerHealthy = false
            if (explorationRegistered)
                accessibility?.removeTouchExplorationStateChangeListener(exploration)
            if (powerRegistered) context.unregisterReceiver(receiver)
            if (scaleRegistered) context.contentResolver.unregisterContentObserver(observer)
        }
    }
    return state
}

@Composable
internal fun Modifier.etchedPlate(light: Boolean, connected: Boolean): Modifier {
    val shape = RoundedCornerShape(24.dp)
    val ground = if (light) Color(0xFFE9E6DB) else Color(0xFF101111)
    val rim = if (light) Color(0xFF99917F) else Color(0xFF46413A)
    val line = if (light) Color(0xFF746348) else Color(0xFFE4C691)
    return clip(shape).background(ground).border(1.dp, rim, shape).drawWithCache {
        val center = Offset(size.width * .55f, size.height * .49f)
        val radius = maxOf(size.width, size.height) * .76f
        val wash =
            Brush.radialGradient(
                listOf(if (light) Color(0xFFF9F7EE) else Color(0xFF222222), ground),
                center = center,
                radius = radius.coerceAtLeast(1f),
            )
        val stroke = Stroke(.7.dp.toPx())
        onDrawBehind {
            drawRect(wash)
            rotate(-26f, center) {
                for (index in 1..36) {
                    val x = radius * index / 36f
                    val y = x * .58f
                    drawOval(
                        line.copy(
                            alpha = if (!connected) .045f else if (index % 6 == 0) .16f else .075f
                        ),
                        topLeft = Offset(center.x - x, center.y - y),
                        size = Size(2 * x, 2 * y),
                        style = stroke,
                    )
                }
            }
        }
    }
}

/** Only an isolated local layer moves; the underlying etching and controls remain fixed. */
@Composable
internal fun AmbientReflection(modifier: Modifier = Modifier) {
    BoxWithConstraints(modifier.clip(RoundedCornerShape(24.dp))) {
        val widthPx = with(LocalDensity.current) { maxWidth.toPx() }
        val transition = rememberInfiniteTransition(label = "Ambient reflection")
        val phase =
            transition.animateFloat(
                initialValue = -.35f,
                targetValue = 1.05f,
                animationSpec =
                    infiniteRepeatable(
                        animation = tween(6800, easing = FastOutSlowInEasing),
                        repeatMode = RepeatMode.Reverse,
                    ),
                label = "Reflection travel",
            )
        Box(
            Modifier.width(maxWidth * .30f)
                .fillMaxHeight()
                .graphicsLayer {
                    translationX = phase.value * widthPx
                    rotationZ = -13f
                    alpha = .78f
                }
                .background(
                    Brush.horizontalGradient(
                        listOf(Color.Transparent, Color(0x22E4C691), Color.Transparent)
                    )
                )
        )
    }
}

/** One brief decorative acquisition cue, never a transition of a clickable target. */
@Composable
internal fun AcquisitionCue(identity: String, allowed: Boolean, modifier: Modifier = Modifier) {
    val cue = remember { Animatable(1f) }
    var acquired by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(identity, allowed) {
        if (acquired != identity) {
            acquired = identity
            if (allowed) {
                cue.snapTo(0f)
                cue.animateTo(1f, tween(420, easing = FastOutSlowInEasing))
            } else cue.snapTo(1f)
        } else if (!allowed) cue.snapTo(1f)
    }
    Canvas(
        modifier.graphicsLayer {
            val p = cue.value
            alpha = (1f - p) * .8f
            scaleX = .94f + p * .06f
            scaleY = .94f + p * .06f
        }
    ) {
        val brass = Color(0xFFE4C691)
        val center = Offset(size.width * .5f, size.height * .48f)
        val radius = minOf(size.width, size.height) * .39f
        drawCircle(brass.copy(alpha = .42f), radius, center, style = Stroke(1.dp.toPx()))
        for (i in 0 until 6) {
            val theta = (i * 1.04719755 + .3)
            drawCircle(
                brass.copy(alpha = .8f),
                1.6.dp.toPx(),
                Offset(
                    center.x + (kotlin.math.cos(theta) * radius).toFloat(),
                    center.y + (kotlin.math.sin(theta) * radius).toFloat(),
                ),
            )
        }
    }
}
