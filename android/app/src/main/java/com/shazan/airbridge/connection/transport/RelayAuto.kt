package com.shazan.airbridge.connection.transport

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.shazan.airbridge.connection.ConnectionHub
import com.shazan.airbridge.connection.Identity
import com.shazan.airbridge.connection.discovery.Discovery
import com.shazan.airbridge.connection.pairing.PairStore
import java.net.Socket
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import okhttp3.OkHttpClient
import okhttp3.Request

/** What the "my server" switch is doing right now, for the line under it in Settings. */
enum class RelayState { OFF, CONNECTING, WAITING, ERROR }

/**
 * The simple mode: one switch, no rooms (the same idea as `RelayAuto` on the Mac).
 *
 * While the switch is on, this phone tells the relay it is online at its own id ([Relay.here]) so its
 * paired devices can reach it, and it looks for the paired devices it is the one to dial ([Relay.find]).
 *
 * The relay is the second road, never the first:
 *  - the addresses of this network are swept for every paired device that is not connected, whatever the ids
 *    are (a local dial is harmless: two sessions never fight, the newer one replaces the older one). An office
 *    Wi-Fi and a phone's own hotspot drop the mDNS announcements, while a direct connection works there;
 *  - only a device that is not on this network goes through the server, and only from the side with the
 *    smaller id, so two devices never dial each other through the relay at once;
 *  - a device reached through the relay is taken over by Wi-Fi as soon as it answers.
 * With a VPN on the phone the local network is not looked at at all (a tunnel blackholes it, and 254 dead
 * addresses in a row only burn battery): the server is used straight away.
 * Nothing here runs while the switch is off, or while the service is not running.
 */
object RelayAuto {
    private const val TAG = "AirBridge.RelayAuto"
    private const val PREFS = "AirBridgePrefs"
    /** The switch in Settings (`relay_on`), next to `relay_address` and `relay_key`. */
    const val PREF_ON = "relay_on"
    private const val PERIOD_MS = 20_000L
    /** While the service is still coming up (or was just stopped) look again soon, not in 20 s. */
    private const val RETRY_MS = 2_000L

    private var timer: ScheduledFuture<*>? = null
    /** True while our own pipe is open: announcing again would close it, so it happens once, then only after it died. */
    @Volatile private var hosting = false
    @Volatile private var hostSock: Socket? = null
    /** The subnet sweep is running (it is reference-counted in [Discovery], so it is taken and given back once). */
    private var sweeping = false
    /** A sweep before a relay dial is in flight (one at a time). */
    @Volatile private var sweepInFlight = false

