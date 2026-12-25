package com.example.saarthi_core.media

import android.app.Activity
import android.content.Context
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import java.io.File
import java.io.FileOutputStream
import kotlin.concurrent.thread

/** A finished PDF for Android's own print window, where they choose the printer, the pages and the size. */
internal class PrintOut private constructor(private val file: File, private val name: String, private val pages: Int) : PrintDocumentAdapter() {
    override fun onLayout(old: PrintAttributes?, new: PrintAttributes, cancel: CancellationSignal?, done: LayoutResultCallback, extras: Bundle?) {
        if (cancel?.isCanceled == true) return done.onLayoutCancelled()
        // The file is as it is: another paper size does not change what is in it.
        done.onLayoutFinished(PrintDocumentInfo.Builder(name).setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT).setPageCount(pages).build(), old == null)
    }

    override fun onWrite(wanted: Array<out PageRange>, to: ParcelFileDescriptor, cancel: CancellationSignal?, done: WriteResultCallback) {
        thread(name = "saarthi-print") {
            try {
                to.use { fd -> FileOutputStream(fd.fileDescriptor).use { out -> file.inputStream().use { it.copyTo(out) } } }
                if (cancel?.isCanceled == true) done.onWriteCancelled() else done.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
            } catch (e: Exception) {
                done.onWriteFailed(e.message)
            }
        }
    }

    companion object {
        /** False where there is no printing on this phone. */
        fun open(activity: Activity, path: String, name: String, pages: Int): Boolean {
            val printing = activity.getSystemService(Context.PRINT_SERVICE) as? PrintManager ?: return false
            printing.print(name, PrintOut(File(path), name, pages), PrintAttributes.Builder().setMediaSize(PrintAttributes.MediaSize.ISO_A4).build())
            return true
        }
    }
}
