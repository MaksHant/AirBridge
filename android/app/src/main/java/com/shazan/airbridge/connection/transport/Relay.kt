package com.shazan.airbridge.connection.transport

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.shazan.airbridge.connection.ConnectionHub
import com.shazan.airbridge.connection.session.Link
import com.shazan.airbridge.connection.session.PairMode
import com.shazan.airbridge.connection.session.Protocol
import com.shazan.airbridge.connection.session.Role
import com.shazan.airbridge.connection.session.Session
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONObject
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.TimeUnit
import javax.net.SocketFactory

/**
 * The relay: a server the user runs themselves (issue #34). Two devices meet in a room - a name
 * and a 6-digit PIN - and the server copies bytes between them. Nothing about the protocol
 * changes: the phone is the client, exactly as it is on a local network.
 *
 * The simple mode ([RelayAuto]) skips the room: a device says "I am online at this id" (`here`) and
 * its paired devices ask "where is this id" (`find`), so there is nothing to type. The same pipe is
 * what a scanned QR code uses ([pairThroughRelay]) when the two devices are not on one network.
 */
object Relay {
    private const val TAG = "AirBridge.Relay"
    private const val PREFS = "AirBridgePrefs"
    private const val KEY_ADDRESS = "relay_address"
    private const val DEFAULT_DATA_PORT = 9443

    /** A room on the relay. [token] is what the data port is given to find the other device. */
    data class Room(val name: String, val role: String, val token: String, val host: String, val port: Int)

    fun address(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_ADDRESS, "")?.trim().orEmpty()

    fun setAddress(context: Context, value: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(KEY_ADDRESS, value.trim()).apply()
    }
    fun key(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("relay_key", "")?.trim().orEmpty()

    fun setKey(context: Context, value: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString("relay_key", value.trim()).apply()
    }

    /** "I am online at this id": the peer that dials us finds us by it, no room name or PIN involved. */
    fun here(context: Context, id: String, onDone: (Room?, String?) -> Unit) =
        request(context, "/v1/here", JSONObject().put("id", id).toString(), onDone)

    /** "Where is this id": the second token of a device that announced itself with [here]. */
    fun find(context: Context, id: String, onDone: (Room?, String?) -> Unit) =
        request(context, "/v1/find", JSONObject().put("id", id).toString(), onDone)


    private val http: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(8, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)
            .build()
    }

    /** Creates a room. The other device joins it with the same name and PIN. */
    fun createRoom(context: Context, name: String, pin: String, onDone: (Room?, String?) -> Unit) =
        request(context, "/v1/rooms", JSONObject().put("name", name).put("pin", pin).toString(), onDone)

    /** Joins a room another device created. */
    fun joinRoom(context: Context, name: String, pin: String, onDone: (Room?, String?) -> Unit) =
        request(context, "/v1/rooms/" + android.net.Uri.encode(name) + "/join",
            JSONObject().put("pin", pin).toString(), onDone)

    private fun request(context: Context, path: String, body: String, onDone: (Room?, String?) -> Unit) {
        val base = address(context).trimEnd('/')
        if (base.isEmpty()) { onDone(null, "Set the relay address first"); return }
        Thread {
            var room: Room? = null
            var error: String? = null
            try {
                val req = Request.Builder().url(base + path)
                    .header("X-Relay-Key", key(context))
                    .post(body.toRequestBody("application/json".toMediaType())).build()
                http.newCall(req).execute().use { res ->
                    val text = res.body?.string().orEmpty()
                    if (!res.isSuccessful) {
                        error = "The relay answered " + res.code + ": " + text.take(120)
                    } else {
                        val json = JSONObject(text)
                        val host = android.net.Uri.parse(base).host ?: ""
                        val port = json.optInt("data_port", DEFAULT_DATA_PORT).let { if (it <= 0) DEFAULT_DATA_PORT else it }
                        room = Room(json.optString("room"), json.optString("role"),
                            json.getString("token"), host, port)
                    }
                }
            } catch (e: Exception) {
                error = e.message ?: "The relay is unreachable"
            }
            val r = room
            val err = error
            Handler(Looper.getMainLooper()).post { onDone(r, err) }
        }.start()
    }

    /** Creates the room and listens in it: the other device dials in, so this phone is the WebSocket host.
     *  That is the way to let a computer see this phone's screen: the computer joins the room. */
    fun host(context: Context, name: String, pin: String, onDone: (Room?, String?) -> Unit) {
        createRoom(context, name, pin) { room, err ->
            if (room == null) {
                onDone(null, err)
                return@createRoom
            }
            Thread({ serveRoom(room) }, "airbridge-relay-host").apply { isDaemon = true }.start()
            onDone(room, null)
        }
    }

    /**
     * Opens the data pipe of our own room (a room we created, or the one [here] gave us) and serves a
     * WebSocket over it: whatever dials into this pipe is a peer like any other, so the phone is the
     * host here just as it is on a local network. Blocks until the pipe ends.
     *
     * [opened] gets the socket right after it is connected, so the caller can close the pipe.
     */
    fun serveRoom(room: Room, opened: (Socket) -> Unit = {}) {
        try {
            val sock = Socket()
            sock.connect(InetSocketAddress(room.host, room.port), 8000)
            sock.tcpNoDelay = true
            val out = sock.getOutputStream()
            out.write(("ABR1 " + room.token + "\n").toByteArray())
            out.flush()
            opened(sock)
            // the same code that serves a local-network connection takes it from here
            LanHost.serveRelay(sock)
        } catch (e: Exception) {
            Log.d(TAG, "relay host " + room.name + ": " + e.message)
        }
    }

