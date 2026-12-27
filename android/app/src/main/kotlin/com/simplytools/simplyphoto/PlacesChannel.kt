package com.simplytools.simplyphoto

import android.Manifest.permission
import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.pm.PackageManager
import android.location.Address
import android.location.Geocoder
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.Locale
import java.util.concurrent.Executors

private const val LOCATION_REQUEST = 4201

/** What the map and the addresses need of the phone: its position, its address service, its graphics. */
class PlacesChannel(private val activity: Activity, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val locations = activity.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private var events: EventChannel.EventSink? = null

    private val listener = object : LocationListener {
        override fun onLocationChanged(location: Location) = report(location)

        // Android 9 and 10 call these, and have no default for them.
        override fun onProviderEnabled(provider: String) = Unit

        override fun onProviderDisabled(provider: String) {
            if (!isOn()) events?.success("off")
        }

        @Deprecated("Android 9 calls it")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
    }

    init {
        MethodChannel(messenger, "simplyphoto/places").setMethodCallHandler(::onCall)
        EventChannel(messenger, "simplyphoto/location").setStreamHandler(this)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasMapGraphics" -> result.success(hasMapGraphics())
            "street" -> street(
                call.argument<Double>("latitude")!!,
                call.argument<Double>("longitude")!!,
                Locale.forLanguageTag(call.argument<String>("language")!!),
                result,
            )
            else -> result.notImplemented()
        }
    }

    /** The map needs OpenGL ES 3.0, and ends the app without it. */
    private fun hasMapGraphics(): Boolean {
        val manager = activity.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        return manager.deviceConfigurationInfo.reqGlEsVersion >= 0x30000
    }

    private fun street(latitude: Double, longitude: Double, language: Locale, result: MethodChannel.Result) {
        if (!Geocoder.isPresent()) return result.success(null)
        val geocoder = Geocoder(activity, language)
        fun fail(e: Exception) = main.post { result.error(e.javaClass.simpleName, "No address", null) }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            try {
                geocoder.getFromLocation(latitude, longitude, 1, object : Geocoder.GeocodeListener {
                    override fun onGeocode(addresses: MutableList<Address>) {
                        main.post { result.success(addresses.firstOrNull()?.let(::streetOf)) }
                    }

                    override fun onError(errorMessage: String?) {
                        fail(IOException())
                    }
                })
            } catch (e: IllegalArgumentException) {
                fail(e)
            }
            return
        }
        worker.execute {
            try {
                @Suppress("DEPRECATION") // The way of Android 12 and older.
                val found = geocoder.getFromLocation(latitude, longitude, 1)
                main.post { result.success(found?.firstOrNull()?.let(::streetOf)) }
            } catch (e: IOException) {
                fail(e)
            } catch (e: IllegalArgumentException) {
                fail(e)
            }
        }
    }

    /** Street and number in the order of the country, which only the whole address tells. */
    private fun streetOf(address: Address): String? {
        val street = address.thoroughfare ?: return null
        val number = address.subThoroughfare ?: return street
        val line = address.getAddressLine(0).orEmpty()
        val at = line.indexOf(street)
        // The number may also be a part of something else, such as the postal code.
        val isBefore = at > 0 && line.substring(0, at).trim().trimEnd(',').endsWith(number)
        return if (isBefore) "$number $street" else "$street $number"
    }

    private fun granted(name: String) = activity.checkSelfPermission(name) == PackageManager.PERMISSION_GRANTED

    private fun mayLocate() = granted(permission.ACCESS_COARSE_LOCATION) || granted(permission.ACCESS_FINE_LOCATION)

    private fun isOn() = locations.isLocationEnabled

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        this.events = events
        if (mayLocate()) return start()
        activity.requestPermissions(
            arrayOf(permission.ACCESS_COARSE_LOCATION, permission.ACCESS_FINE_LOCATION), LOCATION_REQUEST,
        )
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != LOCATION_REQUEST || events == null) return
        if (mayLocate()) start() else events?.success("refused")
    }

    private fun start() {
        if (!isOn()) {
            events?.success("off")
            return
        }
        val known = locations.getProviders(true)
        val providers = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER).filter {
            it in known && (it != LocationManager.GPS_PROVIDER || granted(permission.ACCESS_FINE_LOCATION))
        }
        if (providers.isEmpty()) {
            events?.success("off")
            return
        }
        events?.success("searching")
        try {
            // The last known position is shown until there is a new one, if it is not older than two minutes.
            providers.mapNotNull(locations::getLastKnownLocation)
                .filter { System.currentTimeMillis() - it.time < 120_000 }
                .maxByOrNull { it.time }
                ?.let(::report)
            for (provider in providers) {
                locations.requestLocationUpdates(provider, 2000L, 5f, listener, Looper.getMainLooper())
            }
        } catch (_: SecurityException) {
            // The user took the permission away in this moment.
            events?.success("refused")
        }
    }

    private fun report(location: Location) {
        events?.success(listOf(location.latitude, location.longitude))
    }

    override fun onCancel(arguments: Any?) {
        locations.removeUpdates(listener)
        events = null
    }

    fun dispose() {
        onCancel(null)
        worker.shutdown()
    }
}
