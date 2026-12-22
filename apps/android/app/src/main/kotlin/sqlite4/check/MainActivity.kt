package sqlite4.check

import android.app.Activity
import android.os.Build
import android.os.Bundle
import android.system.Os
import android.system.OsConstants
import android.util.Log
import android.widget.TextView
import kotlin.concurrent.thread

/** Compares the library's answers with SQLite's and shows the outcome. tests/phones.sh reads it from the log. */
class MainActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val view = TextView(this).apply {
            textSize = 18f
            setPadding(48, 160, 48, 48)
            text = "Comparing with SQLite…"
        }
        setContentView(view)
        thread {
            val start = System.nanoTime()
            val outcomes = Check { name -> assets.open(name).bufferedReader().readLines() }.run()
            val seconds = (System.nanoTime() - start) / 1e9
            val lines = outcomes.map { "${it.name}: ${it.lines} lines, ${it.wrong} differ" + (it.first?.let { line -> "\n  $line" } ?: "") }
            val page = Os.sysconf(OsConstants._SC_PAGESIZE) / 1024
            val total = "${outcomes.sumOf { it.lines }} lines, ${outcomes.sumOf { it.wrong }} differ"
            (lines + "TOTAL $total").forEach { Log.i("sqlite4", it) }
            val device = "${Build.MODEL}, Android ${Build.VERSION.RELEASE}, ${Build.SUPPORTED_ABIS[0]}, pages of $page KiB"
            runOnUiThread {
                view.text = (listOf("The library from Kotlin, against SQLite 3.55.0", device, "") + lines +
                    listOf("", "Total: $total", "%.1f seconds".format(seconds))).joinToString("\n")
            }
        }
    }
}
