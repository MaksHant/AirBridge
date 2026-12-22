package com.shazan.airbridge.connection

import android.content.Context
import com.shazan.airbridge.R

/**
 * Which way a connection is actually carried right now, in words for the screen. The "via" stored with
 * a pairing only says how the two devices were paired once; this asks the live session, so a device
 * paired on Wi-Fi but talking through the relay says "through my server".
 */
object Channel {
    /** The live link kind of a connected peer ("lan", "lanhost", "relay", "nearby", "wfd"), null when not connected. */
    fun kindOf(peerId: String): String? = ConnectionHub.readySession(peerId)?.link?.kind

    fun label(ctx: Context, kind: String?): String? = when (kind) {
        "lan", "lanhost", "wfd" -> ctx.getString(R.string.chan_wifi)
        "relay" -> ctx.getString(R.string.chan_relay)
        "nearby" -> ctx.getString(R.string.chan_nearby)
        else -> null
    }

    /** The live channel of a peer, or null when it is not connected. */
    fun labelOf(ctx: Context, peerId: String): String? = label(ctx, kindOf(peerId))
}
