import CSqlite4

/// A column of a row. A text may be any bytes in SQLite, though it nearly always is UTF-8.
enum Value: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text([UInt8])
    case blob([UInt8])
}

/// SQLite's rows as bytes. Any thread may call these.
enum Records {
    /// The variable-length integer at the start of the bytes and its length, or nil if they end too early.
    static func integer(in bytes: [UInt8]) -> (value: UInt64, size: Int)? {
        var value: UInt64 = 0
        let size = sqlite4_varint_read(bytes, bytes.count, &value)
        return size == 0 ? nil : (value, size)
    }

    static func bytes(of integer: UInt64) -> [UInt8] {
        [UInt8](unsafeUninitializedCapacity: 9) { bytes, count in
            count = sqlite4_varint_write(bytes.baseAddress, 9, integer)
        }
    }

    /// The first `wanted` columns of a record, or nil if they are damaged.
    static func row(of record: [UInt8], wanted: Int = .max) -> [Value]? {
        // The row borrows the record, so it lives only inside this closure.
        record.withUnsafeBufferPointer { bytes in
            let row = sqlite4_row_new()
            defer { sqlite4_row_free(row) }
            guard sqlite4_row_read(row, bytes.baseAddress, bytes.count, max(wanted, 0)) else { return nil }
            return (0..<sqlite4_row_columns(row)).map { value(row, $0) }
        }
    }

    /// A row's record, or nil if SQLite allows none: the row has no columns, or it is too long.
    static func record(of values: [Value]) -> [UInt8]? {
        // The row borrows texts and blobs, so all of them stay in one place until it is freed.
        var together: [UInt8] = []
        for case .text(let bytes) in values { together += bytes }
        let blobs = together.count
        for case .blob(let bytes) in values { together += bytes }
        return together.withUnsafeBufferPointer { lent in
            let row = sqlite4_row_new()
            defer { sqlite4_row_free(row) }
            var text = 0, blob = blobs
            for value in values {
                switch value {
                case .null: sqlite4_row_add_null(row)
                case .integer(let number): sqlite4_row_add_integer(row, number)
                case .real(let number): sqlite4_row_add_real(row, number)
                case .text(let bytes):
                    sqlite4_row_add_text(row, lent.baseAddress.map { $0 + text }, bytes.count)
                    text += bytes.count
                case .blob(let bytes):
                    sqlite4_row_add_blob(row, lent.baseAddress.map { $0 + blob }, bytes.count)
                    blob += bytes.count
                }
            }
            let size = sqlite4_row_size(row)
            guard size > 0 else { return nil }
            return [UInt8](unsafeUninitializedCapacity: size) { bytes, count in
                count = sqlite4_row_write(row, bytes.baseAddress, size)
            }
        }
    }

    private static func value(_ row: OpaquePointer, _ column: Int) -> Value {
        var size = 0
        switch Int(sqlite4_row_kind(row, column)) {
        case SQLITE4_INTEGER: return .integer(sqlite4_row_integer(row, column))
        case SQLITE4_REAL: return .real(sqlite4_row_real(row, column))
        case SQLITE4_TEXT:
            let bytes = sqlite4_row_bytes(row, column, &size)
            return .text(Array(UnsafeBufferPointer(start: bytes, count: size)))
        case SQLITE4_BLOB:
            let bytes = sqlite4_row_bytes(row, column, &size)
            return .blob(Array(UnsafeBufferPointer(start: bytes, count: size)))
        default: return .null
        }
    }
}
