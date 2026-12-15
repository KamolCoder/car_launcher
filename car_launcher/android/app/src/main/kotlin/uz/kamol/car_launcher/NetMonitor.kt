package uz.kamol.car_launcher

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.util.Log

/**
 * Internet access for the status bar. The tablet goes online through the phone's hotspot, so
 * "Wi-Fi connected" is not enough: NET_CAPABILITY_VALIDATED is set only after Android's own probe
 * reached the internet (no mobile data / no balance on the phone -> connected but not validated).
 *
 * State: "none" (no network), "noInternet" (connected, not validated), "online".
 */
object NetMonitor {
    private const val TAG = "NetMonitor"

    const val NONE = "none"
    const val NO_INTERNET = "noInternet"
    const val ONLINE = "online"

    @Volatile
    var state: String = NONE
        private set

    /** "wifi", "cellular", "other" or null without a network. */
    @Volatile
    var transport: String? = null
        private set

    private var registered = false

    @Synchronized
    fun init(context: Context) {
        if (registered) return
        val cm = context.applicationContext.getSystemService(ConnectivityManager::class.java) ?: return
        try {
            cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = onCaps(caps)

                override fun onLost(network: Network) = set(NONE, null)
            })
            registered = true
            // The callback fires right away for the current network; this covers "no network at all"
            val caps = cm.activeNetwork?.let { cm.getNetworkCapabilities(it) }
            if (caps == null) set(NONE, null) else onCaps(caps)
        } catch (e: Exception) {
            Log.w(TAG, "Cannot watch the network", e)
        }
    }

    private fun onCaps(caps: NetworkCapabilities) {
        val online = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        val type = when {
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            else -> "other"
        }
        set(if (online) ONLINE else NO_INTERNET, type)
    }

    private fun set(newState: String, newTransport: String?) {
        synchronized(this) {
            if (state == newState && transport == newTransport) return
            state = newState
            transport = newTransport
        }
        CarState.notifyChanged()
    }

    fun snapshot(): Map<String, Any?> = mapOf("state" to state, "transport" to transport)
}
