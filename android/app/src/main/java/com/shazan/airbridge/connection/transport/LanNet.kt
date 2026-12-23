package com.shazan.airbridge.connection.transport

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.util.Log
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import javax.net.SocketFactory

/**
 * The network a local connection has to use when a VPN is on. A VPN becomes Android's default network, so a socket
 * opened without saying which network it belongs to goes into the tunnel - and the local network is not reachable
 * from there. [wifi] hands out the Wi-Fi (or Ethernet) network itself, and a socket made from its factory goes out
 * that interface: the same Wi-Fi, the same hotspot, VPN or not.
 */
object LanNet {
    private const val TAG = "AirBridge.LanNet"

    /** The Wi-Fi / Ethernet network, or null when this phone is not on one (mobile data only). */
    fun wifi(ctx: Context): Network? = try {
        val cm = ctx.getSystemService(ConnectivityManager::class.java) ?: return null
        cm.allNetworks.firstOrNull { n ->
            val c = cm.getNetworkCapabilities(n) ?: return@firstOrNull false
            !c.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                (c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
        }
    } catch (_: Exception) { null }
}

/**
 * A network's socket factory that gives up instead of failing: when the system refuses to bind a socket to that
 * network (a VPN in lockdown mode answers `EPERM`, some ROMs the same), the request is simply made on the default
 * network. Without this a local dial would die with "Binding socket to network … failed: EPERM" instead of trying.
 */
class SoftSocketFactory(private val bound: SocketFactory) : SocketFactory() {
    private fun make(): Socket = try {
        bound.createSocket()
    } catch (e: Exception) {
        Log.d("AirBridge.LanNet", "cannot bind to the network, using the usual one: ${e.message}")
        getDefault().createSocket()
    }

    override fun createSocket(): Socket = make()
    override fun createSocket(host: String?, port: Int): Socket =
        make().apply { connect(InetSocketAddress(host, port)) }
    override fun createSocket(host: String?, port: Int, localHost: InetAddress?, localPort: Int): Socket =
        make().apply {
            bind(InetSocketAddress(localHost, localPort))
            connect(InetSocketAddress(host, port))
        }
    override fun createSocket(host: InetAddress?, port: Int): Socket =
        make().apply { connect(InetSocketAddress(host, port)) }
    override fun createSocket(address: InetAddress?, port: Int, localAddress: InetAddress?, localPort: Int): Socket =
        make().apply {
            bind(InetSocketAddress(localAddress, localPort))
            connect(InetSocketAddress(address, port))
        }
}
