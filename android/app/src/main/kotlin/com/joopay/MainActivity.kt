package com.joopay

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val PRINTER_CHANNEL = "com.simplepos/pax_printer"
    }

    private var sunmiPrinterHelper: SunmiPrinterHelper? = null
    private var paxPrinterHelper: PaxPrinterHelper? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val sunmiHelper = SunmiPrinterHelper(this).also {
            sunmiPrinterHelper = it
            it.bind()
        }
        val paxHelper = PaxPrinterHelper(this).also {
            paxPrinterHelper = it
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PRINTER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "printText" -> {
                    val content = call.argument<String>("content") ?: ""
                    val printerType = call.argument<String>("printerType") ?: "pax_builtin"
                    val paperWidthMm = call.argument<Int>("paperWidthMm") ?: 58

                    when (printerType) {
                        "sunmi_builtin" -> {
                            sunmiHelper.printText(content, paperWidthMm) { success, message ->
                                result.success(
                                    mapOf(
                                        "success" to success,
                                        "nativePrinter" to "sunmi",
                                        "message" to message,
                                    ),
                                )
                            }
                        }
                        "pax_builtin" -> {
                            paxHelper.printText(content, paperWidthMm) { success, message ->
                                result.success(
                                    mapOf(
                                        "success" to success,
                                        "nativePrinter" to "pax",
                                        "message" to message,
                                    ),
                                )
                            }
                        }
                        else -> result.notImplemented()
                    }
                }
                "getSunmiPrinterStatus" -> {
                    sunmiHelper.getStatus { statusMap ->
                        result.success(statusMap)
                    }
                }
                "getPaxPrinterStatus" -> {
                    paxHelper.getStatus { statusMap ->
                        result.success(statusMap)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "joopay/email",
        ).setMethodCallHandler { call, result ->
            if (call.method != "composeEmailWithAttachment") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val to = call.argument<String>("to")?.trim().orEmpty()
            val subject = call.argument<String>("subject").orEmpty()
            val body = call.argument<String>("body").orEmpty()
            val filePath = call.argument<String>("filePath").orEmpty()

            if (to.isEmpty() || filePath.isEmpty()) {
                result.error("invalid_args", "Email or attachment path missing.", null)
                return@setMethodCallHandler
            }

            try {
                val file = File(filePath)
                if (!file.exists()) {
                    result.error("file_missing", "Attachment file not found.", null)
                    return@setMethodCallHandler
                }

                val fileUri: Uri = FileProvider.getUriForFile(
                    this,
                    "${applicationContext.packageName}.fileprovider",
                    file,
                )

                val intent = Intent(Intent.ACTION_SEND).apply {
                    type = "application/pdf"
                    putExtra(Intent.EXTRA_EMAIL, arrayOf(to))
                    putExtra(Intent.EXTRA_SUBJECT, subject)
                    putExtra(Intent.EXTRA_TEXT, body)
                    putExtra(Intent.EXTRA_STREAM, fileUri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }

                val gmailPackage = "com.google.android.gm"
                val hasGmail = try {
                    packageManager.getPackageInfo(gmailPackage, 0)
                    true
                } catch (_: PackageManager.NameNotFoundException) {
                    false
                }

                if (hasGmail) {
                    intent.setPackage(gmailPackage)
                    startActivity(intent)
                    result.success("gmail")
                    return@setMethodCallHandler
                }

                val chooser = Intent.createChooser(intent, "Send receipt")
                startActivity(chooser)
                result.success("chooser")
            } catch (error: Exception) {
                result.error("compose_failed", error.message, null)
            }
        }
    }

    override fun onDestroy() {
        sunmiPrinterHelper?.unbind()
        sunmiPrinterHelper = null
        paxPrinterHelper?.release()
        paxPrinterHelper = null
        super.onDestroy()
    }
}
