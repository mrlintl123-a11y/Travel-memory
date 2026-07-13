package com.travel.mate.travel_mate

import android.location.Address
import android.location.Geocoder
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.Locale
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val geocodingExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "travel_mate/geocoding",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "searchPlaces" -> {
                    val query = call.argument<String>("query")?.trim().orEmpty()
                    val limit = (call.argument<Int>("limit") ?: 8).coerceIn(1, 20)
                    val bounds = geocodingBounds(
                        scope = call.argument<String>("scope"),
                        nearLat = call.argument<Double>("nearLat"),
                        nearLng = call.argument<Double>("nearLng"),
                    )
                    if (query.isEmpty()) {
                        result.error("invalid_arguments", "Missing place query.", null)
                    } else {
                        runGeocoding(result, "没有找到匹配地点") {
                            @Suppress("DEPRECATION")
                            val geocoder = Geocoder(this, Locale.getDefault())
                            val addresses = if (bounds == null) {
                                geocoder.getFromLocationName(query, limit)
                            } else {
                                geocoder.getFromLocationName(
                                    query,
                                    limit,
                                    bounds.south,
                                    bounds.west,
                                    bounds.north,
                                    bounds.east,
                                )
                            }
                            addresses
                                .orEmpty()
                                .mapIndexed { index, address ->
                                    addressMap("android:${address.latitude},${address.longitude}:$index", address)
                                }
                        }
                    }
                }
                "reverseGeocode" -> {
                    val latitude = call.argument<Double>("lat")
                    val longitude = call.argument<Double>("lng")
                    if (latitude == null || longitude == null ||
                        latitude !in -90.0..90.0 || longitude !in -180.0..180.0 ||
                        (latitude == 0.0 && longitude == 0.0)
                    ) {
                        result.error("invalid_arguments", "Invalid coordinates.", null)
                    } else {
                        runGeocoding(result, "未找到该坐标对应的地区") {
                            @Suppress("DEPRECATION")
                            val primary = Geocoder(this, Locale.getDefault())
                                .getFromLocation(latitude, longitude, 1)
                                .orEmpty()
                                .firstOrNull()
                            val address = primary ?: Geocoder(this, Locale.US)
                                .getFromLocation(latitude, longitude, 1)
                                .orEmpty()
                                .firstOrNull()
                            address?.let {
                                addressMap("android:$latitude,$longitude", it)
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private data class SearchBounds(
        val south: Double,
        val west: Double,
        val north: Double,
        val east: Double,
    )

    private fun geocodingBounds(
        scope: String?,
        nearLat: Double?,
        nearLng: Double?,
    ): SearchBounds? {
        // Explicit country ranges take precedence over a possibly stale photo
        // coordinate. Proximity is only a hint in the default global mode.
        if ((scope == null || scope == "global") &&
            nearLat != null && nearLng != null &&
            nearLat in -90.0..90.0 && nearLng in -180.0..180.0 &&
            !(nearLat == 0.0 && nearLng == 0.0)
        ) {
            return SearchBounds(
                south = (nearLat - 2.0).coerceAtLeast(-90.0),
                west = (nearLng - 2.0).coerceAtLeast(-180.0),
                north = (nearLat + 2.0).coerceAtMost(90.0),
                east = (nearLng + 2.0).coerceAtMost(180.0),
            )
        }
        return when (scope) {
            "mainlandChina" -> SearchBounds(18.0, 73.0, 54.0, 135.0)
            "japan" -> SearchBounds(24.0, 122.0, 46.0, 146.0)
            "australia" -> SearchBounds(-44.0, 112.0, -10.0, 154.0)
            "unitedStates" -> SearchBounds(18.0, -180.0, 72.0, -66.0)
            else -> null
        }
    }

    private fun runGeocoding(
        result: MethodChannel.Result,
        noResultMessage: String,
        operation: () -> Any?,
    ) {
        geocodingExecutor.execute {
            try {
                if (!Geocoder.isPresent()) {
                    mainHandler.post {
                        result.error("service_unavailable", "系统地点服务暂时不可用", null)
                    }
                    return@execute
                }
                val value = operation()
                mainHandler.post {
                    if (value == null || value is Collection<*> && value.isEmpty()) {
                        result.error("no_result", noResultMessage, null)
                    } else {
                        result.success(value)
                    }
                }
            } catch (error: IOException) {
                mainHandler.post {
                    result.error("network_unavailable", "网络连接失败", null)
                }
            } catch (error: IllegalArgumentException) {
                mainHandler.post {
                    result.error("invalid_coordinates", "GPS 数据无效，请手动补充地点", null)
                }
            } catch (error: Exception) {
                mainHandler.post {
                    result.error("service_unavailable", "地点服务暂时不可用", null)
                }
            }
        }
    }

    private fun addressMap(id: String, address: Address): Map<String, Any> {
        val value = mutableMapOf<String, Any>(
            "id" to id,
            "name" to (address.featureName ?: address.locality ?: address.adminArea ?: "地点"),
            "lat" to address.latitude,
            "lng" to address.longitude,
            "provider" to "android_geocoder",
            "coordinateSystem" to "wgs84",
        )
        if (address.maxAddressLineIndex >= 0) {
            value["address"] = address.getAddressLine(0)
        }
        address.countryName?.let { value["country"] = it }
        address.countryCode?.let { value["countryCode"] = it }
        address.adminArea?.let { value["administrativeArea"] = it }
        address.subAdminArea?.let { value["subAdministrativeArea"] = it }
        address.locality?.let { value["city"] = it }
        address.subLocality?.let { value["district"] = it }
        return value
    }

    override fun onDestroy() {
        geocodingExecutor.shutdownNow()
        super.onDestroy()
    }
}
