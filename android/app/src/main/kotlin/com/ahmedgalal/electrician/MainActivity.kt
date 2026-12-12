package com.ahmedgalal.electrician

import android.content.Intent
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "electrician/pdf_files").setMethodCallHandler { call, result ->
            if (call.method != "open") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val root = File(cacheDir, "electrician_pdf").canonicalFile
                val file = File(requireNotNull(call.argument<String>("path"))).canonicalFile
                require(file.path.startsWith(root.path + File.separator) && file.isFile && file.extension == "pdf")
                val uri = FileProvider.getUriForFile(this, "$packageName.pdf_files", file)
                val intent = Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/pdf").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                startActivity(intent)
                result.success(null)
            } catch (e: Exception) {
                result.error("PDF_OPEN_FAILED", "No PDF viewer or the file could not be opened", null)
            }
        }
        // FLAG_SECURE for the lock screen only (V2.2 §22.6).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "electrician/secure").setMethodCallHandler { call, result ->
            if (call.method != "setSecure") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            runOnUiThread {
                try {
                    if (call.arguments == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                } catch (e: Exception) {
                    result.error("SECURE_FAILED", "Could not change the secure flag", null)
                }
            }
        }
    }
}
