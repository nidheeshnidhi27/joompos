package com.joopay

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.RemoteException
import com.sunmi.peripheral.printer.InnerPrinterCallback
import com.sunmi.peripheral.printer.InnerPrinterException
import com.sunmi.peripheral.printer.InnerPrinterManager
import com.sunmi.peripheral.printer.InnerResultCallback
import com.sunmi.peripheral.printer.SunmiPrinterService
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Native wrapper around Sunmi's InnerPrinterManager (com.sunmi:printerlibrary)
 * for Sunmi handheld & desktop POS terminals (e.g., V2, V2s, V3, V3 Mix, T2, P2).
 */
class SunmiPrinterHelper(private val context: Context) {

    @Volatile
    private var printerService: SunmiPrinterService? = null

    @Volatile
    private var isBound: Boolean = false

    private val mainHandler = Handler(Looper.getMainLooper())
    private val pendingBindCallbacks = CopyOnWriteArrayList<(SunmiPrinterService?) -> Unit>()

    private val innerPrinterCallback = object : InnerPrinterCallback() {
        override fun onConnected(service: SunmiPrinterService?) {
            printerService = service
            isBound = service != null
            val callbacks = ArrayList(pendingBindCallbacks)
            pendingBindCallbacks.clear()
            callbacks.forEach { cb -> mainHandler.post { cb(service) } }
        }

        override fun onDisconnected() {
            printerService = null
            isBound = false
        }
    }

    /**
     * Pre-binds to the Sunmi inner printer AIDL service (`woyou.aidlservice.jiuiv5`).
     * Safe to call on non-Sunmi Android devices (no-op if service is absent).
     */
    fun bind(): Boolean {
        if (printerService != null) return true
        return try {
            val result = InnerPrinterManager.getInstance()
                .bindService(context.applicationContext, innerPrinterCallback)
            isBound = result
            result
        } catch (_: InnerPrinterException) {
            isBound = false
            false
        } catch (_: Exception) {
            isBound = false
            false
        }
    }

    fun unbind() {
        if (!isBound && printerService == null) return
        try {
            InnerPrinterManager.getInstance()
                .unBindService(context.applicationContext, innerPrinterCallback)
        } catch (_: Exception) {
            // Ignore unbind errors during activity teardown
        } finally {
            printerService = null
            isBound = false
            pendingBindCallbacks.clear()
        }
    }

    private fun withService(
        timeoutMs: Long = 3500L,
        action: (SunmiPrinterService?) -> Unit
    ) {
        val current = printerService
        if (current != null) {
            action(current)
            return
        }

        val completed = AtomicBoolean(false)
        val wrapper: (SunmiPrinterService?) -> Unit = { svc ->
            if (completed.compareAndSet(false, true)) {
                action(svc)
            }
        }
        pendingBindCallbacks.add(wrapper)

        val bindRequested = bind()
        if (!bindRequested) {
            pendingBindCallbacks.remove(wrapper)
            if (completed.compareAndSet(false, true)) {
                mainHandler.post { action(null) }
            }
            return
        }

        mainHandler.postDelayed({
            if (completed.compareAndSet(false, true)) {
                pendingBindCallbacks.remove(wrapper)
                action(printerService)
            }
        }, timeoutMs)
    }

    fun getStatus(callback: (Map<String, Any>) -> Unit) {
        withService(timeoutMs = 2000L) { service ->
            if (service == null) {
                callback(
                    mapOf(
                        "available" to false,
                        "connected" to false,
                        "statusCode" to -1,
                        "statusMessage" to "Sunmi built-in printer service not found on this device.",
                        "printerModel" to "",
                        "paperSpec" to ""
                    )
                )
                return@withService
            }

            try {
                val state = service.updatePrinterState()
                val model = try {
                    service.printerModal ?: "Sunmi"
                } catch (_: Exception) {
                    "Sunmi"
                }
                val paper = try {
                    when (service.printerPaper) {
                        0 -> "80mm"
                        1 -> "58mm"
                        else -> "58mm"
                    }
                } catch (_: Exception) {
                    "58mm"
                }
                callback(
                    mapOf(
                        "available" to true,
                        "connected" to true,
                        "statusCode" to state,
                        "statusMessage" to describePrinterState(state),
                        "printerModel" to model,
                        "paperSpec" to paper
                    )
                )
            } catch (e: Exception) {
                callback(
                    mapOf(
                        "available" to true,
                        "connected" to false,
                        "statusCode" to -1,
                        "statusMessage" to "Failed to query Sunmi printer: ${e.message}",
                        "printerModel" to "",
                        "paperSpec" to ""
                    )
                )
            }
        }
    }

