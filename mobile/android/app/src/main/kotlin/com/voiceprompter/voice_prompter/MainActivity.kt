package com.voiceprompter.voice_prompter

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.YuvImage
import android.media.AudioManager
import android.media.AudioRecordingConfiguration
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val audioSessionChannelName = "com.voiceprompter/audio_session"
    private val audioEventsChannelName = "com.voiceprompter/audio_events"
    private val frameEncoderChannelName = "com.cuevo/frame_encoder"
    private val documentPickerChannelName = "com.cuevo/document_picker"

    private val pickDocumentRequestCode = 9412

    private val mainHandler = Handler(Looper.getMainLooper())
    private val encoderExecutor = Executors.newSingleThreadExecutor()
    private var audioManager: AudioManager? = null
    private var recordingCallback: AudioManager.AudioRecordingCallback? = null
    private var eventSink: EventChannel.EventSink? = null
    private var pendingPickerResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        audioManager = applicationContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, audioSessionChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAudioCaptureState" -> {
                    val configs = audioManager?.activeRecordingConfigurations ?: emptyList()
                    result.success(buildCaptureStateMap(configs))
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, audioEventsChannelName).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    registerRecordingCallback()
                }

                override fun onCancel(arguments: Any?) {
                    unregisterRecordingCallback()
                    eventSink = null
                }
            }
        )

        MethodChannel(messenger, frameEncoderChannelName).setMethodCallHandler { call, result ->
            if (call.method != "encodeYuv420ToJpeg") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val args = call.arguments as? Map<*, *>
            val width = (args?.get("width") as? Number)?.toInt() ?: 0
            val height = (args?.get("height") as? Number)?.toInt() ?: 0
            val yBytes = args?.get("yBytes") as? ByteArray
            val uBytes = args?.get("uBytes") as? ByteArray
            val vBytes = args?.get("vBytes") as? ByteArray
            val yRowStride = (args?.get("yRowStride") as? Number)?.toInt() ?: width
            val uvRowStride = (args?.get("uvRowStride") as? Number)?.toInt() ?: width
            val uvPixelStride = (args?.get("uvPixelStride") as? Number)?.toInt() ?: 1
            val quality = ((args?.get("quality") as? Number)?.toInt() ?: 72).coerceIn(25, 95)

            if (width <= 0 || height <= 0 || yBytes == null || uBytes == null || vBytes == null) {
                mainHandler.post { result.success(null) }
                return@setMethodCallHandler
            }

            encoderExecutor.execute {
                val encoded = encodeYuv420ToJpeg(
                    width = width,
                    height = height,
                    yBytes = yBytes,
                    uBytes = uBytes,
                    vBytes = vBytes,
                    yRowStride = yRowStride,
                    uvRowStride = uvRowStride,
                    uvPixelStride = uvPixelStride,
                    quality = quality
                )
                mainHandler.post {
                    result.success(encoded)
                }
            }
        }

        MethodChannel(messenger, documentPickerChannelName).setMethodCallHandler { call, result ->
            if (call.method != "pickResumeDocument") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            if (pendingPickerResult != null) {
                result.error("PICKER_BUSY", "Document picker is already open.", null)
                return@setMethodCallHandler
            }
            pendingPickerResult = result
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(
                    Intent.EXTRA_MIME_TYPES,
                    arrayOf("text/plain", "text/markdown", "application/pdf", "text/*")
                )
            }
            try {
                startActivityForResult(intent, pickDocumentRequestCode)
            } catch (err: Throwable) {
                pendingPickerResult = null
                result.error("PICKER_ERROR", err.localizedMessage ?: "Unable to open picker", null)
            }
        }
    }

    @Deprecated("Required for FlutterActivity result delegation")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == pickDocumentRequestCode) {
            val pending = pendingPickerResult
            pendingPickerResult = null
            if (pending == null) {
                return
            }
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                pending.success(null)
                return
            }
            val uri = data.data!!
            try {
                val filename = resolveDisplayName(uri) ?: "resume.txt"
                val mime = contentResolver.getType(uri) ?: ""
                val rawBytes = contentResolver.openInputStream(uri)?.use { stream ->
                    stream.readBytes()
                } ?: ByteArray(0)
                if (rawBytes.size > 10 * 1024 * 1024) {
                    pending.error("FILE_TOO_LARGE", "Selected file exceeds 10 MB limit.", null)
                    return
                }
                val isPdf = filename.lowercase().endsWith(".pdf") ||
                    mime.lowercase() == "application/pdf"
                if (isPdf) {
                    pending.success(
                        mapOf(
                            "filename" to filename,
                            "isPdf" to true,
                            "bytes" to rawBytes
                        )
                    )
                } else {
                    pending.success(
                        mapOf(
                            "filename" to filename,
                            "isPdf" to false,
                            "text" to String(rawBytes, Charsets.UTF_8)
                        )
                    )
                }
            } catch (err: Throwable) {
                pending.error("READ_ERROR", err.localizedMessage ?: "Failed to read file", null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun resolveDisplayName(uri: Uri): String? {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        return cursor.getString(idx)
                    }
                }
            }
        return uri.lastPathSegment
    }

    private fun encodeYuv420ToJpeg(
        width: Int,
        height: Int,
        yBytes: ByteArray,
        uBytes: ByteArray,
        vBytes: ByteArray,
        yRowStride: Int,
        uvRowStride: Int,
        uvPixelStride: Int,
        quality: Int
    ): ByteArray? {
        return try {
            val ySize = width * height
            val nv21 = ByteArray(ySize + ySize / 2)

            // Copy Y plane
            var dstY = 0
            for (row in 0 until height) {
                val srcRowStart = row * yRowStride
                if (srcRowStart + width <= yBytes.size) {
                    System.arraycopy(yBytes, srcRowStart, nv21, dstY, width)
                }
                dstY += width
            }

            // Interleave V and U planes into NV21
            val halfHeight = height / 2
            val halfWidth = width / 2
            var dstUv = ySize
            for (row in 0 until halfHeight) {
                val rowStart = row * uvRowStride
                for (col in 0 until halfWidth) {
                    val uvOffset = rowStart + col * uvPixelStride
                    val vVal: Byte = if (uvOffset < vBytes.size) vBytes[uvOffset] else 128.toByte()
                    val uVal: Byte = if (uvOffset < uBytes.size) uBytes[uvOffset] else 128.toByte()
                    if (dstUv + 1 < nv21.size) {
                        nv21[dstUv++] = vVal
                        nv21[dstUv++] = uVal
                    }
                }
            }

            val out = ByteArrayOutputStream()
            val yuvImage = YuvImage(nv21, ImageFormat.NV21, width, height, null)
            yuvImage.compressToJpeg(Rect(0, 0, width, height), quality, out)
            out.toByteArray()
        } catch (_: Throwable) {
            null
        }
    }

    override fun onDestroy() {
        unregisterRecordingCallback()
        eventSink = null
        encoderExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun registerRecordingCallback() {
        val manager = audioManager ?: return
        unregisterRecordingCallback()

        val callback = object : AudioManager.AudioRecordingCallback() {
            override fun onRecordingConfigChanged(configs: MutableList<AudioRecordingConfiguration>?) {
                val list = configs ?: emptyList()
                val payload = buildCaptureStateMap(list)
                mainHandler.post {
                    eventSink?.success(payload)
                }
            }
        }

        recordingCallback = callback
        try {
            manager.registerAudioRecordingCallback(callback, mainHandler)
            val current = manager.activeRecordingConfigurations
            mainHandler.post {
                eventSink?.success(buildCaptureStateMap(current))
            }
        } catch (_: Throwable) {
            recordingCallback = null
        }
    }

    private fun unregisterRecordingCallback() {
        val manager = audioManager ?: return
        val callback = recordingCallback ?: return
        try {
            manager.unregisterAudioRecordingCallback(callback)
        } catch (_: Throwable) {
            // Ignore cleanup errors during teardown.
        }
        recordingCallback = null
    }

    private fun buildCaptureStateMap(configs: List<AudioRecordingConfiguration>): Map<String, Any> {
        var silenced = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            silenced = configs.any { it.isClientSilenced }
        }
        return mapOf(
            "type" to "audioCaptureState",
            "clientSilenced" to silenced,
            "activeCount" to configs.size
        )
    }
}
