package com.joopay

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val TAG = "JOOMPOS_Main"
        private const val PRINTER_CHANNEL = "com.simplepos/pax_printer"
        private const val PAX_APP_TO_APP_CHANNEL = "com.joopay/pax_app_to_app"
        private const val STS_PAX_PROD_PACKAGE = "com.stspayments.pax.v2"
        private const val STS_PAX_TEST_PACKAGE = "com.stspayments.pax.v2.test"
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
            PAX_APP_TO_APP_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "launchPaxPaymentApp" -> {
                    val requestedPkg = call.argument<String>("packageName")?.trim().orEmpty()
                    val candidates = buildList {
                        if (requestedPkg.isNotEmpty()) add(requestedPkg)
                        if (!contains(STS_PAX_PROD_PACKAGE)) add(STS_PAX_PROD_PACKAGE)
                        if (!contains(STS_PAX_TEST_PACKAGE)) add(STS_PAX_TEST_PACKAGE)
                    }
                    val launchedPkg = launchFirstInstalledPackage(candidates)
                    if (launchedPkg != null) {
                        result.success(
                            mapOf(
                                "launched" to true,
                                "packageName" to launchedPkg,
                            ),
                        )
                    } else {
                        result.success(
                            mapOf(
                                "launched" to false,
                                "reason" to "not_installed",
                            ),
                        )
                    }
                }
                "bringAppToForeground" -> {
                    try {
                        val resumeIntent = Intent(this, MainActivity::class.java).apply {
                            action = Intent.ACTION_MAIN
                            addCategory(Intent.CATEGORY_LAUNCHER)
                            addFlags(
                                Intent.FLAG_ACTIVITY_NEW_TASK or
                                    Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
                            )
                        }
                        startActivity(resumeIntent)
                        result.success(true)
                    } catch (e: Exception) {
                        Log.w(TAG, "bringAppToForeground failed: ${e.message}")
                        result.success(false)
                    }
                }
                "isPaxPaymentAppInstalled" -> {
                    val requestedPkg = call.argument<String>("packageName")?.trim().orEmpty()
                    val candidates = buildList {
                        if (requestedPkg.isNotEmpty()) add(requestedPkg)
                        if (!contains(STS_PAX_PROD_PACKAGE)) add(STS_PAX_PROD_PACKAGE)
                        if (!contains(STS_PAX_TEST_PACKAGE)) add(STS_PAX_TEST_PACKAGE)
                    }
                    val found = candidates.firstOrNull { isPackageInstalled(it) }
                    result.success(
                        mapOf(
                            "installed" to (found != null),
                            "packageName" to found,
                        ),
                    )
                }
                "openPaxMarketplaceDetail" -> {
                    val targetPkg = call.argument<String>("packageName")?.trim()
                        ?.takeIf { it.isNotEmpty() } ?: STS_PAX_PROD_PACKAGE
                    val opened = openPaxMarketplaceDetail(targetPkg)
                    result.success(opened)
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

    private fun isPackageInstalled(packageName: String): Boolean {
        return try {
            packageManager.getPackageInfo(packageName, 0)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun launchFirstInstalledPackage(candidates: List<String>): String? {
        for (pkg in candidates) {
            try {
                var launchIntent = packageManager.getLaunchIntentForPackage(pkg)
                if (launchIntent == null && isPackageInstalled(pkg)) {
                    // Fallback: resolve any launchable MAIN activity inside the package
                    val query = Intent(Intent.ACTION_MAIN).setPackage(pkg)
                    val matches = packageManager.queryIntentActivities(query, 0)
                    val firstActivity = matches.firstOrNull()?.activityInfo
                    if (firstActivity != null) {
                        launchIntent = Intent(Intent.ACTION_MAIN).apply {
                            setClassName(firstActivity.packageName, firstActivity.name)
                        }
                    }
                }
                if (launchIntent != null) {
                    launchIntent.addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP or
                            Intent.FLAG_ACTIVITY_REORDER_TO_FRONT,
                    )
                    startActivity(launchIntent)
                    Log.i(TAG, "Launched PAX payment app via App-to-App Intent: $pkg")
                    return pkg
                }
            } catch (e: Exception) {
                Log.w(TAG, "Failed launching PAX package $pkg: ${e.message}")
            }
        }
        return null
    }

    private fun openPaxMarketplaceDetail(packageName: String): Boolean {
        return try {
            val uri = Uri.parse("market://detail?id=$packageName")
            val intent = Intent(Intent.ACTION_VIEW, uri).apply {
                setClassName(
                    "com.pax.market.android.app",
                    "com.pax.market.android.app.presentation.search.view.activity.SearchAppDetailActivity",
                )
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            Log.w(TAG, "PAXSTORE Marketplace not found: ${e.message}")
            false
        } catch (e: Exception) {
            Log.w(TAG, "openPaxMarketplaceDetail failed: ${e.message}")
            false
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
