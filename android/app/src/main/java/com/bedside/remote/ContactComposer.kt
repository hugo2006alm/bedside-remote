package com.bedside.remote

import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp

@Composable
internal fun ContactComposer(
    draft: PlateDraft,
    targetName: String?,
    pending: Boolean,
    onEdit: (String) -> Unit,
    onSend: () -> Unit,
) {
    val requester = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        OutlinedTextField(
            draft.text,
            onEdit,
            modifier = Modifier.weight(1f).focusRequester(requester).testTag("plate-draft"),
            label = { Text(targetName?.let { "Text for $it" } ?: "Text to send") },
            maxLines = 2,
            isError = draft.text.length > 4096,
            supportingText =
                if (draft.text.length > 4096) {
                    { Text("Send up to 4096 UTF-16 units at once.") }
                } else null,
        )
        IconButton(onClick = onSend, enabled = draft.valid && !pending) {
            Icon(
                Icons.Rounded.ArrowUpward,
                if (pending) "Waiting for computer" else "Send text to computer",
            )
        }
    }
    LaunchedEffect(Unit) {
        requester.requestFocus()
        keyboard?.show()
    }
}
