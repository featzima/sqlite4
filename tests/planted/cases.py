"""The planted bugs. Each one lists its edits, and text that the prover's refusal has to contain."""
from dataclasses import dataclass


@dataclass
class Case:
    target: str
    title: str
    refused: str | None  # None marks a harmless edit, which has to prove.
    edits: list[tuple[str, str, str]]  # (file in the crate, old text, new text)


def cat_with_buffer(size):
    """Changes the size of cat's buffer in its code and proofs, but not in what it promises."""
    return [
        ("src/main.rt", "[0; 4096]", f"[0; {size}]"),
        ("proofs/Events.antt", "size ≡ 4096", f"size ≡ {size}"),
        ("proofs/Invariants.antt", "buffer ≡ 4096", f"buffer ≡ {size}"),
        ("proofs/Lib.antt", "replicate 4096", f"replicate {size}"),
    ]


# These are Rattle's own variants of cat, from its tests/programs/variants.sh.
CAT = [
    Case("//tests/cat", "a smaller buffer", None, cat_with_buffer(2048)),
    Case("//tests/cat", "ignoring a short write", "do not join `drop count",
         [("src/main.rt", "split_at(written)", "split_at(bytes.len())")]),
    Case("//tests/cat", "stopping at an empty read", "read-count-requires", cat_with_buffer(0)),
    Case("//tests/cat", "holding back more than 4,096 bytes", "`length (bytes_read it.call)` = 4097",
         cat_with_buffer(8192)),
    Case("//tests/cat", "aborting after an error", "abort-allowed",
         [("src/main.rt", "Err(_) => 1", "Err(_) => abort()")]),
]

BYTES = [
    Case("//crates/bytes", "the other order in a sum", None,
         [("src/lib.rt", "number * 256 + byte as u64", "byte as u64 + number * 256")]),
    Case("//crates/bytes", "copying to a place that is one byte longer", "goal copy_from_slice-allowed",
         [("src/lib.rt", "bytes[start..end].copy", "bytes[start..end + 1].copy")]),
    Case("//crates/bytes", "leaving out the highest byte of a number", "goal returns-clause-wrote",
         [("src/lib.rt", "while place > start {", "while place > start + 1 {")]),
    Case("//crates/bytes", "reading the lowest byte first", "goal loop-byte-preserved",
         [("src/lib.rt", "number * 256 + byte as u64", "number + byte as u64 * 256")]),
]

VARINT = [
    Case("//crates/varint", "the same test in other words", None,
         [("src/lib.rt", "bytes.len() <= 8", "bytes.len() < 9")]),
    Case("//crates/varint", "looking one byte past the end", "goal in_bounds-bytes",
         [("src/lib.rt", "if taken >= bytes.len()", "if taken > bytes.len()")]),
    Case("//crates/varint", "seven bits from the ninth byte", "goal returns",
         [("src/lib.rt", "value * 256 + bytes[8]", "value * 128 + bytes[8]")]),
    Case("//crates/varint", "keeping the mark of a byte that isn't the last",
         "+ known.element-bytes.value) ≤ 128 ^",
         [("src/lib.rt", "(byte - 128) as u64", "byte as u64")]),
    Case("//crates/varint", "seven bytes for 2 ** 49", "`size` has goals",
         [("src/lib.rt", "value < 1 << 49", "value <= 1 << 49")]),
    Case("//crates/varint", "two bytes for 2 ** 14", "goal cast-bytes-then-value",
         [("src/lib.rt", "value < 1 << 14 {\n        bytes", "value <= 1 << 14 {\n        bytes")]),
    Case("//crates/varint", "a byte without the mark that more follow",
         "the other has `128 + 128` (found)",
         [("src/lib.rt", "(left % 128 + 128) as u8", "(left % 128) as u8")]),
    Case("//crates/varint", "seven bits in the ninth byte", "the other has `256` (found)",
         [("src/lib.rt", "(value % 256) as u8", "(value % 128) as u8")]),
]

