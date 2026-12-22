package com.shazan.airbridge.connection.transport

import android.content.Context
import android.util.Log
import com.shazan.airbridge.connection.ConnectionHub
import com.shazan.airbridge.connection.Identity
import com.shazan.airbridge.connection.pairing.PairStore
import java.net.Socket
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * The simple mode: one switch, no rooms (the same idea as `RelayAuto` on the Mac).
 *
 * While the switch is on, this phone tells the relay it is online at its own id ([Relay.here]) so its
 * paired devices can reach it, and it looks for the paired devices it is the one to dial ([Relay.find]).
 * Only the device with the smaller id dials, so two devices never dial each other at once.
 * Nothing here runs while the switch is off, and nothing happens while the service is not running.
 */
object RelayAuto {
    private const val TAG = "AirBridge.RelayAuto"
    private const val PREFS = "AirBridgePrefs"
    /** The switch in Settings (`relay_on`), next to `relay_address` and `relay_key`. */
    const val PREF_ON = "relay_on"
    private const val PERIOD_MS = 20_000L

    private var timer: ScheduledFuture<*>? = null
    /** True while our own pipe is open: announcing again would close it, so it happens once, then only after it died. */
    @Volatile private var hosting = false
    @Volatile private var hostSock: Socket? = null

    fun isOn(ctx: Context): Boolean =
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(PREF_ON, false)

    /** The switch: save it and start or stop the loop right away. */
    fun setOn(ctx: Context, on: Boolean) {
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(PREF_ON, on).apply()
        if (on) start(ctx) else stop()
    }

    @Synchronized
    fun start(ctx: Context) {
        if (!isOn(ctx)) return
        stop()
        val app = ctx.applicationContext
        timer = ConnectionHub.scheduler.scheduleWithFixedDelay({ tick(app) }, 0L, PERIOD_MS, TimeUnit.MILLISECONDS)
    }

    @Synchronized
    fun stop() {
        timer?.cancel(false)
        timer = null
        closePipe()
    }

    private fun tick(ctx: Context) {
        if (!isOn(ctx) || !ConnectionHub.running) return

        // 1. "I am online at this id": the device that dials us finds us by it.
        if (!hosting) {
            Relay.here(ctx, Identity.id) { room, err ->
                if (room == null) Log.d(TAG, "here: ${err ?: "no answer"}")
                else listen(room)
            }
        }

        // 2. Only the device with the smaller id dials, so two devices never dial each other at once.
        for (p in PairStore.all()) {
            if (p.id >= Identity.id) continue
            if (p.disconnectedBy != null) continue // the user disconnected it on purpose: wait for Connect
            if (ConnectionHub.readySession(p.id) != null) continue
            Relay.find(ctx, p.id) { room, _ -> if (room != null) Relay.dial(room, p.id) }
        }
    }

    /** Our own pipe: whatever dials into it is a peer like any other, so the WebSocket is served here. */
    private fun listen(room: Relay.Room) {
        if (hosting) return
        hosting = true
        Log.i(TAG, "on the relay, waiting for my devices")
        Thread({
            try {
                Relay.serveRoom(room) { sock -> hostSock = sock } // returns when the pipe ends
            } catch (e: Exception) {
                Log.d(TAG, "relay pipe: ${e.message}")
            } finally {
                hosting = false
                hostSock = null
            }
        }, "airbridge-relay-host").apply { isDaemon = true }.start()
    }

    private fun closePipe() {
        try { hostSock?.close() } catch (_: Exception) {}
        hostSock = null
        hosting = false
    }
}
