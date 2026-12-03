package com.joopay

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.os.Handler
import android.os.Looper
import com.pax.dal.IDAL
import com.pax.dal.IPrinter
import com.pax.dal.exceptions.PrinterDevException
import com.pax.neptunelite.api.NeptuneLiteUser
import java.util.concurrent.Executors
import kotlin.math.ceil
import kotlin.math.max

/**
 * Native wrapper around PAX NeptuneLite SDK (`com.pax.neptunelite.api.NeptuneLiteUser` / `IPrinter`)
 * for PAX Android POS terminals (e.g., A920, A920Pro, A910, A930, E700).
 *
 * Renders receipt / KOT text into a crisp monochrome bitmap at exact paper width
 * (384px for 58mm, 576px for 80mm) so currency symbols (£, $, €, ₹) and column alignment
 * print accurately with zero line wrapping.
 */
class PaxPrinterHelper(private val context: Context) {

    @Volatile
    private var cachedDal: IDAL? = null

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private fun getPrinter(): IPrinter? {
        return try {
            val dal = cachedDal ?: NeptuneLiteUser.getInstance()
                .getDal(context.applicationContext)
                ?.also { cachedDal = it }
            dal?.printer
        } catch (_: Throwable) {
            null
        }
    }

    fun getStatus(callback: (Map<String, Any>) -> Unit) {
        executor.execute {
            val resultMap: Map<String, Any> = try {
                val printer = getPrinter()
                if (printer == null) {
                    mapOf(
                        "available" to false,
                        "connected" to false,
                        "statusCode" to -1,
                        "statusMessage" to "PAX NeptuneLite printer service not found on this device.",
                    )
                } else {
                    printer.init()
                    val status = printer.status
                    mapOf(
                        "available" to true,
                        "connected" to (status == 0),
                        "statusCode" to status,
                        "statusMessage" to describeStatus(status),
                    )
                }
            } catch (e: PrinterDevException) {
                mapOf(
                    "available" to true,
                    "connected" to false,
                    "statusCode" to e.errCode,
                    "statusMessage" to "PAX printer error (${e.errCode}): ${e.errMsg ?: e.message}",
                )
            } catch (t: Throwable) {
                mapOf(
                    "available" to false,
                    "connected" to false,
                    "statusCode" to -1,
                    "statusMessage" to "PAX printer unavailable: ${t.message ?: t.javaClass.simpleName}",
                )
            }
            mainHandler.post { callback(resultMap) }
        }
    }

    fun printText(
        content: String,
        paperWidthMm: Int = 58,
        callback: (success: Boolean, message: String) -> Unit,
    ) {
        executor.execute {
            var bitmap: Bitmap? = null
            try {
                val printer = getPrinter()
                if (printer == null) {
                    postCallback(
                        callback,
                        false,
                        "PAX built-in printer not available. Make sure you are running on a PAX terminal with NeptuneLite installed.",
                    )
                    return@execute
                }

                printer.init()
                val preStatus = printer.status
                if (preStatus != 0) {
                    postCallback(callback, false, describeStatus(preStatus))
                    return@execute
                }

                // Medium-dark thermal contrast (0..4; 3 is crisp on PAX A920 / A920Pro)
                try {
                    printer.setGray(3)
                } catch (_: Throwable) {
                }

                bitmap = renderReceiptBitmap(content, paperWidthMm)
                if (bitmap != null) {
                    // Print in vertical bands of <= 1200px to avoid PAX print buffer overflow on long receipts
                    val maxBandHeight = 1200
                    if (bitmap.height <= maxBandHeight) {
                        printer.printBitmap(bitmap)
                    } else {
                        var y = 0
                        while (y < bitmap.height) {
                            val h = minOf(maxBandHeight, bitmap.height - y)
                            val slice = Bitmap.createBitmap(bitmap, 0, y, bitmap.width, h)
                            try {
                                printer.printBitmap(slice)
                            } finally {
                                slice.recycle()
                            }
                            y += h
                        }
                    }
                } else {
                    printer.printStr(content, null)
                }

                // Feed paper past tear bar cleanly
                printer.step(120)

                val resultCode = printer.start()
                if (resultCode == 0) {
                    // Attempt auto-cut on PAX desktop models; safely ignored on handheld A920/A920Pro
                    try {
                        printer.cutPaper(0)
                    } catch (_: Throwable) {
                    }
                    postCallback(
                        callback,
                        true,
                        "Printed on PAX built-in printer (${paperWidthMm}mm).",
                    )
                } else {
                    postCallback(callback, false, describeStatus(resultCode))
                }
            } catch (e: PrinterDevException) {
                postCallback(
                    callback,
                    false,
                    "PAX printer error (${e.errCode}): ${e.errMsg ?: e.message ?: "Unknown error"}",
                )
            } catch (t: Throwable) {
                postCallback(
                    callback,
                    false,
                    "PAX print failed: ${t.message ?: t.javaClass.simpleName}",
                )
            } finally {
                try {
                    bitmap?.recycle()
                } catch (_: Throwable) {
                }
            }
        }
    }

    fun release() {
        cachedDal = null
        executor.shutdown()
    }

    private fun postCallback(
        callback: (Boolean, String) -> Unit,
        success: Boolean,
        message: String,
    ) {
        mainHandler.post { callback(success, message) }
    }

    private fun renderReceiptBitmap(content: String, paperWidthMm: Int): Bitmap? {
        val rawLines = content.replace("\r\n", "\n").split("\n").toMutableList()
        while (rawLines.isNotEmpty() && rawLines.last().isEmpty()) {
            rawLines.removeAt(rawLines.lastIndex)
        }
        if (rawLines.isEmpty()) return null

        val widthPx = if (paperWidthMm >= 80) 576 else 384
        val horizontalPad = 8f
        val verticalPad = 10f
        val maxTextWidth = widthPx - (horizontalPad * 2f)
        val expectedChars = if (paperWidthMm >= 80) 48 else 32

        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.BLACK
            typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
            textSize = 22f
        }

        // Fit font size so the widest line (or expectedChars) fits cleanly without wrapping
        var widest = paint.measureText("0".repeat(expectedChars))
        for (line in rawLines) {
            val w = paint.measureText(if (line.isEmpty()) " " else line)
            if (w > widest) widest = w
        }
        if (widest > maxTextWidth && widest > 0f) {
            paint.textSize = max(12f, paint.textSize * (maxTextWidth / widest))
        }

        val fm = paint.fontMetrics
        val lineHeight = ceil((fm.descent - fm.ascent) * 1.25f)
        val totalHeight = max(1, ceil(verticalPad * 2f + lineHeight * rawLines.size).toInt())

        val bmp = Bitmap.createBitmap(widthPx, totalHeight, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        canvas.drawColor(Color.WHITE)

        var baselineY = verticalPad - fm.ascent
        for (line in rawLines) {
            if (line.isNotEmpty()) {
                canvas.drawText(line, horizontalPad, baselineY, paint)
            }
            baselineY += lineHeight
        }

        return bmp
    }

    private fun describeStatus(code: Int): String = when (code) {
        0 -> "PAX printer is ready."
        1 -> "PAX printer is busy. Please wait and retry."
        2 -> "PAX printer is out of paper."
        3 -> "PAX printer data format error."
        4 -> "PAX printer malfunction."
        8 -> "PAX printer is overheated."
        9 -> "PAX printer voltage is too low (charge terminal)."
        -2 -> "PAX print data packet is too long."
        -4 -> "PAX printer font library not installed."
        -16 -> "PAX printing is unfinished."
        else -> "PAX printer status error (code $code)."
    }
}
