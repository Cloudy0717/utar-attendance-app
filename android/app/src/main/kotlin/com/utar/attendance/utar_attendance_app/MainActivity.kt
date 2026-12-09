package com.utar.attendance.utar_attendance_app

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.utar.attendance/native"
        private const val REQ_WEB_FILE_CHOOSER = 4102
    }

    private var pendingFilePickerResult: MethodChannel.Result? = null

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
                        "pickWebFiles" -> {
                            pendingFilePickerResult?.success(emptyList<String>())
                            pendingFilePickerResult = result
                            val acceptTypes = call.argument<List<String>>("acceptTypes") ?: emptyList()
                            val allowMultiple = call.argument<Boolean>("allowMultiple") ?: false
                            val mimeTypes = resolveMimeTypes(acceptTypes)

                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, allowMultiple)
                                if (mimeTypes.size == 1) {
                                    type = mimeTypes.first()
                                } else if (mimeTypes.size > 1) {
                                    type = "*/*"
                                    putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes.toTypedArray())
                                } else {
                                    type = "*/*"
                                }
                            }
                            try {
                                startActivityForResult(intent, REQ_WEB_FILE_CHOOSER)
                            } catch (_: Exception) {
                                try {
                                    val fallback = Intent(Intent.ACTION_GET_CONTENT).apply {
                                        addCategory(Intent.CATEGORY_OPENABLE)
                                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, allowMultiple)
                                        type = "*/*"
                                    }
                                    startActivityForResult(fallback, REQ_WEB_FILE_CHOOSER)
                                } catch (_: Exception) {
                                    val cb = pendingFilePickerResult
                                    pendingFilePickerResult = null
                                    cb?.success(emptyList<String>())
                                }
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("NATIVE_ERROR", e.message ?: e.javaClass.simpleName, null)
                }
            }
    }

    private fun resolveMimeTypes(acceptTypes: List<String>): List<String> {
        val mimes = linkedSetOf<String>()
        val mimeMap = MimeTypeMap.getSingleton()
        for (raw in acceptTypes) {
            for (token in raw.split(',')) {
                val trimmed = token.trim().lowercase()
                if (trimmed.isEmpty()) continue
                if (trimmed.contains('/')) {
                    mimes.add(trimmed)
                } else {
                    val ext = trimmed.removePrefix(".")
                    val mapped = when (ext) {
                        "pdf" -> "application/pdf"
                        "doc" -> "application/msword"
                        "docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
                        else -> mimeMap.getMimeTypeFromExtension(ext)
                    }
                    if (!mapped.isNullOrEmpty()) {
                        mimes.add(mapped)
                    }
                }
            }
        }
        return mimes.toList()
    }

    @Deprecated("Deprecated in Android Activity API")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_WEB_FILE_CHOOSER) {
            val callback = pendingFilePickerResult
            pendingFilePickerResult = null
            if (callback != null) {
                val uris = mutableListOf<String>()
                if (resultCode == Activity.RESULT_OK && data != null) {
                    val clip = data.clipData
                    if (clip != null) {
                        for (i in 0 until clip.itemCount) {
                            clip.getItemAt(i).uri?.let { uris.add(it.toString()) }
                        }
                    } else {
                        data.data?.let { uris.add(it.toString()) }
                    }
                }
                callback.success(uris)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
