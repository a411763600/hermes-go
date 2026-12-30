package com.hermesgo.hermes_go

import android.app.Activity
import android.content.Intent
import android.media.MediaPlayer
import android.net.Uri
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

class Attachments(private val host: Activity) : MethodChannel.MethodCallHandler {
    private var pending: MethodChannel.Result? = null
    private var photo: File? = null
    private var player: MediaPlayer? = null
    private var playing: MethodChannel.Result? = null

    fun stop(error: Boolean = false) {
        player?.release()
        player = null
        val reply = playing
        playing = null
        if (error) reply?.error("audio", null, null) else reply?.success(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "stop") { stop(); result.success(null); return }
        if (call.method == "play") {
            stop()
            playing = result
            try {
                val file = File.createTempFile("play", ".m4a", host.cacheDir)
                try {
                    file.writeBytes(call.arguments as ByteArray)
                    val p = MediaPlayer()
                    player = p
                    p.setDataSource(file.absolutePath)
                    p.setOnPreparedListener { if (it === player) it.start() }
                    p.setOnCompletionListener { if (it === player) stop() }
                    p.setOnErrorListener { mp, _, _ -> if (mp === player) stop(true); true }
                    p.prepareAsync()
                } finally { file.delete() }
            } catch (_: Exception) { stop(true) }
            return
        }
        if (pending != null) { result.error("busy", null, null); return }
        try {
            pending = result
            val intent = if (call.method == "camera") {
                val dir = File(host.cacheDir,"camera").apply { mkdirs() }
                val f = File.createTempFile("IMG_", ".jpg", dir)
                photo = f
                val uri = FileProvider.getUriForFile(host, host.packageName + ".camera", f)
                Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                    putExtra(MediaStore.EXTRA_OUTPUT, uri)
                    addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            } else Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                type = if (call.method == "album") "image/*" else "*/*"
                addCategory(Intent.CATEGORY_OPENABLE)
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true)
            }
            host.startActivityForResult(intent,6308)
        } catch (_: Exception) {
            pending = null
            photo?.delete()
            photo = null
            result.error("picker",null,null)
        }
    }

    fun selected(code: Int, data: Intent?) {
        val reply = pending ?: return
        val camera = photo
        photo = null
        if (code != Activity.RESULT_OK) {
            camera?.delete()
            pending = null
            reply.success(null)
            return
        }
        Thread {
            try {
                val resolver = host.contentResolver
                val clip = data?.clipData
                val uris = when {
                    camera != null -> listOf(Uri.fromFile(camera))
                    clip != null -> (0 until clip.itemCount).map { requireNotNull(clip.getItemAt(it).uri) }
                    else -> listOf(requireNotNull(data?.data))
                }
                require(uris.size in 1..6)
                var total = 0
                val items = uris.map { uri ->
                    require(camera != null || uri.scheme == "content")
                    val name = camera?.name ?: resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME),null,null,null)?.use {
                        if (it.moveToFirst()) it.getString(0) else null
                    } ?: "file"
                    val bytes = requireNotNull(camera?.inputStream() ?: resolver.openInputStream(uri)).use { stream ->
                        val out = ByteArrayOutputStream()
                        val buf = ByteArray(65536)
                        while (true) {
                            val count = stream.read(buf)
                            if (count < 0) break
                            total += count
                            require(total <= 12 * 1024 * 1024)
                            out.write(buf,0,count)
                        }
                        out.toByteArray()
                    }
                    require(bytes.isNotEmpty())
                    mapOf("name" to name, "bytes" to bytes)
                }
                host.runOnUiThread { pending = null; reply.success(items) }
            } catch (_: Exception) {
                host.runOnUiThread { pending = null; reply.error("read",null,null) }
            } finally { camera?.delete() }
        }.start()
    }
}