    /**
     * Dials the room: after the token line the pipe carries a normal WebSocket client session.
     *
     * [peerId] is the paired device we expect behind the pipe (the simple mode, [RelayAuto]): its stored
     * key authenticates the session, so there are no 6 digits to compare and nothing to tap. [pairMode]
     * overrides that: a scanned QR code pairs with its one-time secret instead ([pairThroughRelay]).
     * With neither (a room typed by hand) the two devices show the 6 digits, as a first pairing does.
     */
    fun dial(room: Room, peerId: String? = null, pairMode: PairMode? = null, onStarted: (Session) -> Unit = {}): Session {
        val client = http.newBuilder()
            .readTimeout(0, TimeUnit.SECONDS)
            .socketFactory(TokenSocketFactory(room.token))
            // §6.4: no permessage-deflate.
            .addInterceptor { chain ->
                chain.proceed(chain.request().newBuilder().removeHeader("Sec-WebSocket-Extensions").build())
            }
            .minWebSocketMessageToCompress(Long.MAX_VALUE)
            .build()
        val link = RelayLink(room)
        val mode = pairMode ?: if (peerId == null) PairMode.Confirm(auto = false) else PairMode.None
        val session = Session(Role.CLIENT, link, peerId, mode, { _, _ -> })
        link.session = session
        ConnectionHub.register(session)
        if (pairMode == null && peerId == null) ConnectionHub.beginPairing(session, room.name, "relay", "confirm")
        ConnectionHub.recomputeStatus()
        onStarted(session)
        val hostLiteral = if (room.host.contains(':')) "[" + room.host + "]" else room.host
        val req = Request.Builder().url("http://" + hostLiteral + ":" + room.port + Protocol.WS_PATH).build()
        link.ws = client.newWebSocket(req, link)
        return session
    }

    /**
     * Pair with a device that is on the relay, using the one-time secret of the QR code it shows: the
     * phone asks the relay where that id is ([find]) and dials its pipe. No address and no shared Wi-Fi
     * are involved, so this works from mobile data as well as from home.
     */
    fun pairThroughRelay(context: Context, peerId: String, secret: ByteArray, name: String, plat: String, onFail: (String) -> Unit) {
        find(context, peerId) { room, err ->
            if (room == null) onFail(err ?: "not on the relay")
            else dial(room, peerId, PairMode.Qr(secret)) { s -> ConnectionHub.beginPairing(s, name, plat, "qr") }
        }
    }

    /** A socket that says `ABR1 <token>` as soon as it is connected, before OkHttp writes its upgrade. */
    private class TokenSocket(private val token: String) : Socket() {
        private fun sayToken() {
            try {
                tcpNoDelay = true
                val out = getOutputStream()
                out.write(("ABR1 " + token + "\n").toByteArray())
                out.flush()
            } catch (e: Exception) {
                Log.d(TAG, "relay token line: " + e.message)
            }
        }

        override fun connect(endpoint: java.net.SocketAddress?) {
            super.connect(endpoint)
            sayToken()
        }

        override fun connect(endpoint: java.net.SocketAddress?, timeout: Int) {
            super.connect(endpoint, timeout)
            sayToken()
        }
    }

    private class TokenSocketFactory(private val token: String) : SocketFactory() {
        override fun createSocket(): Socket = TokenSocket(token)
        override fun createSocket(host: String?, port: Int): Socket =
            TokenSocket(token).apply { connect(InetSocketAddress(host, port)) }
        override fun createSocket(host: String?, port: Int, localHost: InetAddress?, localPort: Int): Socket =
            TokenSocket(token).apply {
                bind(InetSocketAddress(localHost, localPort))
                connect(InetSocketAddress(host, port))
            }
        override fun createSocket(host: InetAddress?, port: Int): Socket =
            TokenSocket(token).apply { connect(InetSocketAddress(host, port)) }
        override fun createSocket(address: InetAddress?, port: Int, localAddress: InetAddress?, localPort: Int): Socket =
            TokenSocket(token).apply {
                bind(InetSocketAddress(localAddress, localPort))
                connect(InetSocketAddress(address, port))
            }
    }

    /** OkHttp listener + [Link] for one pipe through the relay. */
    private class RelayLink(val room: Room) : WebSocketListener(), Link {
        @Volatile var ws: WebSocket? = null
        lateinit var session: Session
        @Volatile private var opened = false

        override val kind: String = "relay"
        override val label: String = room.host + ":" + room.port + " relay:" + room.name

        override fun sendText(text: String) = ws?.send(text) ?: false
        override fun sendBinary(data: ByteArray) = ws?.send(data.toByteString()) ?: false
        override fun queuedBytes() = ws?.queueSize() ?: 0L

        override fun close() {
            val w = ws ?: return
            if (!opened || !w.close(1000, null)) w.cancel()
        }

        override fun onOpen(webSocket: WebSocket, response: Response) {
            if (ws == null) ws = webSocket
            opened = true
            session.start()
        }

        override fun onMessage(webSocket: WebSocket, text: String) = session.onText(text)

        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
            if (bytes.size <= Protocol.MAX_WIRE_FRAME) session.onBinary(bytes.toByteArray())
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(1000, null)
            session.onTransportClosed("closing " + code)
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) =
            session.onTransportClosed("closed " + code)

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            Log.d(TAG, "relay " + room.name + " failed: " + t.message)
            session.onTransportClosed(t.message ?: "failure")
        }
    }
}
