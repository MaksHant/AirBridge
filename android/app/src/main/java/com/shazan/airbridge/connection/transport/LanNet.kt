package com.shazan.airbridge.connection.transport

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities

/**
 * The network a local connection has to use when a VPN is on. A VPN becomes Android's default network, so a socket
 * opened without saying which network it belongs to goes into the tunnel - and the local network is not reachable
 * from there. [wifi] hands out the Wi-Fi (or Ethernet) network itself, and a socket made from its factory goes out
 * that interface: the same Wi-Fi, the same hotspot, VPN or not.
 */
object LanNet {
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
