package com.huami.awe

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    private val channelName = "com.huami.awe/native"
    private var pendingPick: MethodChannel.Result? = null
    private val ioExecutor: ExecutorService = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToGallery" -> {
                        val path = call.argument<String>("path") ?: ""
                        val mime = call.argument<String>("mime") ?: "image/jpeg"
                        val isVideo = call.argument<Boolean>("isVideo") ?: false
                        val name = call.argument<String>("name") ?: File(path).name
                        ioExecutor.execute {
                            try {
                                val saved = saveToGallery(path, mime, isVideo, name)
                                runOnUiThread { if (!isFinishing && !isDestroyed) result.success(saved) }
                            } catch (e: Exception) {
                                runOnUiThread { if (!isFinishing && !isDestroyed) result.error("SAVE_FAILED", e.message, null) }
                            }
                        }
                    }
                    "shareText" -> {
                        val text = call.argument<String>("text") ?: ""
                        try {
                            val send = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_TEXT, text)
                            }
                            startActivity(Intent.createChooser(send, "分享到"))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SHARE_FAILED", e.message, null)
                        }
                    }
                    "openUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        try {
                            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("OPEN_FAILED", e.message, null)
                        }
                    }
                    "pickImage" -> {
                        if (pendingPick != null) {
                            result.error("BUSY", "picker busy", null)
                        } else {
                            pendingPick = result
                            try {
                                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = "image/*"
                                }
                                startActivityForResult(intent, 7301)
                            } catch (e: Exception) {
                                pendingPick = null
                                result.error("PICK_FAILED", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 7301) return
        val result = pendingPick ?: return
        pendingPick = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            result.success(null)
            return
        }
        val uri = data.data!!
        val mime = contentResolver.getType(uri) ?: "image/jpeg"
        ioExecutor.execute {
            try {
                val raw = contentResolver.openInputStream(uri)?.use { input ->
                    readBounded(input, MAX_PICK_BYTES)
                } ?: throw Exception("无法读取图片")
                val out = prepareImage(raw, mime)
                runOnUiThread { if (!isFinishing && !isDestroyed) result.success(out) }
            } catch (e: Exception) {
                runOnUiThread { if (!isFinishing && !isDestroyed) result.error("PICK_READ_FAILED", e.message, null) }
            }
        }
    }

    private fun readBounded(input: java.io.InputStream, maxBytes: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(16 * 1024)
        var total = 0
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            total += count
            if (total > maxBytes) throw Exception("图片文件过大，请选择 50MB 以内的图片")
            out.write(buffer, 0, count)
        }
        return out.toByteArray()
    }

    private fun prepareImage(raw: ByteArray, mime: String): HashMap<String, Any> {
        val exifOrientation = try {
            ExifInterface(ByteArrayInputStream(raw)).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL
            )
        } catch (_: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(raw, 0, raw.size, bounds)
        var width = bounds.outWidth.coerceAtLeast(1)
        var height = bounds.outHeight.coerceAtLeast(1)
        val passthrough = (mime == "image/jpeg" || mime == "image/png") &&
            exifOrientation == ExifInterface.ORIENTATION_NORMAL &&
            raw.size <= 10 * 1024 * 1024 && maxOf(width, height) <= 10000
        if (passthrough) {
            return hashMapOf(
                "bytes" to raw,
                "width" to width,
                "height" to height,
                "format" to if (mime == "image/png") "png" else "jpeg"
            )
        }
        val opts = BitmapFactory.Options()
        var sample = 1
        while (maxOf(width, height) / sample > 4096) sample *= 2
        opts.inSampleSize = sample
        var bmp = BitmapFactory.decodeByteArray(raw, 0, raw.size, opts)
            ?: throw Exception("图片解码失败")
        try {
            val matrix = Matrix()
            when (exifOrientation) {
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
                ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.setScale(1f, -1f)
                ExifInterface.ORIENTATION_TRANSPOSE -> {
                    matrix.setRotate(90f)
                    matrix.postScale(-1f, 1f)
                }
                ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
                ExifInterface.ORIENTATION_TRANSVERSE -> {
                    matrix.setRotate(-90f)
                    matrix.postScale(-1f, 1f)
                }
                ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(270f)
            }
            if (!matrix.isIdentity) {
                val oriented = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, matrix, true)
                if (oriented !== bmp) bmp.recycle()
                bmp = oriented
            }

            val edge = 2560
            val maxEdge = maxOf(bmp.width, bmp.height)
            if (maxEdge > edge) {
                val scale = edge.toFloat() / maxEdge
                val nw = (bmp.width * scale).toInt().coerceAtLeast(1)
                val nh = (bmp.height * scale).toInt().coerceAtLeast(1)
                val scaled = Bitmap.createScaledBitmap(bmp, nw, nh, true)
                if (scaled !== bmp) bmp.recycle()
                bmp = scaled
            }
            var quality = 86
            var bytes: ByteArray
            do {
                val bos = ByteArrayOutputStream()
                if (!bmp.compress(Bitmap.CompressFormat.JPEG, quality, bos)) {
                    throw Exception("图片压缩失败")
                }
                bytes = bos.toByteArray()
                quality -= 12
            } while (bytes.size > 10 * 1024 * 1024 && quality >= 40)
            width = bmp.width
            height = bmp.height
            if (bytes.size > 10 * 1024 * 1024) throw Exception("图片压缩后仍超过 10MB")
            return hashMapOf(
                "bytes" to bytes,
                "width" to width,
                "height" to height,
                "format" to "jpeg"
            )
        } finally {
            if (!bmp.isRecycled) bmp.recycle()
        }

    }

    companion object {
        private const val MAX_PICK_BYTES = 50 * 1024 * 1024
    }

    private fun saveToGallery(path: String, mime: String, isVideo: Boolean, name: String): String {
        val src = File(path)
        if (!src.exists()) throw Exception("文件不存在")
        val safeName = name.substringAfterLast('/')
            .substringAfterLast('\\')
            .replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), "_")
            .trim().trim('.')
            .take(120)
            .ifBlank { "Awe_${System.currentTimeMillis()}.${if (isVideo) "mp4" else "jpg"}" }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    if (isVideo) Environment.DIRECTORY_MOVIES + "/Awe"
                    else Environment.DIRECTORY_PICTURES + "/Awe"
                )
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val collection = if (isVideo) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            val uri = contentResolver.insert(collection, values)
                ?: throw Exception("无法创建相册条目")
            try {
                contentResolver.openOutputStream(uri, "w")?.use { out ->
                    src.inputStream().use { input -> input.copyTo(out) }
                    out.flush()
                } ?: throw Exception("无法写入相册")
                val publishValues = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                val updated = contentResolver.update(uri, publishValues, null, null)
                if (updated <= 0) throw Exception("相册文件发布失败")
                return "ok"
            } catch (e: Exception) {
                try { contentResolver.delete(uri, null, null) } catch (_: Exception) {}
                throw e
            }
        }
        @Suppress("DEPRECATION")
        val dir = File(
            Environment.getExternalStoragePublicDirectory(
                if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
            ),
            "Awe"
        )
        if (!dir.exists() && !dir.mkdirs()) throw Exception("无法创建相册目录")
        val dst = File(dir, safeName)
        try {
            FileOutputStream(dst).use { out -> src.inputStream().use { it.copyTo(out) } }
            android.media.MediaScannerConnection.scanFile(this, arrayOf(dst.absolutePath), arrayOf(mime), null)
            return "ok"
        } catch (e: Exception) {
            try { if (dst.exists()) dst.delete() } catch (_: Exception) {}
            throw e
        }
    }

    override fun onDestroy() {
        pendingPick?.let {
            try { it.error("ACTIVITY_DESTROYED", "图片选择操作已中断", null) } catch (_: Exception) {}
            pendingPick = null
        }
        ioExecutor.shutdown()
        super.onDestroy()
    }
}
