package com.bedside.remote

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

private val navigation =
    listOf(
        "escape" to "Esc",
        "tab" to "Tab",
        "space" to "Space",
        "enter" to "Enter",
        "backspace" to "Backspace",
        "delete" to "Delete",
        "insert" to "Insert",
        "lineHome" to "Home",
        "end" to "End",
        "pageUp" to "Page up",
        "pageDown" to "Page down",
        "left" to "Left",
        "up" to "Up",
        "down" to "Down",
        "right" to "Right",
        "start" to "Start",
        "menu" to "Menu",
        "capsLock" to "Caps lock",
        "printScreen" to "Print screen",
        "scrollLock" to "Scroll lock",
        "pause" to "Pause",
    )
internal val basicKeys =
    setOf("enter", "escape", "space", "tab", "backspace", "up", "left", "right", "down", "start")
private val banks =
    linkedMapOf(
        "Navigation" to navigation,
        "Function" to (1..24).map { "f$it" to "F$it" },
        "Letters" to "abcdefghijklmnopqrstuvwxyz0123456789".map { it.toString() to it.uppercase() },
        "Number pad" to
            (listOf(7, 8, 9, 4, 5, 6, 1, 2, 3, 0).map { "num$it" to "Num $it" } +
                listOf(
                    "numLock" to "Num lock",
                    "numDecimal" to "Decimal",
                    "numDivide" to "Divide",
                    "numMultiply" to "Multiply",
                    "numSubtract" to "Minus",
                    "numAdd" to "Plus",
                    "numEnter" to "Num enter",
                )),
        "Symbols" to
            listOf(
                "semicolon" to ";",
                "equals" to "=",
                "comma" to ",",
                "minus" to "-",
                "period" to ".",
                "slash" to "/",
                "grave" to "\u0060",
                "bracketLeft" to "[",
                "backslash" to "\\",
                "bracketRight" to "]",
                "quote" to "'",
                "intlBackslash" to "ISO extra",
            ),
    )
private val modifiers = listOf("ctrl" to "Ctrl", "alt" to "Alt", "shift" to "Shift", "win" to "Win")

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun KeyboardDialog(state: AppState, actions: RemoteActions, onDismiss: () -> Unit) {
    val device = state.selectedId
    var draft by remember(device) { mutableStateOf(PlateDraft()) }
    var mode by rememberSaveable { mutableStateOf(false) }
    var bank by rememberSaveable { mutableStateOf("Navigation") }
    var menu by remember { mutableStateOf(false) }
    // A latch lives on this phone only, never on a remote PC or across reconnects.
    var armed by
        remember(state.selectedId, state.connected, mode, state.catalog.controls) {
            mutableStateOf(emptySet<String>())
        }
    LaunchedEffect(state.acceptedTextId) { draft = draft.accepted(state.acceptedTextId) }
    val ready = state.connected && !state.textPending
    val advanced = "keyStudio" in state.catalog.controls

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        Column(
            Modifier.fillMaxWidth()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text("Keyboard", style = MaterialTheme.typography.headlineMedium)
                TextButton(onClick = onDismiss) { Text("Done") }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(!mode, { mode = false }, { Text("Write text") })
                FilterChip(mode, { mode = true }, { Text("PC keys") })
            }
            state.error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            if (!mode) {
                Text(
                    "Focus a text field on the PC. Compose here, then send.",
                    style = MaterialTheme.typography.bodyMedium,
                )
                OutlinedTextField(
                    draft.text,
                    { draft = draft.edit(it) },
                    label = { Text("Text to send") },
                    minLines = 2,
                    maxLines = 5,
                    modifier = Modifier.fillMaxWidth(),
                    enabled = state.connected && device != null,
                    supportingText = { Text("${draft.text.length} / 4096") },
                    isError = draft.text.length > 4096,
                )
                Button(
                    {
                        device?.let {
                            draft = draft.submitted(actions.textForComputer(it, draft.text))
                        }
                    },
                    enabled = ready && device != null && draft.valid,
                ) {
                    Text(if (state.textPending) "Sending…" else "Send text")
                }
                HorizontalDivider()
                KeyRows(
                    navigation.filter {
                        it.first in setOf("enter", "escape", "backspace", "tab", "space")
                    },
                    ready,
                    actions.key,
                )
            } else {
                if (advanced) {
                    Text(
                        "Select modifiers, then tap a key. They release together after one press.",
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        modifiers.forEach { (id, label) ->
                            FilterChip(
                                id in armed,
                                { armed = if (id in armed) armed - id else armed + id },
                                { Text(label) },
                                enabled = ready,
                            )
                        }
                    }
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Box {
                            OutlinedButton({ menu = true }) { Text("Keys: $bank") }
                            DropdownMenu(menu, { menu = false }) {
                                banks.keys.forEach { name ->
                                    DropdownMenuItem(
                                        text = { Text(name) },
                                        onClick = {
                                            bank = name
                                            menu = false
                                        },
                                    )
                                }
                            }
                        }
                        var shortcutsOpen by remember { mutableStateOf(false) }
                        Box {
                            OutlinedButton({ shortcutsOpen = true }, enabled = ready) {
                                Text("Edit shortcuts")
                            }
                            DropdownMenu(shortcutsOpen, { shortcutsOpen = false }) {
                                listOf(
                                        "c" to "Copy",
                                        "v" to "Paste",
                                        "x" to "Cut",
                                        "z" to "Undo",
                                        "a" to "Select all",
                                    )
                                    .forEach { (key, label) ->
                                        DropdownMenuItem(
                                            text = { Text(label) },
                                            onClick = {
                                                shortcutsOpen = false
                                                armed = emptySet()
                                                actions.stroke(key, listOf("ctrl"))
                                            },
                                        )
                                    }
                            }
                        }
                    }
                } else {
                    Text(
                        "Update the Windows agent for shortcuts, function keys and number pad.",
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
                KeyRows(
                    if (advanced) banks.getValue(bank)
                    else navigation.filter { it.first in basicKeys },
                    ready,
                ) { code ->
                    if (advanced) {
                        val chord = modifiers.map { it.first }.filter { it in armed }
                        armed = emptySet()
                        actions.stroke(code, chord)
                    } else actions.key(if (code == "start") "home" else code)
                }
                if (advanced && bank == "Symbols")
                    Text(
                        "Positions follow the Windows keyboard layout. For an exact character, use Write text."
                    )
            }
            Spacer(Modifier.height(18.dp))
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun KeyRows(keys: List<Pair<String, String>>, ready: Boolean, send: (String) -> Unit) {
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        keys.forEach { (id, label) ->
            OutlinedButton(
                onClick = { send(id) },
                enabled = ready,
                contentPadding = PaddingValues(horizontal = 14.dp),
            ) {
                Text(label)
            }
        }
    }
}