    fun printText(
        content: String,
        paperWidthMm: Int = 58,
        callback: (success: Boolean, message: String) -> Unit
    ) {
        withService { service ->
            if (service == null) {
                callback(
                    false,
                    "Sunmi built-in printer not available. Make sure you are running on a Sunmi device."
                )
                return@withService
            }

            try {
                val state = service.updatePrinterState()
                if (state != 1 && state != 2) {
                    callback(false, describePrinterState(state))
                    return@withService
                }

                val replied = AtomicBoolean(false)
                fun finish(ok: Boolean, msg: String) {
                    if (replied.compareAndSet(false, true)) {
                        mainHandler.post { callback(ok, msg) }
                    }
                }

                val normalizedText = if (content.endsWith("\n")) content else "$content\n"
                // Standard 24px thermal font renders 32 chars/line on 58mm and 48 chars/line on 80mm
                val fontSize = 24f

                service.enterPrinterBuffer(true)
                service.printerInit(null)
                service.setAlignment(0, null)
                service.setFontSize(fontSize, null)
                service.printText(normalizedText, null)
                service.lineWrap(4, null)

                val resultCallback = object : InnerResultCallback() {
                    override fun onRunResult(isSuccess: Boolean) {
                        if (!isSuccess) {
                            finish(false, "Sunmi printer rejected print command.")
                        }
                    }

                    override fun onReturnString(result: String?) {
                        // Not used for text print
                    }

                    override fun onRaiseException(code: Int, msg: String?) {
                        finish(false, "Sunmi printer error ($code): ${msg ?: "Unknown error"}")
                    }

                    override fun onPrintResult(code: Int, msg: String?) {
                        if (code == 0) {
                            // Attempt auto-cut on desktop terminals (e.g. T2/V3 Mix); safely ignored on handhelds
                            try {
                                service.cutPaper(null)
                            } catch (_: Exception) {
                            }
                            finish(true, "Printed on Sunmi built-in printer (${paperWidthMm}mm).")
                        } else {
                            finish(
                                false,
                                "Sunmi print failed ($code): ${msg ?: describePrinterState(code)}"
                            )
                        }
                    }
                }

                service.exitPrinterBufferWithCallback(true, resultCallback)

                // Safety timeout in case a firmware version completes silently without invoking onPrintResult
                mainHandler.postDelayed({
                    finish(true, "Sent to Sunmi built-in printer (${paperWidthMm}mm).")
                }, 8000L)
            } catch (e: RemoteException) {
                callback(false, "Sunmi printer communication error: ${e.message}")
            } catch (e: Exception) {
                callback(false, "Sunmi printer error: ${e.message}")
            }
        }
    }

    private fun describePrinterState(state: Int): String = when (state) {
        1 -> "Sunmi printer is ready."
        2 -> "Sunmi printer is initializing."
        3 -> "Sunmi printer communication error."
        4 -> "Sunmi printer is out of paper."
        5 -> "Sunmi printer is overheated."
        6 -> "Sunmi printer cover is open."
        7 -> "Sunmi printer cutter error."
        8 -> "Sunmi printer cutter recovered."
        9 -> "Sunmi printer black mark not detected."
        505 -> "No Sunmi built-in printer detected."
        507 -> "Sunmi printer firmware update failed."
        else -> "Sunmi printer abnormal state (code $state)."
    }
}
