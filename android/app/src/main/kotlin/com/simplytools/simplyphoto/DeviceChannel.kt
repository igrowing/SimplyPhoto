package com.simplytools.simplyphoto

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Reports battery and temperature. What follows from them is decided in Dart (`reasonToWait`). */
class DeviceChannel(private val context: Context, messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, "simplyphoto/device").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "state" -> result.success(state())
            "openBatterySettings" -> runCatching {
                context.startActivity(
                    Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", context.packageName, null),
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
            }.fold(
                { result.success(null) },
                { result.error(it.javaClass.simpleName, "The settings could not be opened", null) },
            )
            else -> result.notImplemented()
        }
    }

    private fun state(): Map<String, Any> {
        val battery = context.getSystemService(BatteryManager::class.java)
        val power = context.getSystemService(PowerManager::class.java)
        return mapOf(
            "battery" to battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY),
            "charging" to battery.isCharging,
            "warm" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                power.currentThermalStatus >= PowerManager.THERMAL_STATUS_MODERATE),
            "restricted" to context.getSystemService(ActivityManager::class.java).isBackgroundRestricted,
        )
    }
}
