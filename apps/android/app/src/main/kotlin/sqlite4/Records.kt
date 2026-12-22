package sqlite4

/** A text as SQLite stores it. It may be any bytes, though it nearly always is UTF-8. */
class Text(@JvmField val bytes: ByteArray) {
    constructor(text: String) : this(text.encodeToByteArray())

    override fun toString() = bytes.decodeToString()
}

/** An integer that was read, and how many bytes it takes. It is unsigned in SQLite's format. */
data class Integer(val value: Long, val size: Int)

/**
 * SQLite's rows as bytes. A column is null, a [Long], a [Double], a [Text] or a [ByteArray].
 *
 * Any thread may call these. The C functions behind them are in jni.c.
 */
object Records {
    init {
        System.loadLibrary("sqlite4")
    }

    /** The variable-length integer at [start], or null if the bytes end too early. [start] is at most their size. */
    fun integerAt(bytes: ByteArray, start: Int = 0): Integer? {
        val value = LongArray(1)
        val size = readInteger(bytes, start, value)
        return if (size == 0) null else Integer(value[0], size)
    }

    fun bytesOf(integer: Long): ByteArray = writeInteger(integer)

    /** The first [wanted] columns of a record, or null if they are damaged. */
    fun rowOf(record: ByteArray, wanted: Int = Int.MAX_VALUE): List<Any?>? = readRow(record, wanted)?.asList()

    /** A row's record, or null if SQLite allows none: the row has no columns, or it is too long. */
    fun recordOf(row: List<Any?>): ByteArray? = writeRow(row.toTypedArray())

    @JvmStatic private external fun readInteger(bytes: ByteArray, start: Int, value: LongArray): Int
    @JvmStatic private external fun writeInteger(value: Long): ByteArray
    @JvmStatic private external fun readRow(record: ByteArray, wanted: Int): Array<Any?>?
    @JvmStatic private external fun writeRow(values: Array<Any?>): ByteArray?
}
