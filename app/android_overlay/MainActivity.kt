package com.pairjet.pair_jet

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "pairjet/files")
            .setMethodCallHandler { call, result ->
                if (call.method == "open") {
                    try {
                        val uri = Uri.parse(call.argument<String>("uri"))
                        startActivity(Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, contentResolver.getType(uri))
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("open", e.message, null)
                    }
                    return@setMethodCallHandler
                }
                if (call.method != "save") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val source = File(call.argument<String>("source")!!)
                val path = call.argument<String>("path")!!
                thread {
                    try {
                        val saved = save(source, path)
                        runOnUiThread { result.success(saved) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("save", e.message, null) }
                    }
                }
            }
    }

    private fun save(source: File, path: String): String {
        val folder = path.substringBeforeLast('/', "")
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, path.substringAfterLast('/'))
            put(MediaStore.Downloads.RELATIVE_PATH,
                if (folder.isEmpty()) "Download/PairJet" else "Download/PairJet/$folder")
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(
            MediaStore.Downloads.EXTERNAL_CONTENT_URI, values
        ) ?: error("Cannot create file")
        try {
            contentResolver.openOutputStream(uri)!!.use { out ->
                source.inputStream().use { it.copyTo(out) }
            }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            return uri.toString()
        } catch (e: Exception) {
            contentResolver.delete(uri, null, null)
            throw e
        }
    }
}
