package com.shazan.airbridge.ui.settings

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.shazan.airbridge.R
import com.shazan.airbridge.app.AirBridgeService
import com.shazan.airbridge.connection.transport.Relay
import com.shazan.airbridge.connection.transport.RelayAuto
import com.shazan.airbridge.ui.theme.AbCard
import com.shazan.airbridge.ui.theme.Dimens
import com.shazan.airbridge.ui.theme.RowDivider
import com.shazan.airbridge.ui.theme.SectionHeader
import com.shazan.airbridge.ui.theme.SwitchRow

/**
 * Settings › "My server": the one switch that puts this phone on the relay, plus its address and key.
 * No rooms and no PINs — paired devices find each other by id ([RelayAuto]). Everything is stored in
 * `AirBridgePrefs` (`relay_on`, `relay_address`, `relay_key`).
 */
@Composable
internal fun RelaySection() {
    val ctx = LocalContext.current
    var on by remember { mutableStateOf(RelayAuto.isOn(ctx)) }
    var address by remember { mutableStateOf(Relay.address(ctx)) }
    var key by remember { mutableStateOf(Relay.key(ctx)) }

    SectionHeader(stringResource(R.string.relay_section))
    AbCard {
        SwitchRow(stringResource(R.string.relay_switch), stringResource(R.string.relay_switch_sub), on, { value ->
            on = value
            RelayAuto.setOn(ctx, value)
            // The relay only works while the service (and with it the network half) runs.
            if (value) AirBridgeService.start(ctx) else AirBridgeService.stopIfIdle(ctx)
        })
        RowDivider()
        Column(Modifier.padding(start = Dimens.md, end = Dimens.md, top = Dimens.sm, bottom = Dimens.md)) {
            OutlinedTextField(
                value = address,
                onValueChange = { address = it.trim(); Relay.setAddress(ctx, address) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
                label = { Text(stringResource(R.string.relay_address)) },
                placeholder = { Text(stringResource(R.string.relay_address_hint)) },
            )
            Spacer(Modifier.height(Dimens.sm))
            OutlinedTextField(
                value = key,
                onValueChange = { key = it.trim(); Relay.setKey(ctx, key) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
                label = { Text(stringResource(R.string.relay_key)) },
            )
        }
    }
}
