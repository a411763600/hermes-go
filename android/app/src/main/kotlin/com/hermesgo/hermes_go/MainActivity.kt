package com.hermesgo.hermes_go

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val filesBridge by lazy { Attachments(this) }
    private val voice by lazy { VoiceCapture(this) }
    override fun onStop() {
        voice.cancel()
        filesBridge.stop()
        super.onStop()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 6201) voice.permissionResult()
    }

    private val selectCertificate = 6297
    private var pending: MethodChannel.Result? = null
    private val vault by lazy { LoginVault(applicationContext) }
    private val worker = Executors.newSingleThreadExecutor()

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hermes_go/files")
            .setMethodCallHandler(filesBridge)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hermes_go/voice")
            .setMethodCallHandler(voice)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hermes_go/connection")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "background" -> result.success(moveTaskToBack(true))
                        "vault" -> {
                            val args = call.arguments as Map<*, *>
                            worker.execute {
                                try {
                                    val value = vault.handle(args["action"] as String, args)
                                    runOnUiThread { result.success(value) }
                                } catch (_: Exception) {
                                    runOnUiThread { result.error("vault", null, null) }
                                }
                            }
                        }
                        "certificate" -> {
                            if (pending != null) {
                                result.error("busy", null, null)
                                return@setMethodCallHandler
                            }
                            val picker = Intent(Intent.ACTION_OPEN_DOCUMENT)
                                .addCategory(Intent.CATEGORY_OPENABLE)
                                .setType("*/*")
                            pending = result
                            startActivityForResult(picker, selectCertificate)
                        }
                        "browser" -> {
                            val uri = Uri.parse(call.arguments as String)
                            require(uri.scheme == "https" && !uri.host.isNullOrEmpty() &&
                                uri.userInfo == null && uri.query == null && uri.fragment == null)
                            startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    if (call.method == "certificate") pending = null
                    result.error("unavailable", null, null)
                }
            }
    }

    @Deprecated("Android activity result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 6308) {
            filesBridge.selected(resultCode, data)
            return
        }
        if (requestCode != selectCertificate) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val reply = pending ?: return
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || uri.scheme != "content") {
            reply.success(null)
            return
        }
        Thread {
            try {
                val bytes = requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(4096)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        require(output.size() + count <= 32768)
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                }
                runOnUiThread { reply.success(bytes) }
            } catch (_: Exception) {
                runOnUiThread { reply.error("file", null, null) }
            }
        }.start()
    }
}
