"""Reads the file that `rattle verdict --mir` writes: the MIR of a whole proved program.

The names and their order are those of rattle/compiler/mir/src, since a variant's position is its tag. The meaning of
each is in rattle/logic/semantics/language/src/Syntax.antt. A struct is read as a tuple of its fields, and a variant
as a tuple of its name and its fields.
"""

import struct

STRUCTS = {
    "Generics": ("u32", "[Term]"),  # parameter_count, terms
    "Function": ("Generics", "[Ty]", "Ty", "[Ty]", "Entry", "[Statement]"),  # .., parameters, result, variables, ..
    "Repr": ("[[u32]]", "[i64]", "?IntTy", "u64", "?Range"),  # orders, discriminants, tag, align, valid
    "Range": ("u64", "u64"),
    "TypeDefinition": ("Generics", "[[Ty]]", "Repr", "bool"),  # .., variants, .., hides_niche
    "Method": ("id", "[u32]"),
    "Impl": ("id", "Generics", "[u32]", "[ImplConstant]", "[Method]"),  # trait, .., parts, constants, methods
    "ThreadLocal": ("[Term]", "Ty"),
    "Static": ("id", "[Term]", "Ty", "Constant", "bool"),
    "Place": ("Operand", "Ty", "[Projection]"),
    "Arm": ("[u128]", "[Statement]"),
}

ENUMS = {
    "IntTy": "u8 u16 u32 u64 u128 i8 i16 i32 i64 i128",
    "Format": "f32 f64",
    "Ty": "unit bool usize isize raw nonnull int(IntTy) float(Format) maybe_nan(Format) term(u32)",
    "Term": """type(Ty) fixed_array(Ty,u64) fixed_simd(Ty,u32) maybe_uninit(Ty) named(id,[u32]) const(u64)
        array(u32,u32) simd(u32,u32) impl(id,[u32]) part(u32,u32) apply(u32,[u32])""",
    "Mode": "strict wrapping saturating any_nan",
    "Rounding": "toward_zero toward_negative toward_positive ties_away ties_even",
    "UnaryOp": """neg not abs(Mode) leading_zeros trailing_zeros count_ones swap_bytes reverse_bits is_nan canonical
        sqrt(Mode) to_whole(Mode,Rounding)""",
    "BinaryOp": """add(Mode) sub(Mode) mul(Mode) div(Mode) rem(Mode) min(Mode) max(Mode) minimum(Mode) maximum(Mode)
        copy_sign bit_and bit_or bit_xor bit_nand shl(Mode) shr(Mode) rotate_left rotate_right bit_deposit
        bit_extract carryless_mul eq ne lt le gt ge three_way""",
    "WideOp": "overflowing_add overflowing_sub overflowing_mul widening_mul widening_carryless_mul",
    "BulkOp": "copy_bytes copy_nonoverlapping fill_bytes compare_bytes",
    "Ordering": "acquire_release seq_cst",
    "Intrinsic": """wide(WideOp,Ty) funnel_shl funnel_shr select(Ty) repeat(Ty) black_box(Ty) transmute(Ty,Ty) prefetch
        spin_loop offset distance addr with_addr expose_provenance with_exposed_provenance map_pages unmap_pages
        atomic_load(Ordering,Ty) atomic_store(Ordering,Ty) swap(Ordering,Ty) compare_exchange(Ordering,Ty)
        fetch(BinaryOp,Ordering,Ty) fence spawn wait wake system_call(text) remap_pages""",
    "Operand": "copy(u32) constant(Ty,u64) constant(Ty,u128)",
    "Projection": "field(u32,u32) element(Operand) further(Operand) unaligned",
    "GenericArg": "known(u32) from_table(Operand) table_part(Operand,u32)",
    "FunctionRef": """function(id,[GenericArg]) method(GenericArg,id,u32,[GenericArg]) indirect(Operand)
        indirect_c(Operand)""",
    "Rvalue": """operand(Operand) unary(UnaryOp,Ty,Operand) binary(BinaryOp,Ty,Operand,Operand)
        mul_add(Mode,Ty,Operand,Operand,Operand) cast(Ty,Ty,Operand) truncating_cast(Ty,Ty,Operand)
        saturating_cast(Ty,Ty,Operand) bit_cast(Ty,Ty,Operand) rounding_cast(Mode,Ty,Ty,Operand)
        choose_bits(Format,Operand) construct(Ty,u32,[Operand]) extract(Operand,u32,u32) variant_of(Operand)
        load(Place) address_of(Place) variant_at(Place) size_of(Ty) align_of(Ty) size_from(GenericArg)
        align_from(GenericArg) const_value(u32) is_same(GenericArg,GenericArg) function_pointer(FunctionRef)
        c_function_pointer(id) table_pointer(u32) static_pointer(id) thread_local_pointer(id)
        intrinsic(Intrinsic,[Operand])""",
    "Mask": "true_lanes(Operand) top_bits(Operand) set_bits(Operand) first_lanes(Operand)",
    "VectorOp": """each_lane(Rvalue) all_ones_if(Rvalue) lane_indices select(Mask,Operand,Operand)
        fold(BinaryOp,Operand,Operand) get_lane(Operand,Operand) set_lane(Operand,Operand,Operand)
        shuffle(Operand,Operand,[u32]) shuffle_by(Operand,Operand,Operand) swizzle(?u32,Operand,Operand)
        to_bools(Mask) to_bitmask(Operand) from_array(Operand) to_array(Operand) reinterpret(Operand)
        masked_load(Mask,Operand,Operand) gather(Mask,Operand,Operand) masked_store(Mask,Operand,Operand)
        scatter(Mask,Operand,Operand) sha256_rounds(Operand,Operand) sha256_schedule(Operand)""",
    "AbortKind": "user_abort stack_overflow heap_overflow type_overflow table_overflow",
    "Statement": """assign(u32,Rvalue) store(Place,Operand) vector(u32,VectorOp) bulk(u32,BulkOp,[Operand])
        call(u32,FunctionRef,[Operand]) read_constant(u32,GenericArg,id,u32) with_storage(u32,Ty,[Statement])
        with_witness(Operand,id,[Term],[Ty],[Statement]) cond(Operand,[Statement],[Statement])
        switch(Operand,[Arm],[Statement]) block([Statement]) loop([Statement]) exit(u32) return(Operand) label(u32)
        abort(AbortKind) unreachable""",
    "Entry": "start resume(Place,u32,u32)",
    "ImplConstant": "in_static(id) forwarded(u32,id,u32) const_parameter(u32)",
    "Declaration": "type(TypeDefinition) impl(Impl) thread_local(ThreadLocal) static(Static)",
    "Constant": """scalar(Ty,u128) aggregate(Ty,u32,Constants) function(id,[u32]) table(u32) static(id,u64)
        repeat(Ty,u64,Constants)""",
}


