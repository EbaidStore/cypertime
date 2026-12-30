package app.cybertime.shop

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "cybertime/shop_lan").setMethodCallHandler { call, result ->
            if (call.method != "routes") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                val rows = mutableListOf<String>()
                @Suppress("DEPRECATION")
                for (network in manager.allNetworks) {
                    val cap = manager.getNetworkCapabilities(network) ?: continue
                    if (!cap.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                        !cap.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) continue
                    val props = manager.getLinkProperties(network) ?: continue
                    val gateway = props.routes.firstOrNull { it.isDefaultRoute && it.gateway is Inet4Address }?.gateway ?: continue
                    for (link in props.linkAddresses) {
                        if (link.address is Inet4Address)
                            rows.add("${link.address.hostAddress}|${link.prefixLength}|${gateway.hostAddress}")
                    }
                }
                result.success(rows)
            } catch (_: Exception) {
                result.error("wifi", "Wi-Fi unavailable", null)
            }
        }
    }
}