ROWCODEC = [
    Case("//crates/rowcodec", "two tests in the other order", None,
         [("src/reading.rt", "size > record.len() as u64 || size <= start as u64",
           "size <= start as u64 || size > record.len() as u64")]),
    Case("//crates/rowcodec", "a header that ends before its first column", "`reading-read` has goals",
         [("src/reading.rt", "size <= start as u64", "size < start as u64")]),
    Case("//crates/rowcodec", "a column that ends one byte behind the record",
         "goal split_at-content-requires",
         [("src/reading.rt", "if size > contents.len() as u64 {", "if size > contents.len() as u64 + 1 {")]),
    Case("//crates/rowcodec", "accepting contents that belong to no column",
         "`reading-read_columns` has goals",
         [("src/reading.rt", "!header.is_empty() || contents.is_empty()", "true")]),
    Case("//crates/rowcodec", "losing the sign of a short integer",
         "differ only where one has `64` (expected)",
         [("src/reading.rt", "(read_number(content) << shift).cast_signed() >> shift",
           "((read_number(content) << shift) >> shift).cast_signed()")]),
    Case("//crates/rowcodec", "reading a double that is no number", "`reading-value` has goals",
         [("src/reading.rt", "if is_nan(bits) { Value::Null } else { Value::Real(bits) }", "Value::Real(bits)")]),
    Case("//crates/rowcodec", "one byte for a header of 128 bytes",
         "expected type `suc known.types.result ≤ 127`",
         [("src/writing.rt", "if types < 127 {", "if types < 128 {"),
          ("proofs/Lib.antt", "if-types-lt127", "if-types-lt128")]),
    Case("//crates/rowcodec", "a header that forgets a byte of its own length",
         "`writing-header_size` has goals",
         [("src/writing.rt", "if varint::size(header) == size { header } else { header + 1 }", "header")]),
    Case("//crates/rowcodec", "six bytes for 2 ** 47", "`writing-integer_type` has goals",
         [("src/writing.rt", "reach >= 1 << 47", "reach > 1 << 47")]),
    Case("//crates/rowcodec", "a record one byte over the limit", "`writing-size` has goals",
         [("src/writing.rt", "if size > LONGEST { None }", "if size > LONGEST + 1 { None }")]),
    Case("//crates/rowcodec", "contents over the types behind a long header",
         "one has `way.write_types-end-else-types-lt127.result`",
         [("src/writing.rt", "row);\n        write_contents(bytes, end, row)", "row);\n        write_contents(bytes, first, row)")]),
    # The same mistake in the code and in the specification. Only what is proven of the specification notices it.
    Case("//crates/rowcodec", "0 and 1 swapped, also in the specification",
         "one has `Integer (pos 0)` (expected)",
         [("src/reading.rt", "kind as i64 - 8", "9 - kind as i64"), ("specs/Lib.antt", "pos (type - 8)", "pos (9 - type)")]),
    Case("//crates/rowcodec", "five bytes for type 5, also in the specification",
         "`n` = `pos 549755813888`",
         [("src/lib.rt", "(kind >= 5)", "(kind >= 6)"),
          ("specs/Lib.antt", "(cond (eqb type 5) 6 ", "(cond (eqb type 5) 5 ")]),
]