def _variants(text):
    found, depth, start = [], 0, None
    for at, letter in enumerate(text + " "):
        depth += (letter == "(") - (letter == ")")
        if letter.isspace() and depth == 0:
            if start is not None:
                name, _, fields = text[start:at].partition("(")
                found.append((name, tuple("".join(fields[:-1].split()).split(",")) if fields else ()))
            start = None
        elif start is None:
            start = at
    return found


ENUMS = {name: _variants(text) for name, text in ENUMS.items()}


class Reader:
    def __init__(self, data):
        self.data, self.at = data, 0

    def take(self, count):
        end = self.at + count
        if end > len(self.data):
            raise ValueError(f"the file ends early, at byte {self.at}")
        part, self.at = self.data[self.at:end], end
        return part

    def number(self, size):
        return int.from_bytes(self.take(size), "little")

    def short(self):
        first = self.number(1)
        return self.number(4) if first == 255 else first

    def counted(self):
        return self.take(self.number(4))

    def one(self, kind):
        """Reads one value of this kind, as rattle/compiler/mir/src/pack.rt writes it."""
        if kind[0] == "[":
            count = self.short()
            if count == 0:
                return ()
            inner = Reader(self.counted())
            found = tuple(inner.one(kind[1:-1]) for _ in range(count - 1))
            inner.finish()
            return found
        if kind[0] == "?":
            return self.one(kind[1:]) if self.flag() else None
        if kind in STRUCTS:
            return tuple(self.one(field) for field in STRUCTS[kind])
        if kind in ENUMS:
            name, fields = ENUMS[kind][self.number(1)]
            return (name, *(self.one(field) for field in fields))
        return getattr(self, "_" + kind)()

    def flag(self):
        value = self.number(1)
        if value > 1:
            raise ValueError(f"byte {self.at - 1} is neither 0 nor 1")
        return value == 1

    _bool = flag
    _u32 = short

    def _u64(self):
        return self.number(8)

    _id = _u64

    def _u128(self):
        return [self.short, lambda: self.number(8), lambda: self.number(16)][self.number(1)]()

    def _i64(self):
        is_negative, distance = self.flag(), self.number(8)
        return -1 - distance if is_negative else distance

    def _text(self):
        return self.counted().decode("ascii")

    def _Constants(self):
        """The elements, or bytes if the list counts none: then each byte is a `u8`."""
        count = self.short()
        if count == 0:
            return ()
        body = self.counted()
        if count == 1 and body:
            return body
        inner = Reader(body)
        found = tuple(inner.one("Constant") for _ in range(count - 1))
        inner.finish()
        return found

    def finish(self):
        if self.at != len(self.data):
            raise ValueError(f"{len(self.data) - self.at} bytes are left over")


