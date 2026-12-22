package sqlite4.check

import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import sqlite4.Records
import sqlite4.Text

/** How many answers were compared with SQLite's, how many differ, and the first line that does. */
class Outcome(val name: String, val lines: Int, val wrong: Int, val first: String?)

/** The commands of tests/codec in Kotlin. [read] gives a file of the cases that apps/build.sh made. */
class Check(private val read: (String) -> List<String>) {
    fun run(): List<Outcome> = listOf(
        compare("read-varints") { line ->
            val found = Records.integerAt(unhex(line))
            if (found == null) "short" else "${found.value.toULong()} ${found.size}"
        },
        compare("write-varints") { hex(Records.bytesOf(it.toULong().toLong())) },
        compare("read-rows") { line ->
            val (wanted, record) = line.split(' ')
            Records.rowOf(unhex(record), wanted.toInt())?.joinToString(" ", transform = ::print) ?: "damaged"
        },
        compare("write-rows") { line -> hex(Records.recordOf(line.split(' ').map(::parse))!!) },
        shortThreads(),
        misuse(),
    )

    private fun compare(name: String, answer: (String) -> String): Outcome {
        val lines = read("$name.in")
        val expected = read("$name.out")
        check(lines.size == expected.size)
        val wrong = lines.indices.filter { answer(lines[it]) != expected[it] }
        return Outcome(name, lines.size, wrong.size, wrong.firstOrNull()?.let { lines[it] })
    }

    /** Threads that live for one row each, since the library keeps memory for every thread that calls it. */
    private fun shortThreads(): Outcome {
        val row = listOf(1L, -2.5, null, Text("naïve"), byteArrayOf(0, -1))
        val wrong = AtomicInteger()
        repeat(500) {
            List(4) {
                thread { if (Records.rowOf(Records.recordOf(row)!!)!!.map(::print) != row.map(::print)) wrong.incrementAndGet() }
            }.forEach { it.join() }
        }
        return Outcome("short threads", 2000, wrong.get(), null)
    }

    /** What a wrong call does, and a row with more texts than Android 7 lets C hold at once. */
    private fun misuse(): Outcome {
        fun fails(call: () -> Any?) = runCatching(call).exceptionOrNull()
        val texts = List(2000) { Text("$it") }
        val checks = listOf(
            fails { Records.integerAt(byteArrayOf(1), Int.MIN_VALUE) } is IndexOutOfBoundsException,
            fails { Records.integerAt(byteArrayOf(1), 2) } is IndexOutOfBoundsException,
            Records.integerAt(byteArrayOf(1), 1) == null,
            fails { Records.recordOf(listOf(1)) } is IllegalArgumentException,
            Records.recordOf(emptyList()) == null,
            Records.rowOf(Records.recordOf(texts)!!)!!.map { "$it" } == texts.map { "$it" },
        )
        return Outcome("wrong calls and a wide row", checks.size, checks.count { !it }, null)
    }

    private fun parse(text: String): Any? {
        val rest = text.drop(1)
        return when (text[0]) {
            'n' -> null
            'i' -> rest.toLong()
            'r' -> Double.fromBits(rest.toULong(16).toLong())
            't' -> Text(unhex(rest))
            else -> unhex(rest)
        }
    }

    private fun print(value: Any?): String = when (value) {
        null -> "n"
        is Long -> "i$value"
        is Double -> "r" + value.toRawBits().toULong().toString(16).padStart(16, '0')
        is Text -> "t" + hex(value.bytes)
        else -> "b" + hex(value as ByteArray)
    }

    private fun unhex(text: String) =
        ByteArray(text.length / 2) { (text[2 * it].digitToInt(16) * 16 + text[2 * it + 1].digitToInt(16)).toByte() }

    private fun hex(bytes: ByteArray) = buildString(2 * bytes.size) {
        for (byte in bytes) {
            append("0123456789abcdef"[byte.toInt() shr 4 and 15])
            append("0123456789abcdef"[byte.toInt() and 15])
        }
    }
}
