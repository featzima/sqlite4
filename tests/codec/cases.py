"""cases.py KIND SEED COUNT: prints test cases for the commands of codec, one on each line.

read-varints   hexadecimal bytes
write-varints  a number below 2 ** 64
write-rows     a row, such as "n i-5 r3ff0000000000000 t616263 b00ff"
read-rows      how many columns are wanted, and a record's bytes: good, damaged or random

Sizes and numbers stand close to where the format changes, since that is where mistakes hide. The
records are encoded here, so this is a third implementation of the format beside SQLite's and ours.
"""
import random
import struct
import sys

INTEGER_BYTES = {1: 1, 2: 2, 3: 3, 4: 4, 5: 6, 6: 8}


def encode_varint(value):
    if value >= 1 << 56:
        return bytes(value >> (8 + 7 * place) & 127 | 128 for place in reversed(range(8))) + bytes([value & 255])
    groups = [value & 127]
    while value := value >> 7:
        groups.append(value & 127 | 128)
    return bytes(reversed(groups))


def encode_column(kind, value):
    """Returns the column's type and contents."""
    if kind == "n":
        return 0, b""
    if kind == "i":
        if value in (0, 1):
            return 8 + value, b""
        for code, size in INTEGER_BYTES.items():
            if -(1 << (8 * size - 1)) <= value < 1 << (8 * size - 1):
                return code, value.to_bytes(size, "big", signed=True)
    if kind == "r":
        return 7, struct.pack(">Q", value)
    return 2 * len(value) + (13 if kind == "t" else 12), value


def encode_row(row):
    columns = [encode_column(*column) for column in row]
    types = b"".join(encode_varint(code) for code, _ in columns)
    size = len(types) + 1
    while len(types) + len(encode_varint(size)) != size:
        size += 1
    return encode_varint(size) + types + b"".join(contents for _, contents in columns)


def near(rng, powers):
    return max(0, (1 << rng.choice(powers)) + rng.randint(-3, 3))


def unsigned(rng):
    if rng.random() < 0.5:
        return min(near(rng, range(65)), (1 << 64) - 1)
    return rng.getrandbits(rng.randint(1, 64))


def signed(rng):
    if rng.random() < 0.4:
        return rng.randint(-3, 3)
    size = near(rng, range(64)) if rng.random() < 0.5 else rng.getrandbits(rng.randint(1, 63))
    return max(-(1 << 63), min((1 << 63) - 1, size if rng.random() < 0.5 else -size))


REALS = [0, 1 << 63, 1, 0x7FF0000000000000, 0xFFF0000000000000, 0x7FF0000000000001, 0x7FEFFFFFFFFFFFFF,
         0x7FF8000000000000, 0xFFF8000000000000, 0xFFFFFFFFFFFFFFFF, 0x3FF0000000000000, 0x7FFFFFFFFFFFFFFF]


def length(rng):
    pick = rng.random()
    if pick < 0.7:
        return rng.randint(0, 20)
    if pick < 0.99:
        return rng.randint(54, 62)          # The type grows to two bytes at 58
    if pick < 0.9997:
        return rng.randint(8182, 8190)      # and to three at 8186
    return rng.randint(1048566, 1048574)    # and to four at 1048570


def column(rng):
    kind = rng.choice("niirtb")
    if kind == "n":
        return kind, None
    if kind == "i":
        return kind, signed(rng)
    if kind == "r":
        return kind, rng.choice(REALS) if rng.random() < 0.5 else rng.getrandbits(64)
    return kind, rng.randbytes(length(rng))


def width(rng):
    pick = rng.random()
    if pick < 0.997:
        return rng.randint(1, 8)
    if pick < 0.9999:
        return rng.randint(120, 135)        # The header's length grows to two bytes at 127 columns
    return rng.randint(16375, 16385)        # and to three at 16382


def row(rng):
    return [column(rng) for _ in range(width(rng))]


def damage(rng, record):
    """Changes, drops or adds a few bytes, mostly in the header."""
    record = bytearray(record)
    for _ in range(rng.randint(1, 3)):
        place = rng.randrange(min(len(record), 12) if rng.random() < 0.7 else len(record))
        change = rng.random()
        if change < 0.6:
            record[place] = rng.choice([0, 1, 7, 10, 11, 12, 13, 127, 128, 129, 255, rng.getrandbits(8)])
        elif change < 0.75 and len(record) > 1:
            del record[place]
        elif change < 0.9:
            record.insert(place, rng.getrandbits(8))
        else:
            del record[place + 1:]
    return bytes(record)


def print_row(columns):
    texts = []
    for kind, value in columns:
        if kind == "r":
            texts.append(f"r{value:016x}")
        elif kind in "tb":
            texts.append(kind + value.hex())
        else:
            texts.append(kind if value is None else f"{kind}{value}")
    return " ".join(texts)


def read_varint_case(rng):
    pick = rng.random()
    if pick < 0.5:
        return encode_varint(unsigned(rng)).hex()
    if pick < 0.7:
        return (encode_varint(unsigned(rng)) + rng.randbytes(rng.randint(0, 3))).hex()
    if pick < 0.8:
        whole = encode_varint(unsigned(rng))
        return whole[:rng.randrange(len(whole))].hex()
    # Not the shortest form, which SQLite never writes but does read
    return bytes(rng.getrandbits(8) | 128 if rng.random() < 0.8 else rng.getrandbits(8)
                 for _ in range(rng.randint(0, 11))).hex()


def read_row_case(rng):
    pick = rng.random()
    if pick < 0.02:
        record = rng.randbytes(rng.randint(1, 12))
        return f"{rng.randint(1, 6)} {record.hex()}"
    columns = row(rng)
    record = encode_row(columns)
    if pick < 0.5:
        record = damage(rng, record)
    wanted = rng.choice([len(columns), len(columns) + rng.randint(1, 3), rng.randint(1, len(columns))])
    return f"{wanted} {record.hex()}"


KINDS = {
    "read-varints": read_varint_case,
    "write-varints": lambda rng: str(unsigned(rng)),
    "read-rows": read_row_case,
    "write-rows": lambda rng: print_row(row(rng)),
}


def main():
    if len(sys.argv) != 4 or sys.argv[1] not in KINDS:
        raise SystemExit(__doc__)
    kind, seed, count = sys.argv[1], sys.argv[2], int(sys.argv[3])
    rng = random.Random(f"{kind} {seed}")
    make = KINDS[kind]
    for _ in range(count):
        print(make(rng))


if __name__ == "__main__":
    main()