def whole(kind, data):
    reader = Reader(data)
    value = reader.one(kind)
    reader.finish()
    return value


def checked(data):
    """The bytes without the checksum that ends them, which is that of rattle/compiler/encoding/src/checksum.rt."""
    for_word, for_state, low = 0xD6B14C937E25A8F7, 0x8F3AD52C69E41B7D, 2 ** 64 - 1

    def mix(state, word):
        state ^= word * for_word & low
        return ((state << 29 | state >> 35) & low) * for_state & low

    payload, total = data[:-8], len(data) - 8
    words = struct.unpack(f"<{total // 32 * 4 + 4}Q", payload + bytes(32 - total % 32))
    for lane in range(4):
        state = for_state
        for word in words[lane::4]:
            state = mix(state, word)
        total = mix(total, state)
    if total != int.from_bytes(data[-8:], "little"):
        raise ValueError("the file's checksum is wrong")
    return payload


class Program:
    """The items of all the program's crates, by their ids. Each is read from its bytes when it is first needed."""

    def __init__(self, path):
        with open(path, "rb") as file:
            reader = Reader(checked(file.read()))
        self.max_depth, self.main = reader.number(4), reader.number(8)
        self.names, self.kinds, self._packed, self._read, self._statics = {}, {}, {}, {}, None
        for _ in range(reader.short()):
            for kind in "Function", "Declaration":
                for _ in range(reader.short()):
                    item = reader.number(8)
                    self.names[item] = reader.take(reader.short()).decode()
                    self._packed[item] = reader.counted()
                    self.kinds[item] = kind

        runs = [reader.take(reader.number(8)) + bytes(reader.number(8)) for _ in range(reader.short())]
        reader.finish()
        # They have a checksum of their own, which that of the whole file covers.
        self.hints = self._hints(Reader(b"".join(runs)[:-8]))

    @staticmethod
    def _hints(reader):
        """Each function's marks: `inline`, `never inline` and `cold`. They change only how fast a program is."""
        hints = {}
        for _ in range(reader.short()):
            for part in "functions", "declarations", "roots", "foreign", "linked":
                for _ in range(reader.short()):
                    if part == "foreign":
                        reader.take(reader.short())
                        continue
                    item = reader.number(8)
                    if part == "roots":
                        continue
                    reader.take(reader.short())  # its name
                    if part == "declarations":
                        reader.counted()
                        continue
                    if reader.flag():
                        reader.counted()  # its header
                    if reader.flag():
                        reader.counted()  # its body
                        is_inline, is_insistent, is_cold = reader.flag(), reader.flag(), reader.flag()
                        if reader.flag():
                            reader.number(4)  # its size
                        reader.number(4)  # how deep its loops are
                        reader.counted()  # what it refers to
                        hints[item] = is_inline, is_insistent, is_cold
        reader.finish()
        return hints

    def item(self, item):
        if item not in self._read:
            self._read[item] = whole(self.kinds[item], self._packed[item])
        return self._read[item]

    def declaration(self, item, kind):
        found = self.item(item)
        if self.kinds[item] != "Declaration" or found[0] != kind:
            raise ValueError(f"{self.names[item]} is no {kind}")
        return found[1]

    def static(self, number):
        """A static, by the id that it has of its own."""
        if self._statics is None:
            items = [self.item(item) for item, kind in self.kinds.items() if kind == "Declaration"]
            self._statics = {found[1][0]: found[1] for found in items if found[0] == "static"}
        return self._statics.get(number)

    def find(self, name):
        found = [item for item, its_name in self.names.items() if its_name == name and self.kinds[item] == "Function"]
        if len(found) != 1:
            raise ValueError(f"{len(found)} functions are named {name}")
        return found[0]
