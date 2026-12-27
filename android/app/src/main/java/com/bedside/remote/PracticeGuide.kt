package com.bedside.remote

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt

/** A local rehearsal. Intentionally receives neither a remote session nor command callbacks. */
@Composable
internal fun PracticeGuide(onClose: () -> Unit) {
    var step by rememberSaveable { mutableIntStateOf(0) }
    var playing by rememberSaveable { mutableStateOf(true) }
    // Local typed text must not be stored in preferences or the saved-instance bundle.
    var draft by remember { mutableStateOf("") }
    var submitted by remember { mutableStateOf("") }
    val focus = LocalFocusManager.current
    val title = listOf("Move the pointer", "Write with your phone", "Control playback")[step]
    val instructions =
        listOf(
            "Slide a finger on the plate. The dot follows.",
            "Type a few words and send them to the practice screen.",
            "Pause or resume the practice player.",
        )
    AlertDialog(
        onDismissRequest = onClose,
        title = {
            Column {
                Text("Practice · ${step + 1} of 3", style = MaterialTheme.typography.labelMedium)
                Text(
                    title,
                    Modifier.semantics {
                        heading()
                        liveRegion = LiveRegionMode.Polite
                    },
                )
            }
        },
        text = {
            Column(
                Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(instructions[step])
                when (step) {
                    0 -> PracticePlate()
                    1 -> {
                        Surface(
                            shape = RoundedCornerShape(14.dp),
                            color = MaterialTheme.colorScheme.surfaceVariant,
                        ) {
                            Box(
                                Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(10.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(
                                    submitted.ifEmpty { "Practice screen" },
                                    Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                                )
                            }
                        }
                        OutlinedTextField(
                            value = draft,
                            onValueChange = { draft = practiceText(it) },
                            label = { Text("Practice text") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        OutlinedButton(
                            onClick = {
                                submitted = draft
                                draft = ""
                                focus.clearFocus()
                            },
                            enabled = draft.isNotBlank(),
                        ) {
                            Text("Send to practice screen")
                        }
                    }
                    else -> {
                        val action =
                            if (playing) "Pause practice player" else "Resume practice player"
                        val state = if (playing) "Playing" else "Paused"
                        FilledTonalButton(
                            onClick = { playing = !playing },
                            modifier =
                                Modifier.fillMaxWidth().heightIn(min = 90.dp).semantics {
                                    contentDescription = action
                                    stateDescription = state
                                },
                            shape = RoundedCornerShape(16.dp),
                        ) {
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                Icon(
                                    if (playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                                    null,
                                )
                                Text(state)
                            }
                        }
                    }
                }
                Text(
                    "Practice only. Nothing is sent to a computer.",
                    style = MaterialTheme.typography.bodySmall,
                )
            }
        },
        dismissButton = { TextButton(onClick = onClose) { Text("Skip") } },
        confirmButton = {
            TextButton(
                onClick = {
                    focus.clearFocus()
                    if (step == 2) onClose() else step++
                }
            ) {
                Text(if (step == 2) "Finish" else "Next")
            }
        },
    )
}

@Composable
private fun PracticePlate() {
    var x by rememberSaveable { mutableFloatStateOf(.5f) }
    var y by rememberSaveable { mutableFloatStateOf(.5f) }
    val accent = MaterialTheme.colorScheme.primary
    val surface = MaterialTheme.colorScheme.surfaceVariant
    Canvas(
        Modifier.fillMaxWidth()
            .height(132.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(surface)
            .semantics {
                contentDescription = "Practice touchpad"
                stateDescription =
                    "Horizontal ${(x * 100).roundToInt()} percent, vertical ${(y * 100).roundToInt()} percent"
                customActions =
                    listOf(
                        CustomAccessibilityAction("Move left") {
                            x = (x - .1f).coerceAtLeast(0f)
                            true
                        },
                        CustomAccessibilityAction("Move right") {
                            x = (x + .1f).coerceAtMost(1f)
                            true
                        },
                        CustomAccessibilityAction("Move up") {
                            y = (y - .1f).coerceAtLeast(0f)
                            true
                        },
                        CustomAccessibilityAction("Move down") {
                            y = (y + .1f).coerceAtMost(1f)
                            true
                        },
                    )
            }
            .pointerInput(Unit) {
                detectDragGestures { event, drag ->
                    event.consume()
                    val margin = 32.dp.toPx()
                    x = practicePosition(x, drag.x, size.width - margin)
                    y = practicePosition(y, drag.y, size.height - margin)
                }
            }
    ) {
        val margin = 16.dp.toPx()
        val spindle = Offset(size.width * .78f, size.height * .38f)
        for (ring in 1..8) {
            drawCircle(
                accent.copy(alpha = .14f),
                ring * 9.dp.toPx(),
                spindle,
                style = Stroke(width = 1.dp.toPx()),
            )
        }
        drawCircle(
            accent,
            7.dp.toPx(),
            Offset(margin + x * (size.width - margin * 2), margin + y * (size.height - margin * 2)),
        )
    }
}