CAPI = [
    Case("//crates/capi", "the same two tests in the other order", None,
         [("src/lib.rt", "size == 0 || size > bytes.len()", "size > bytes.len() || size == 0")]),
    # Integers
    Case("//crates/capi", "a length for an integer that is cut off", "goal returns-clause-cut",
         [("src/lib.rt", "        None => 0,\n    }\n}\n\n/// Writes `value`", "        None => bytes.len(),\n    }\n}\n\n/// Writes `value`")]),
    Case("//crates/capi", "another value where an integer is cut off", "goal returns-clause-cut",
         [("src/lib.rt", "        None => 0,\n    }\n}\n\n/// Writes `value`", "        None => {\n            *value = 0;\n            0\n        }\n    }\n}\n\n/// Writes `value`")]),
    Case("//crates/capi", "an integer's length as its value", "goal returns-clause-whole",
         [("src/lib.rt", "*value = found;", "*value = size as u64;")]),
    Case("//crates/capi", "no integer where there is just enough room", "goal returns-clause-fits",
         [("src/lib.rt", "varint::size(value) > bytes.len()", "varint::size(value) >= bytes.len()")]),
    Case("//crates/capi", "an integer where one byte is missing", "goal write-requires",
         [("src/lib.rt", "varint::size(value) > bytes.len()", "varint::size(value) > bytes.len() + 1")]),
    Case("//crates/capi", "an integer that isn't at the start", "goal returns-clause-fits",
         [("src/lib.rt", "{ varint::write(bytes, 0, value) }", "{ varint::write(bytes, bytes.len() - varint::size(value), value) }")]),
    # Reading rows
    Case("//crates/capi", "a damaged row that keeps its columns", "goal returns-clause-damaged",
         [("src/lib.rt", "    if !is_whole {\n        row.values.clear();\n    }\n", "")]),
    Case("//crates/capi", "a damaged row that counts as whole", "goal returns-clause-damaged",
         [("src/lib.rt", "    is_whole\n}", "    true\n}")]),
    Case("//crates/capi", "all columns in place of the first ones", "goal returns-clause-whole",
         [("src/lib.rt", "rowcodec::read(record, wanted,", "rowcodec::read(record, usize::MAX,")]),
    # Looking at columns
    Case("//crates/capi", "looking one column past the end", "goal in_bounds-value",
         [("src/lib.rt", "if column < row.values.len() {", "if column <= row.values.len() {")]),
    Case("//crates/capi", "the first column for each", "`known.args.column` = `1`",
         [("src/lib.rt", "{ row.values[column] }", "{ row.values[0] }")]),
    Case("//crates/capi", "a blob that counts as a text", "result ≡ specs.kind",
         [("src/lib.rt", "Value::Blob(_) => 4", "Value::Blob(_) => 3")]),
    Case("//crates/capi", "a blob without bytes", "result.now ≡ specs.bytes",
         [("src/lib.rt", "        Value::Blob(blob) => blob,\n", "")]),
    Case("//crates/capi", "a real's bits as an integer", "result ≡ specs.integer",
         [("src/lib.rt", "        Value::Integer(number) => number,\n        _ => 0,", "        Value::Integer(number) => number,\n        Value::Real(bits) => bits.cast_signed(),\n        _ => 0,")]),
    Case("//crates/capi", "a number for a column that isn't one", "result ≡ from_bits (specs.real",
         [("src/lib.rt", "        Value::Real(bits) => bits,\n        _ => 0,", "        Value::Real(bits) => bits,\n        _ => 1,")]),
    # Adding columns
    Case("//crates/capi", "a text that is added as a blob", "++ [ Text text ]",
         [("src/lib.rt", "row.values.push(Value::Text(text));", "row.values.push(Value::Blob(text));")]),
    Case("//crates/capi", "a real that is added as an integer", "++ [ Real (to_bits value) ]",
         [("src/lib.rt", "Value::Real(value.to_bits())", "Value::Integer(value.to_bits().cast_signed())")]),
    Case("//crates/capi", "a column that is added twice", "++ [ Null ]",
         [("src/lib.rt", "    row.values.push(Value::Null);\n", "    row.values.push(Value::Null);\n    row.values.push(Value::Null);\n")]),
    # Writing rows
    Case("//crates/capi", "a record for a row without columns", "result ≡ specs.size row.now.values",
         [("src/lib.rt", "    if row.values.is_empty() {\n        return 0;\n    }\n", "")]),
    Case("//crates/capi", "a size for a record that is too long", "result ≡ specs.size row.now.values",
         [("src/lib.rt", "        Some(size) => size,\n        None => 0,", "        Some(size) => size,\n        None => 1_000_000_000,")]),
    Case("//crates/capi", "no record where there is just enough room", "goal returns-then-size-len-clause-fits",
         [("src/lib.rt", "size == 0 || size > bytes.len()", "size == 0 || size >= bytes.len()")]),
    Case("//crates/capi", "a record where one byte is missing", "goal write-requires-clause-fits",
         [("src/lib.rt", "size == 0 || size > bytes.len()", "size == 0 || size > bytes.len() + 1")]),
    Case("//crates/capi", "a record that SQLite doesn't allow", "goal write-requires-clause-allowed",
         [("src/lib.rt", "size == 0 || size > bytes.len()", "size > bytes.len()")]),
]

CASES = CAT + BYTES + VARINT + ROWCODEC + CAPI
