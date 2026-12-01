package com.utar.attendance.utar_attendance_app

import android.annotation.SuppressLint
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.utar.attendance/native"
    }

    @SuppressLint("HardwareIds")
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "aesEncrypt" -> {
                            val plain = call.argument<String>("plain") ?: ""
                            val key = call.argument<String>("key") ?: ""
                            result.success(HiHiveCrypto.aesEncrypt(plain, key))
                        }
                        "aesDecrypt" -> {
                            val cipher = call.argument<String>("cipher") ?: ""
                            val key = call.argument<String>("key") ?: ""
                            result.success(HiHiveCrypto.aesDecrypt(cipher, key))
                        }
                        "pbeEncrypt" -> {
                            val plain = call.argument<String>("plain") ?: ""
                            val key = call.argument<String>("key") ?: ""
                            result.success(HiHiveCrypto.pbeWithMd5AndDesEncrypt(plain, key))
                        }
                        "getDeviceInfo" -> {
                            val androidId = Settings.Secure.getString(
                                contentResolver,
                                Settings.Secure.ANDROID_ID
                            ) ?: "unknown"
                            result.success(
                                mapOf(
                                    "deviceId" to androidId,
                                    "osVersion" to (Build.VERSION.RELEASE ?: "13"),
                                    "deviceModel" to (Build.MODEL ?: "Android"),
                                    "deviceBrand" to (Build.BRAND ?: "Android")
                                )
                            )
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("NATIVE_ERROR", e.message ?: e.javaClass.simpleName, null)
                }
            }
    }
}
