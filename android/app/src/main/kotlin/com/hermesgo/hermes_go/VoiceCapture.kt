package com.hermesgo.hermes_go

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.media.MediaRecorder
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class VoiceCapture(private val host: Activity) : MethodChannel.MethodCallHandler {
    private val file = File(host.cacheDir, "hermes-dictation.m4a")
    private val mic = Manifest.permission.RECORD_AUDIO
    private var pending: MethodChannel.Result? = null
    private var recorder: MediaRecorder? = null
    init { file.delete() }

    fun permissionResult() {
        pending?.success(host.checkSelfPermission(mic) == PackageManager.PERMISSION_GRANTED)
        pending = null
    }

    fun cancel() {
        val current = recorder
        recorder = null
        runCatching { current?.release() }
        file.delete()
    }

    @Suppress("DEPRECATION")
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "permission" -> {
                    if (pending != null) return result.error("busy", null, null)
                    pending = result
                    if (host.checkSelfPermission(mic) == PackageManager.PERMISSION_GRANTED) permissionResult()
                    else host.requestPermissions(arrayOf(mic), 6201)
                }
                "start" -> {
                    cancel()
                    val r = MediaRecorder()
                    recorder = r
                    r.setAudioSource(MediaRecorder.AudioSource.MIC)
                    r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                    r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                    r.setAudioSamplingRate(16000)
                    r.setAudioEncodingBitRate(48000)
                    r.setAudioChannels(1)
                    r.setMaxDuration(185000)
                    r.setOutputFile(file.absolutePath)
                    r.prepare()
                    r.start()
                    result.success(null)
                }
                "level" -> result.success(checkNotNull(recorder).maxAmplitude)
                "stop" -> {
                    checkNotNull(recorder).stop()
                    check(file.length() in 1L..2000000L)
                    val bytes = file.readBytes()
                    cancel()
                    result.success(bytes)
                }
                "cancel" -> { cancel(); result.success(null) }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            pending = null
            cancel()
            result.error("voice", null, null)
        }
    }
}