    private val _state = MutableStateFlow(RelayState.OFF)
    val state: StateFlow<RelayState> = _state
    private val _error = MutableStateFlow<String?>(null)
    /** Why the last attempt failed (the relay's answer, or "no connection"), when [state] is ERROR. */
    val lastError: StateFlow<String?> = _error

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
        _state.value = RelayState.CONNECTING
        val app = ctx.applicationContext
        schedule(app, 0L)
    }

    @Synchronized
    fun stop() {
        timer?.cancel(false)
        timer = null
        closePipe()
        syncSweep(false)
        _state.value = RelayState.OFF
        _error.value = null
    }

    @Synchronized
    private fun schedule(ctx: Context, delayMs: Long) {
        timer = ConnectionHub.scheduler.schedule({ loop(ctx) }, delayMs, TimeUnit.MILLISECONDS)
    }

    /** One round; the next one comes in 20 s, or in 2 s while the service is not running yet. */
    private fun loop(ctx: Context) {
        val serviceRunning = tick(ctx)
        synchronized(this) {
            if (!isOn(ctx)) return
            schedule(ctx, if (serviceRunning) PERIOD_MS else RETRY_MS)
        }
    }

    /** A VPN tunnel takes every packet: the local network is not reachable through it, so it is not looked at. */
    private fun vpnOn(ctx: Context): Boolean = try {
        val cm = ctx.getSystemService(ConnectivityManager::class.java) ?: return false
        val caps = cm.getNetworkCapabilities(cm.activeNetwork ?: return false) ?: return false
        caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
    } catch (_: Exception) { false }

    private fun tick(ctx: Context): Boolean {
        if (!isOn(ctx)) { _state.value = RelayState.OFF; return false }
        if (!ConnectionHub.running) return false
        val vpn = vpnOn(ctx)

        // 1. "I am online at this id": the device that dials us finds us by it.
        if (!hosting) {
            if (_state.value != RelayState.WAITING) _state.value = RelayState.CONNECTING
            Relay.here(ctx, Identity.id) { room, err ->
                if (room == null) fail(err ?: "no answer") else listen(room)
            }
        }

        // 2. Whatever the ids are: look at this network's addresses for every paired device that is not connected.
        //    A local dial is harmless (the newer session replaces the older), and a network that drops the mDNS
        //    announcements - an office Wi-Fi, the phone's own hotspot - is found this way. Only what is not here
        //    goes to the server, and only from the side with the smaller id.
        //    With a VPN on there is nothing to look at: the tunnel swallows it, and the server is used at once.
        val waiting = PairStore.all().filter { p ->
            p.disconnectedBy == null && // the user disconnected it on purpose: wait for Connect
                ConnectionHub.readySession(p.id) == null &&
                Discovery.lookup(p.id) == null // announces itself on this Wi-Fi right now: the LAN is the road
        }
        if (waiting.isNotEmpty() && !sweepInFlight) {
            val mine = waiting.filter { it.id < Identity.id }
            if (!vpn && LanHost.localAddresses().isNotEmpty()) {
                sweepInFlight = true
                Thread({
                    try { Discovery.sweepNow() } catch (e: Exception) { Log.d(TAG, "sweep: ${e.message}") }
                    sweepInFlight = false
                    val still = mine.filter { Discovery.lookup(it.id) == null }
                    if (still.isNotEmpty()) still.forEach { p -> dialThroughRelay(ctx, p.id) }
                }, "airbridge-relay-sweep").apply { isDaemon = true }.start()
            } else {
                mine.forEach { p -> dialThroughRelay(ctx, p.id) }
            }
        }

        // 3. A device we reach through the server may still turn up on this network later (it moved): sweep the
        // addresses of this network while a relay session is up; when it answers, Wi-Fi takes the session over.
        val relayed = PairStore.all().any { ConnectionHub.readySession(it.id)?.link?.kind == LanHost.KIND_RELAY }
        syncSweep(relayed && !vpn && LanHost.localAddresses().isNotEmpty())
        return true
    }

    private fun dialThroughRelay(ctx: Context, peerId: String) {
        Relay.find(ctx, peerId) { room, _ -> if (room != null) Relay.dial(room, peerId) }
    }

    /**
     * "Do this address and key really work?": the relay's own health check, which needs the key too.
     * Answers null when the server said 200, "bad_key" when it refused the key, or the reason it failed.
     */
    fun check(address: String, key: String, onDone: (String?) -> Unit) {
        val base = address.trim().trimEnd('/')
        if (base.isEmpty()) { onDone("Set the relay address first"); return }
        Thread {
            var error: String? = null
            try {
                val http = OkHttpClient.Builder()
                    .connectTimeout(8, TimeUnit.SECONDS)
                    .readTimeout(15, TimeUnit.SECONDS)
                    .build()
                val req = Request.Builder().url(base + "/v1/health").header("X-Relay-Key", key.trim()).build()
                http.newCall(req).execute().use { res ->
                    if (!res.isSuccessful) error = if (res.code == 401) "bad_key" else "HTTP " + res.code
                }
            } catch (e: Exception) {
                error = e.message ?: "unreachable"
            }
            val err = error
            Handler(Looper.getMainLooper()).post { onDone(err) }
        }.start()
    }

    @Synchronized
    private fun syncSweep(on: Boolean) {
        if (on == sweeping) return
        if (on) Discovery.acquireSweep() else Discovery.releaseSweep()
        sweeping = on
        Log.i(TAG, if (on) "sweeping this network for devices the announcements never reach" else "sweep stopped")
    }

    private fun fail(why: String) {
        Log.d(TAG, "relay: $why")
        _error.value = why
        _state.value = RelayState.ERROR
    }

    /** Our own pipe: whatever dials into it is a peer like any other, so the WebSocket is served here. */
    private fun listen(room: Relay.Room) {
        if (hosting) return
        hosting = true
        Log.i(TAG, "on the relay, waiting for my devices")
        Thread({
            try {
                // Returns when the pipe ends; the socket is handed over once the token line is sent.
                Relay.serveRoom(room) { sock ->
                    hostSock = sock
                    _error.value = null
                    _state.value = RelayState.WAITING
                }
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
