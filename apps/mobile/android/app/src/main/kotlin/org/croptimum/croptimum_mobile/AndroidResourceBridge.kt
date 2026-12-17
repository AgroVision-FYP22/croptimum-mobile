package org.croptimum.croptimum_mobile

import android.app.ActivityManager
import android.content.BroadcastReceiver
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.Debug
import java.io.File
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

/** Reads Android state and forwards OS events. The Dart monitor owns policy. */
internal class AndroidResourceBridge(
    private val context: Context,
    messenger: BinaryMessenger,
) : EventChannel.StreamHandler {
    private val activityManager = context.getSystemService(ActivityManager::class.java)
    private val connectivityManager = context.getSystemService(ConnectivityManager::class.java)
    private val powerManager = context.getSystemService(PowerManager::class.java)
    private val main = Handler(Looper.getMainLooper())

    private val methods = MethodChannel(
        messenger,
        "org.croptimum.mobile/resources",
        StandardMethodCodec.INSTANCE,
        messenger.makeBackgroundTaskQueue(),
    )
    private val events = EventChannel(messenger, "org.croptimum.mobile/resource_events")
    private var sink: EventChannel.EventSink? = null
    private var watch: Watch? = null

    init {
        events.setStreamHandler(this)
        methods.setMethodCallHandler { call, result ->
            if (call.method != "sample") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val signals = call.arguments as? List<*>
            if (signals == null || signals.any { it !in deviceSignals }) {
                result.error("invalid_signals", "Expected a list of device signals", null)
                return@setMethodCallHandler
            }
            try {
                result.success(signals.associate { it as String to sample(it) })
            } catch (error: RuntimeException) {
                result.error("resource_sample_failed", error.message, null)
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        sink = events
        val observer = Watch()
        watch = observer
        try {
            observer.start()
        } catch (error: RuntimeException) {
            onCancel(null)
            events.error("resource_events_failed", error.message, null)
        }
    }

    override fun onCancel(arguments: Any?) {
        val observer = watch
        watch = null
        sink = null
        observer?.stop()
    }

    fun close() {
        onCancel(null)
        events.setStreamHandler(null)
        methods.setMethodCallHandler(null)
    }

    private fun sample(signal: String): Any? = when (signal) {
        "memory" -> activityManager?.let { manager ->
            val info = ActivityManager.MemoryInfo().also(manager::getMemoryInfo)
            mapOf(
                "availableBytes" to info.availMem,
                "thresholdBytes" to info.threshold,
                "lowMemory" to info.lowMemory,
                "processRssBytes" to processRssBytes(),
            )
        }
        "power" -> powerState(batteryIntent())
        "thermal" -> if (Build.VERSION.SDK_INT >= 29) powerManager?.currentThermalStatus else null
        "connectivity" -> connectivityManager?.let { manager ->
            val network = manager.activeNetwork
            connectivityState(network, network?.let(manager::getNetworkCapabilities))
        }
        "storage" -> context.filesDir.usableSpace
        else -> null
    }

    private fun batteryIntent(): Intent? =
        context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))

    private fun processRssBytes(): Long? {
        if (Build.VERSION.SDK_INT >= 35) return Debug.getRss() * 1024L
        return try {
            File("/proc/self/status").useLines { lines ->
                lines.firstOrNull { it.startsWith("VmRSS:") }
                    ?.trim()
                    ?.split(Regex("\\s+"))
                    ?.getOrNull(1)
                    ?.toLongOrNull()
                    ?.times(1024L)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun powerState(intent: Intent?): Map<String, Any?> {
        val level = intent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = intent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val status = intent?.getIntExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_UNKNOWN)
        val plugged = intent?.getIntExtra(BatteryManager.EXTRA_PLUGGED, -1) ?: -1
        val charging = when (status) {
            BatteryManager.BATTERY_STATUS_CHARGING -> true
            BatteryManager.BATTERY_STATUS_FULL -> if (plugged < 0) null else plugged != 0
            BatteryManager.BATTERY_STATUS_DISCHARGING, BatteryManager.BATTERY_STATUS_NOT_CHARGING -> false
            else -> null
        }
        return mapOf(
            "batteryPercent" to if (scale > 0 && level in 0..scale) level * 100 / scale else null,
            "charging" to charging,
            "batterySaver" to powerManager?.isPowerSaveMode,
        )
    }

    private fun connectivityState(network: Network?, capabilities: NetworkCapabilities?) = mapOf(
        "connected" to (network != null),
        "networkId" to network?.networkHandle,
        "validated" to capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
        "metered" to capabilities?.let { !it.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) },
    )

    private inner class Watch {
        private var memoryRegistered = false
        private var powerRegistered = false
        private var networkRegistered = false
        private var removeThermalListener: (() -> Unit)? = null
        private var currentNetwork: Network? = null

        private fun send(signal: String, value: Any?) {
            if (watch === this) sink?.success(mapOf("signal" to signal, "value" to value))
        }

        private val memory = object : ComponentCallbacks2 {
            override fun onConfigurationChanged(newConfig: Configuration) = Unit

            @Deprecated("Legacy Android memory notifications")
            override fun onLowMemory() = send("memory", mapOf("lowMemory" to true))

            override fun onTrimMemory(level: Int) {
                if (reportsRunningMemoryPressure(level)) {
                    send("memory", mapOf("lowMemory" to true))
                }
            }
        }

        private val power = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val battery = if (intent.action == Intent.ACTION_BATTERY_CHANGED) intent else batteryIntent()
                send("power", powerState(battery))
            }
        }

        private val network = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                main.post {
                    if (watch !== this@Watch || currentNetwork == network) return@post
                    currentNetwork = network
                    send("connectivity", connectivityState(network, null))
                }
            }

            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                main.post {
                    if (currentNetwork == network) send("connectivity", connectivityState(network, capabilities))
                }
            }

            override fun onLost(network: Network) {
                main.post {
                    if (currentNetwork != network) return@post
                    currentNetwork = null
                    send("connectivity", connectivityState(null, null))
                }
            }
        }

        fun start() {
            context.registerComponentCallbacks(memory)
            memoryRegistered = true
            val filter = IntentFilter(Intent.ACTION_BATTERY_CHANGED).apply {
                addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            }
            if (Build.VERSION.SDK_INT >= 33) {
                context.registerReceiver(power, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                context.registerReceiver(power, filter)
            }
            powerRegistered = true
            if (Build.VERSION.SDK_INT >= 29) {
                powerManager?.let { manager ->
                    val listener = PowerManager.OnThermalStatusChangedListener { send("thermal", it) }
                    manager.addThermalStatusListener(context.mainExecutor, listener)
                    removeThermalListener = { manager.removeThermalStatusListener(listener) }
                }
            }
            if (Build.VERSION.SDK_INT >= 24) {
                connectivityManager?.let { manager ->
                    manager.registerDefaultNetworkCallback(network)
                    networkRegistered = true
                }
            }
        }

        fun stop() {
            if (networkRegistered) connectivityManager?.unregisterNetworkCallback(network)
            removeThermalListener?.invoke()
            if (powerRegistered) context.unregisterReceiver(power)
            if (memoryRegistered) context.unregisterComponentCallbacks(memory)
        }
    }

    private companion object {
        val deviceSignals = setOf("memory", "power", "thermal", "connectivity", "storage")
    }
}

@Suppress("DEPRECATION")
internal fun reportsRunningMemoryPressure(level: Int): Boolean =
    level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW &&
        level < ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN
