package com.shazan.airbridge.ui.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.shazan.airbridge.R
import com.shazan.airbridge.app.AirBridgeService
import com.shazan.airbridge.connection.transport.Relay
import com.shazan.airbridge.connection.transport.RelayAuto
import com.shazan.airbridge.connection.transport.RelayState
import com.shazan.airbridge.ui.theme.AbCard
import com.shazan.airbridge.ui.theme.Dimens
import com.shazan.airbridge.ui.theme.InfoRow
import com.shazan.airbridge.ui.theme.RowDivider
import com.shazan.airbridge.ui.theme.SectionHeader
import com.shazan.airbridge.ui.theme.SwitchRow

/**
 * Settings › "My server", in the simple shape: one switch, its status, and one line that says which
 * server is set. The address and the key live in a dialog of their own ([RelayServerDialog]), which
 * opens by itself the first time the switch is turned on - nothing to type out in the open.
 */
@Composable
internal fun RelaySection() {
    val ctx = LocalContext.current
    var on by remember { mutableStateOf(RelayAuto.isOn(ctx)) }
    var address by remember { mutableStateOf(Relay.address(ctx)) }
    var ask by remember { mutableStateOf(false) }
    val state by RelayAuto.state.collectAsState()
    val error by RelayAuto.lastError.collectAsState()

    SectionHeader(stringResource(R.string.relay_section))
    AbCard {
        SwitchRow(
            stringResource(R.string.relay_switch),
            stringResource(R.string.relay_switch_sub),
            on,
            { value ->
                // First time ever: ask for the server right here instead of switching on nothing.
                if (value && Relay.address(ctx).isBlank()) ask = true
                else {
                    on = value
                    RelayAuto.setOn(ctx, value)
                    // The relay only works while the service (and with it the network half) runs.
                    if (value) AirBridgeService.start(ctx) else AirBridgeService.stopIfIdle(ctx)
                }
            },
        )
        if (on) {
            val line = when (state) {
                RelayState.CONNECTING, RelayState.OFF -> stringResource(R.string.relay_state_connecting)
                RelayState.WAITING -> stringResource(R.string.relay_state_waiting)
                RelayState.ERROR -> stringResource(R.string.relay_state_error, error ?: "")
            }
            RowDivider()
            Text(
                line,
                style = MaterialTheme.typography.bodySmall,
                color = if (state == RelayState.ERROR) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = Dimens.md, vertical = Dimens.sm),
            )
        }
        RowDivider()
        val host = address.trim().removePrefix("https://").removePrefix("http://").trimEnd('/')
        InfoRow(
            title = stringResource(R.string.relay_address),
            subtitle = host.ifBlank { stringResource(R.string.relay_server_not_set) },
            trailing = {
                TextButton(onClick = { ask = true }, modifier = Modifier.height(Dimens.touch)) {
                    Text(stringResource(if (address.isBlank()) R.string.relay_set_up else R.string.relay_edit))
                }
            },
        )
    }

    if (ask) RelayServerDialog(
        onDismiss = { ask = false },
        onSaved = {
            ask = false
            address = Relay.address(ctx)
            on = true
            RelayAuto.setOn(ctx, true)
            AirBridgeService.start(ctx)
        },
    )
}

/** The server itself: its address, its key, and one button that says whether they work. */
@Composable
private fun RelayServerDialog(onDismiss: () -> Unit, onSaved: () -> Unit) {
    val ctx = LocalContext.current
    var address by remember { mutableStateOf(Relay.address(ctx)) }
    var key by remember { mutableStateOf(Relay.key(ctx)) }
    var checking by remember { mutableStateOf(false) }
    var result by remember { mutableStateOf<String?>(null) }
    var resultOk by remember { mutableStateOf(false) }

    fun check() {
        checking = true
        result = null
        RelayAuto.check(address, key) { err ->
            checking = false
            resultOk = err == null
            result = when (err) {
                null -> ctx.getString(R.string.relay_check_ok)
                "bad_key" -> ctx.getString(R.string.relay_check_bad_key)
                else -> ctx.getString(R.string.relay_check_failed, err)
            }
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.relay_dialog_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(Dimens.sm)) {
                OutlinedTextField(
                    value = address,
                    onValueChange = { address = it.trim(); result = null },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                    label = { Text(stringResource(R.string.relay_address)) },
                    placeholder = { Text(stringResource(R.string.relay_address_hint)) },
                )
                OutlinedTextField(
                    value = key,
                    onValueChange = { key = it.trim(); result = null },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                    label = { Text(stringResource(R.string.relay_key)) },
                )
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton(enabled = !checking && address.isNotBlank(), onClick = { check() }) {
                        Text(stringResource(if (checking) R.string.relay_checking else R.string.relay_check))
                    }
                    result?.let {
                        Spacer(Modifier.width(Dimens.sm))
                        Text(
                            it,
                            style = MaterialTheme.typography.bodySmall,
                            color = if (resultOk) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.error,
                        )
                    }
                }
            }
        },
        confirmButton = {
            TextButton(enabled = address.isNotBlank(), onClick = {
                Relay.setAddress(ctx, address)
                Relay.setKey(ctx, key)
                onSaved()
            }) { Text(stringResource(R.string.save)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}
