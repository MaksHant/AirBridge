package com.shazan.airbridge.ui.pairing

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.shazan.airbridge.connection.transport.Relay
import com.shazan.airbridge.ui.theme.Dimens

/**
 * "Over the internet": a room on a relay server. Creating it makes this phone the host (a computer
 * joins and can then see its screen); joining makes this phone the client.
 */
@Composable
internal fun RelayDialog(onDismiss: () -> Unit) {
    val ctx = LocalContext.current
    var address by rememberSaveable { mutableStateOf(Relay.address(ctx)) }
    var room by rememberSaveable { mutableStateOf("") }
    var pin by rememberSaveable { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var status by remember { mutableStateOf<String?>(null) }
    val ready = !busy && room.isNotBlank() && pin.length == 6

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Connect over the internet") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(Dimens.sm)) {
                Text("The address of your relay server.", style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                OutlinedTextField(value = address, onValueChange = { address = it; Relay.setAddress(ctx, it) },
                    singleLine = true, placeholder = { Text("https://relay.example.com") })
                OutlinedTextField(value = room, onValueChange = { room = it }, singleLine = true,
                    placeholder = { Text("Room name") })
                OutlinedTextField(value = pin,
                    onValueChange = { pin = it.filter { c -> c.isDigit() }.take(6) },
                    singleLine = true, placeholder = { Text("6-digit PIN") })
                status?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
            }
        },
        confirmButton = {
            Row(horizontalArrangement = Arrangement.spacedBy(Dimens.sm)) {
                TextButton(enabled = ready, onClick = {
                    busy = true
                    status = "Creating the room…"
                    Relay.host(ctx, room.trim(), pin) { r, err ->
                        busy = false
                        status = if (r != null)
                            "Room " + r.name + " is open. Its PIN is " + pin + " — join it on the computer."
                        else err
                    }
                }) { Text("Create room") }
                TextButton(enabled = ready, onClick = {
                    busy = true
                    status = "Joining…"
                    Relay.joinRoom(ctx, room.trim(), pin) { r, err ->
                        if (r == null) {
                            busy = false
                            status = err
                        } else {
                            Relay.dial(r)
                            busy = false
                            status = "Connecting… both devices should show the same 6 digits."
                        }
                    }
                }) { Text("Join") }
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}
