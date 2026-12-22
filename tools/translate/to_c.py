#!/usr/bin/env python3
"""to_c.py PROGRAM.mir OUTPUT.c [--uses] [--exports HEADER]: translates proven MIR to C, for any little-endian processor.

PROGRAM.mir comes from tools/proven_mir.py, so it is what the prover verified. The meaning of each construct is in
rattle/logic/semantics: language/src/Operators.antt for operators, language/src/Layout for bytes, and
denotation/src/{Denotation,Expressions,Intrinsics,Bulk,Vectors}.antt for the rest. Where that says that a program
faults, a proof has ruled it out, so the C may do anything. This translator is tested, not proven.

A scalar becomes C's own type. Any other value becomes a struct of bytes, laid out as the proofs assume.
"""

import argparse
import re
import sys
from pathlib import Path

from layout import BOOL, FLOATS, WIDTHS, NoValue, Types, scalar
from mir import Program

C_NAMES = {"unit": "empty", "bool": "bool", "raw": "ptr", "nonnull": "ptr", "f32": "float", "f64": "double"}
C_NAMES |= {"maybe_nan_f32": "float", "maybe_nan_f64": "double"}
COMPARISONS = {"eq": "==", "ne": "!=", "lt": "<", "le": "<=", "gt": ">", "ge": ">="}
ORDERS = {"acquire_release": ("ACQUIRE", "RELEASE", "ACQ_REL"), "seq_cst": ("SEQ_CST",) * 3}
SYSTEM_CALLS = {  # what runtime.h has
    "read", "write", "report", "clock_gettime", "nanosleep", "openat", "close", "pread64", "fstat", "readlink"}
TYPES = {"unit", "bool", "usize", "isize", "raw", "nonnull", "int", "float", "maybe_nan", "term"}


class Unsupported(Exception):
    pass


def is_signed(name):
    return name[0] == "i"


def unsigned(name):
    return "u" + name[1:]


def literal(name, bits):
    """An integer constant, from its bits."""
    width = WIDTHS[name]
    if width == 128:
        return f"(({name})(((u128){bits >> 64:#x}ull << 64) | {bits & 2 ** 64 - 1:#x}ull))"
    if is_signed(name) and bits >> (width - 1):
        return f"(({name}){bits:#x}ull)"
    return f"(({name}){bits}{'ull' if bits >= 2 ** 31 else ''})"


class Function:
    """Translates one function, with all its generic arguments known."""

    def __init__(self, unit, item, arguments):
        self.unit, self.types, self.lines, self.depth = unit, unit.types, [], 1
        self.name = unit.program.names[item]
        generics, parameters, self.result, variables, entry, self.body = unit.program.item(item)
        self.is_inline, self.is_insistent, self.is_cold = unit.program.hints.get(item, (False, False, False))
        if entry[0] != "start":
            raise Unsupported("a coroutine")
        self.values = self.types.environment(generics, arguments)
        self.result = self.type(self.result)
        self.parameters = [self.type(ty) for ty in parameters]
        self.locals = self.parameters + [self.type(ty) for ty in variables]
        self.assigned, self.labels, self.targets, self.notes = set(), 0, [], set()

    def type(self, ty):
        return self.types.type(self.values, ty)

    def c(self, ty):
        return self.unit.c_type(ty)

    def layout(self, ty):
        return self.types.layout(ty)

    def add(self, line):
        self.lines.append("  " * self.depth + line)

    def note(self, part):
        """Records what a statement or an rvalue uses, such as `binary add strict u64`, for --uses."""
        self.notes.add(" ".join(self.words(part)))

    def words(self, part):
        if not isinstance(part, tuple) or not part or part[0] in ("copy", "constant", "known"):
            return
        if not isinstance(part[0], str):
            for inner in part:
                yield from self.words(inner)
        elif part[0] in TYPES:
            ty = self.type(part)
            layout = self.layout(ty)
            if ty[0] == "scalar":
                yield ty[1]
            elif ty[0] == "simd":
                yield f"simd-of-{ty[1][1]}"
            elif layout.tag[1]:
                yield f"tag-of-{layout.tag[1]}-bytes" + ("-in-a-niche" if layout.untagged is not None else "")
            else:
                yield "aggregate" if layout.size else "nothing"
        else:
            yield part[0]
            for inner in part[1:]:
                yield from self.words(inner)

    def signature(self, name):
        words = ", ".join(f"{self.c(ty)} v{number}" for number, ty in enumerate(self.parameters)) or "void"
        marks = [mark for mark, holds in (
            ("ALWAYS_INLINE", self.is_inline and self.is_insistent), ("INLINE", self.is_inline and not self.is_insistent),
            ("NEVER_INLINE", self.is_insistent and not self.is_inline), ("COLD", self.is_cold),
            ("NO_RETURN", not self.layout(self.result).inhabited)) if holds]
        return f"static {''.join(mark + ' ' for mark in marks)}{self.c(self.result)} {name}({words})"

    def text(self, name):
        if self.unit.is_library and self.name == "os::thread_local::register":
            self.add("rt_thread_has_locals();")
        self.run(self.body)
        count = len(self.parameters)
        variables = [f"  {self.c(self.locals[local])} v{local};" for local in sorted(self.assigned) if local >= count]
        # Only a body that a proof lets nobody reach the end of has no `return` there.
        return "\n".join([self.signature(name) + " {", *variables, *self.lines, "  UNREACHABLE();", "}"])

    # ---- Operands and places

    def operand(self, source):
        """An expression for the operand's value, and its type."""
        if source[0] == "copy":
            return f"v{source[1]}", self.locals[source[1]]
        ty, bits = self.type(source[1]), source[2]
        if ty[0] != "scalar":  # an uninitialized `maybe_uninit`, whose bytes may be anything
            return f"(({self.c(ty)}){{}})", ty
        name = ty[1]
        if name == "unit":
            return "((empty){})", ty
        if name == "bool":
            return ("true" if bits else "false"), ty
        if name in ("raw", "nonnull"):
            return f"((ptr){bits:#x}ull)", ty
        if name in WIDTHS:
            return literal(name, bits), ty
        return f"{self.c(ty)}_from_bits({bits:#x}ull)", ty

    def is_uninit(self, source):
        return source[0] == "constant" and self.type(source[1])[0] != "scalar"

    def place(self, place):
        """An expression for the place's address, and its type."""
        pointer, ty, projections = place
        address, ty, offset = self.operand(pointer)[0], self.type(ty), 0
        for projection in projections:
            kind = projection[0]
            if kind == "field":
                by, ty = self.layout(ty).variants[projection[1]][projection[2]]
                offset += by
            elif kind == "element":
                ty = ty[1]
                address = f"({address} + (u64){self.operand(projection[1])[0]} * {self.layout(ty).size}u)"
            elif kind == "further":
                address = f"({address} + (u64){self.operand(projection[1])[0]} * {self.layout(ty).size}u)"
        return (f"({address} + {offset})" if offset else address), ty

    def load(self, address, ty):
        return f"LOAD({self.c(ty)}, {address})" if self.layout(ty).size else "((empty){})"

    def put(self, address, value, ty):
        if self.layout(ty).size:
            self.add(f"PUT({self.c(ty)}, {address}, {value});")

    def bytes_of(self, value):
        """The address of a value's bytes. Only a local has one, and only a local can be an aggregate."""
        return f"{value}.b"

    # ---- Generic arguments

    def known(self, argument):
        if argument[0] != "known":
            raise Unsupported("a generic argument that is only known at run time")
        return self.types.lookup(self.values, argument[1])

    def table_words(self, argument):
        """An expression for the table entry of a `dyn`'s part. Each part has two words."""
        kind, source, *index = argument
        if kind != "table_part":
            raise Unsupported(f"{kind} here")
        return f"((const u64 *)REAL({self.operand(source)[0]}) + {2 * index[0]})"

    def witness(self, argument):
        """An expression for a witness's table."""
        if argument[0] == "known":
            return self.unit.table(self.known(argument))
        if argument[0] == "from_table":
            return self.operand(argument[1])[0]
        return f"((ptr){self.table_words(argument)}[0])"

    def callee(self, reference):
        kind = reference[0]
        if kind == "function":
            return self.unit.function(reference[1], tuple(map(self.known, reference[2])))
        if kind == "method" and reference[1][0] == "known":
            witness, more = self.known(reference[1]), map(self.known, reference[4])
            return self.unit.function(*self.types.method(witness, reference[2], reference[3], more))
        return None

    def call(self, reference, arguments, result):
        values = [self.operand(argument) for argument in arguments]
        words = ", ".join(value for value, _ in values)
        name = self.callee(reference)
        if name:
            return f"{name}({words})"
        if reference[0] == "indirect":
            pointer = self.operand(reference[1])[0]
        elif reference[0] == "method" and not reference[4]:  # of a `dyn`
            pointer = f"dyn_method({self.witness(reference[1])}, {reference[3]})"
        else:
            raise Unsupported(f"a call by {reference[0]}")
        types = ", ".join(self.c(ty) for _, ty in values) or "void"
        return f"(({self.c(result)} (*)({types}))REAL({pointer}))({words})"

    # ---- Rvalues

    def rvalue(self, value, operand=None):
        """An expression, and its type if that isn't clear from the variable that it goes to."""
        if value[0] != "intrinsic":
            self.note(value if value[0] not in ("extract", "load", "address_of", "variant_of", "variant_at") else value[:1])
        operand = operand or self.operand
        return getattr(self, "_" + value[0])(operand, *value[1:])

    def _operand(self, operand, source):
        return operand(source)[0]

    def _unary(self, operand, operator, ty, source):
        kind, name, a = operator[0], self.type(ty)[1], operand(source)[0]
        if kind == "not":
            return f"!{a}" if name == "bool" else f"({name})~{a}"
        if name in WIDTHS:
            bits, width = f"({unsigned(name)}){a}", WIDTHS[name]
            if kind == "neg":
                return f"({name})-{bits}"
            if kind == "abs":
                least = f"({a} == {literal(name, 1 << width - 1)} ? ({name})~{a} : ({name})-{bits})"
                negated = least if operator[1][0] == "saturating" else f"({name})-{bits}"
                return f"({a} < 0 ? {negated} : {a})"
            if kind in ("leading_zeros", "trailing_zeros", "count_ones", "swap_bytes", "reverse_bits"):
                return f"({name}){kind}_{width}({bits})"
        if name.removeprefix("maybe_nan_") in FLOATS:
            of = self.c(scalar(name))
            if kind == "neg":
                return f"-{a}"
            if kind == "is_nan":
                return f"({a} != {a})"
            if kind in ("abs", "sqrt", "canonical"):
                return f"{of}_{kind}({a})"
            if kind == "to_whole":
                return f"{of}_{operator[2][0]}({a})"
        raise Unsupported(f"{kind} of {name}")

    def _binary(self, operand, operator, ty, left, right):
        kind, mode, name = operator[0], (operator[1][0] if len(operator) > 1 else ""), self.type(ty)[1]
        (a, _), (b, of_b) = operand(left), operand(right)
        if name in ("raw", "nonnull"):
            a, b, name = f"(u64){a}", f"(u64){b}", "u64"
        if kind in COMPARISONS:
            return f"({a} {COMPARISONS[kind]} {b})"
        if kind == "three_way":
            return f"(i8)(({a} > {b}) - ({a} < {b}))"
        if name == "bool":
            return {"bit_and": f"({a} & {b})", "bit_or": f"({a} | {b})", "bit_xor": f"({a} ^ {b})",
                    "bit_nand": f"!({a} & {b})"}[kind]
        if name in WIDTHS:
            return self.integers(kind, mode, name, a, b, of_b[1])
        return self.floats(kind, name, a, b)

    def integers(self, kind, mode, name, a, b, amount_name):
        width, bits = WIDTHS[name], unsigned(name)
        wide = "u128" if width == 128 else "u64" if width == 64 else "u32"  # C would widen a u16 to a signed int
        if kind in ("add", "sub", "mul"):
            if mode == "saturating":
                return f"{kind}_saturating_{name}({a}, {b})"
            sign = {"add": "+", "sub": "-", "mul": "*"}[kind]
            return f"({name})(({wide}){a} {sign} ({wide}){b})"
        if kind in ("div", "rem"):
            sign = "/" if kind == "div" else "%"
            if is_signed(name) and mode != "strict":
                return f"{kind}_{mode}_{name}({a}, {b})"
            return f"({name})({a} {sign} {b})"
        if kind in ("min", "max"):
            return f"({b} {'<' if kind == 'min' else '>'} {a} ? {b} : {a})"
        if kind.startswith("bit_") and kind in ("bit_and", "bit_or", "bit_xor", "bit_nand"):
            sign = {"bit_and": "&", "bit_or": "|", "bit_xor": "^", "bit_nand": "&"}[kind]
            return f"({name}){'~' if kind == 'bit_nand' else ''}({a} {sign} {b})"
        if kind in ("shl", "shr", "rotate_left", "rotate_right"):
            # The amount may have another type. A power of two divides its modulus, so its low bits are enough.
            amount = f"((u32){b})" if mode == "strict" else f"((u32){b} & {width - 1})"
            if kind == "shl":
                return f"({name})(({wide}){a} << {amount})"
            if kind == "shr":
                return f"({name})({a} >> {amount})"
            return f"({name}){kind}_{width}(({bits}){a}, {amount})"
        raise Unsupported(f"{kind} of {name}")

    def floats(self, kind, name, a, b):
        of = self.c(scalar(name))
        if kind in ("add", "sub", "mul", "div"):
            return f"({a} {dict(add='+', sub='-', mul='*', div='/')[kind]} {b})"
        if kind in ("rem", "min", "max", "minimum", "maximum", "copy_sign"):
            return f"{of}_{kind}({a}, {b})"
        raise Unsupported(f"{kind} of {name}")

    def _mul_add(self, operand, mode, ty, *sources):
        return f"{self.c(self.type(ty))}_mul_add({', '.join(operand(source)[0] for source in sources)})"

    def _cast(self, operand, from_, to, source):
        return f"({self.c(self.type(to))}){operand(source)[0]}"

    def _truncating_cast(self, operand, from_, to, source):
        return self._cast(operand, from_, to, source)

    def _rounding_cast(self, operand, mode, from_, to, source):
        return self._cast(operand, from_, to, source)

    def _saturating_cast(self, operand, from_, to, source):
        name = self.type(from_)[1].removeprefix("maybe_nan_")
        if name not in FLOATS:
            raise Unsupported(f"a saturating cast from {name}")
        return f"saturate_{name}_{self.type(to)[1]}({operand(source)[0]})"

    def _bit_cast(self, operand, from_, to, source):
        return f"CONVERT({self.c(self.type(to))}, {self.c(self.type(from_))}, {operand(source)[0]})"

    def _choose_bits(self, operand, format_, source):
        return operand(source)[0]

    def _extract(self, operand, source, variant, index):
        value, ty = operand(source)
        offset, field = self.layout(ty).variants[variant][index]
        return self.load(f"{self.bytes_of(value)} + {offset}", field)

    def _variant_of(self, operand, source):
        value, ty = operand(source)
        return self.variant(self.bytes_of(value), ty)

    def _variant_at(self, operand, place):
        return self.variant(*self.place(place))

    def variant(self, address, ty):
        layout = self.layout(ty)
        offset, size = layout.tag
        if size == 0:
            return f"{layout.untagged or 0}u"
        return f"{self.unit.variant_reader(layout)}(LOAD(u{8 * size}, {address} + {offset}))"

    def _load(self, operand, place):
        return self.load(*self.place(place))

    def _address_of(self, operand, place):
        return self.place(place)[0]

    def _size_of(self, operand, ty):
        return f"{self.layout(self.type(ty)).size}ull"

    def _align_of(self, operand, ty):
        return f"{self.layout(self.type(ty)).align}ull"

    def _size_from(self, operand, argument):
        return f"{self.layout(self.known(argument)).size}ull" if argument[0] == "known" else \
            f"{self.table_words(argument)}[0]"

    def _align_from(self, operand, argument):
        return f"{self.layout(self.known(argument)).align}ull" if argument[0] == "known" else \
            f"{self.table_words(argument)}[1]"

    def _const_value(self, operand, index):
        return f"{self.types.constant(self.types.lookup(self.values, index))}ull"

    def _is_same(self, operand, left, right):
        # Each witness has one table, so equal addresses are equal witnesses.
        return f"({self.witness(left)} == {self.witness(right)})"

    def _function_pointer(self, operand, reference):
        name = self.callee(reference)
        if not name:
            raise Unsupported(f"a pointer to a function by {reference[0]}")
        return f"PTR({name})"

    def _table_pointer(self, operand, index):
        return self.unit.table(self.types.lookup(self.values, index))

    def _static_pointer(self, operand, number):
        return self.unit.static(number)

    def _thread_local_pointer(self, operand, item):
        return self.unit.thread_local(item)

    def _intrinsic(self, operand, intrinsic, sources):
        kind, *more = intrinsic
        values = [operand(source) for source in sources]
        words = [value for value, _ in values]
        if kind == "select":
            return f"({words[0]} ? {words[1]} : {words[2]})"
        if kind == "black_box":
            return f"BLACK_BOX({self.c(self.type(more[0]))}, {words[0]})"
        if kind == "transmute":
            from_, to = map(self.type, more)
            if self.layout(from_).size != self.layout(to).size:  # in generic code, behind a test of the sizes
                return f"({{ UNREACHABLE(); ({self.c(to)}){{}}; }})"
            return f"CONVERT({self.c(to)}, {self.c(from_)}, {words[0]})" if self.layout(to).size else "((empty){})"
        if kind in ("prefetch", "fence", "spin_loop"):
            return f"rt_{kind}()"
        if kind == "offset":
            return f"({words[0]} + {words[1]})"
        if kind == "distance":
            return f"(i64)((u64){words[0]} - (u64){words[1]})"
        if kind in ("addr", "expose_provenance"):
            return f"(u64){words[0]}"
        if kind == "with_addr":
            return f"({words[0]} + ((u64){words[1]} - (u64){words[0]}))"
        if kind == "with_exposed_provenance":
            return f"((ptr)(u64){words[0]})"
        if kind in ("map_pages", "unmap_pages", "remap_pages"):
            return f"rt_{kind}({', '.join(words)})"
        if kind == "wait":
            return f"rt_wait{'_for' if len(words) == 3 else ''}({', '.join(words)})"
        if kind == "wake":
            return f"rt_wake({words[0]})"  # It may wake more threads than it was asked to.
        if kind == "spawn":
            return f"rt_spawn({', '.join(words)})"
        if kind == "system_call":
            return f"rt_call_{self.unit.system_call(more[0])}({', '.join(f'(i64){word}' for word in words)})"
        if kind in ("funnel_shl", "funnel_shr"):
            name = values[0][1][1]
            return f"({name}){kind}_{WIDTHS[name]}({', '.join(words)})"
        if kind in ("atomic_load", "atomic_store", "swap", "compare_exchange", "fetch"):
            return self.atomic(kind, more, words)
        raise Unsupported(f"the intrinsic {kind}")

    def atomic(self, kind, more, words):
        operator, (order, ty) = (more[0], more[1:]) if kind == "fetch" else (None, more)
        read, write, both = ORDERS[order[0]]
        name = self.c(self.type(ty))
        if kind == "atomic_load":
            return f"__atomic_load_n((SHARED({name}))REAL({words[0]}), __ATOMIC_{read})"
        if kind == "atomic_store":
            return f"(__atomic_store_n((SHARED({name}))REAL({words[0]}), {words[1]}, __ATOMIC_{write}), (empty){{}})"
        if kind == "swap":
            return f"__atomic_exchange_n((SHARED({name}))REAL({words[0]}), {words[1]}, __ATOMIC_{both})"
        if kind == "compare_exchange":
            return f"COMPARE_EXCHANGE({name}, {', '.join(words)}, __ATOMIC_{both}, __ATOMIC_{read})"
        change = {"add": "add", "sub": "sub", "bit_and": "and", "bit_or": "or", "bit_xor": "xor", "bit_nand": "nand"}
        if operator[0] not in change or name == "ptr" or name == "bool":
            raise Unsupported(f"an atomic {operator[0]} of {name}")
        return f"__atomic_fetch_{change[operator[0]]}((SHARED({name}))REAL({words[0]}), {words[1]}, __ATOMIC_{both})"

    # ---- Values with parts, which are written byte by byte into a fresh variable

    def begin(self, target):
        self.add("{")
        self.depth += 1
        self.add(f"{self.c(self.locals[target])} t;")

    def end(self, target):
        self.add(f"v{target} = t;")
        self.depth -= 1
        self.add("}")

    def construct(self, target, ty, variant, sources):
        layout = self.layout(ty)
        if layout.size == 0:
            return self.add(f"v{target} = (empty){{}};")
        self.begin(target)
        for (offset, field), source in zip(layout.variants[variant], sources):
            if not self.is_uninit(source):
                self.put(f"t.b + {offset}", self.operand(source)[0], field)
        self.put_tag("t.b", layout, variant)
        self.end(target)

    def put_tag(self, address, layout, variant):
        tag = layout.tags[variant] if layout.tags else None
        if tag is not None:
            offset, size = layout.tag
            self.add(f"PUT(u{8 * size}, {address} + {offset}, {tag}ull);")

    def repeat(self, target, ty, source):
        if self.layout(ty).size == 0:
            return self.add(f"v{target} = (empty){{}};")
        if self.is_uninit(source):
            return self.add(f"ANY_VALUE(v{target});")
        value, element = self.operand(source)
        size = self.layout(element).size
        self.begin(target)
        if size == 1:
            self.add(f"FILL(t.b, CONVERT(u8, {self.c(element)}, {value}), {ty[2]}ull);")
        else:
            self.add(f"for (u64 i = 0; i < {ty[2]}ull; i++) PUT({self.c(element)}, t.b + i * {size}u, {value});")
        self.end(target)

    def wide(self, target, operator, pair, sources):
        kind = operator[0]
        values = [self.operand(source) for source in sources]
        name, words = values[0][1][1], ", ".join(value for value, _ in values)
        (first, _), (second, high) = self.layout(pair).variants[0]
        low = scalar(unsigned(name) if kind.startswith("widening") else name)
        self.begin(target)
        self.add(f"{self.c(low)} low; {self.c(high)} high;")
        ending = {("overflowing_add", 3): "_carry", ("overflowing_sub", 3): "_carry", ("widening_mul", 4): "_plus"}
        if kind == "widening_carryless_mul" or (kind == "widening_mul" and WIDTHS[name] == 128):
            raise Unsupported(f"{kind} of {name}")
        self.add(f"{kind}_{name}{'' if len(values) == 2 else ending[kind, len(values)]}({words}, &low, &high);")
        self.put(f"t.b + {first}", "low", low)
        self.put(f"t.b + {second}", "high", high)
        self.end(target)

    def vector(self, target, operation):
        kind, *more = operation
        ty = self.locals[target]

        def lane(source):
            value, its_type = self.operand(source)
            if its_type[0] != "simd":
                return value, its_type
            its_size = self.layout(its_type[1]).size
            return self.load(f"{self.bytes_of(value)} + i * {its_size}u", its_type[1]), its_type[1]

        if kind in ("from_array", "to_array", "reinterpret"):
            value, own = self.operand(more[0])
            return self.add(f"v{target} = CONVERT({self.c(ty)}, {self.c(own)}, {value});")
        def is_active(kind, source):
            """Whether a mask has this lane."""
            value, its_type = lane(source)
            if kind == "set_bits":
                return f"({value} >> i & 1)"
            if kind == "first_lanes":
                return f"(i < {value})"
            if its_type == BOOL:
                return value
            if its_type[1] not in WIDTHS:
                raise Unsupported(f"a mask of {its_type[1]}")
            return f"(({unsigned(its_type[1])}){value} >> {WIDTHS[its_type[1]] - 1})"

        if kind == "to_bitmask":
            count = self.operand(more[0])[1][2]
            bit = is_active("top_bits", more[0])
            return self.add(f"{{ u64 bits = 0; for (u64 i = 0; i < {count}ull; i++) bits |= (u64){bit} << i; "
                            f"v{target} = bits; }}")
        element = ty[1]
        if kind == "select":
            value = f"({is_active(*more[0])} ? {lane(more[1])[0]} : {lane(more[2])[0]})"
        elif kind in ("each_lane", "all_ones_if"):
            value = self.rvalue(more[0], lane)
        else:
            raise Unsupported(f"the vector operation {kind}")
        if kind == "all_ones_if":
            value = f"({self.c(element)})-(i32)({value})" if WIDTHS[element[1]] <= 32 else \
                f"({self.c(element)})-(i64)({value})"
        self.begin(target)
        self.add(f"for (u64 i = 0; i < {ty[2]}ull; i++) "
                 f"PUT({self.c(element)}, t.b + i * {self.layout(element).size}u, {value});")
        return self.end(target)

    # ---- Statements

    def run(self, body):
        for statement in body:
            outer, self.notes, start = self.notes, set(), len(self.lines)
            self.note(self.essence(statement))
            getattr(self, "do_" + statement[0])(*statement[1:])
            if self.unit.shows_uses:
                marks = " ".join(f"USED({self.unit.use(words)});" for words in sorted(self.notes))
                self.lines.insert(start, "  " * self.depth + marks)
            self.notes = outer
            if statement[0] in ("exit", "return", "abort", "unreachable"):
                return

    @staticmethod
    def essence(statement):
        """The part of a statement that matters to --uses. An rvalue adds its own."""
        kind = statement[0]
        if kind == "assign":
            value = statement[2]
            if value[0] == "intrinsic":
                return (*value[1], (f"of-{len(value[2])}",))
            return value if value[0] == "construct" else ("assign",)
        return (kind, statement[2]) if kind in ("vector", "bulk", "call") else (kind, statement[1]) if kind == "abort" else (kind,)

    def nested(self, body):
        self.depth += 1
        self.run(body)
        self.depth -= 1

    def do_assign(self, target, value):
        self.assigned.add(target)
        ty = self.locals[target]
        if value[0] == "construct":
            return self.construct(target, self.type(value[1]), *value[2:])
        if value[0] == "intrinsic" and value[1][0] == "repeat":
            return self.repeat(target, self.type(value[1][1]), value[2][0])
        if value[0] == "intrinsic" and value[1][0] == "wide":
            return self.wide(target, value[1][1], self.type(value[1][2]), value[2])
        if value[0] == "operand" and self.is_uninit(value[1]):
            return self.add(f"ANY_VALUE(v{target});" if self.layout(ty).size else f"v{target} = (empty){{}};")
        text = self.rvalue(value)
        if self.layout(ty).size or value[0] in ("intrinsic",):
            return self.add(f"v{target} = {text};")
        return self.add(f"v{target} = (empty){{}};")

    def do_store(self, place, source):
        if not self.is_uninit(source):
            address, ty = self.place(place)
            self.put(address, self.operand(source)[0], ty)

    def do_vector(self, target, operation):
        self.assigned.add(target)
        self.vector(target, operation)

    def do_bulk(self, target, operator, sources):
        self.assigned.add(target)
        words = ", ".join(self.operand(source)[0] for source in sources)
        self.add(f"v{target} = rt_{operator[0]}({words});")

    def do_call(self, target, reference, arguments):
        self.assigned.add(target)
        self.add(f"v{target} = {self.call(reference, arguments, self.locals[target])};")

    def do_read_constant(self, target, witness, trait, index):
        self.assigned.add(target)
        kind, value = self.unit.constant_of(self.known(witness), trait, index)
        ty = self.locals[target]
        self.add(f"v{target} = {value}ull;" if kind == "number" else f"v{target} = {self.load(value, ty)};")

    def do_with_storage(self, target, ty, body):
        self.assigned.add(target)
        layout = self.layout(self.type(ty))
        self.labels += 1
        name = f"s{self.labels}"
        self.add("{")
        self.depth += 1
        self.add(f"_Alignas({layout.align}) u8 {name}[{max(1, layout.size)}];")
        self.add(f"v{target} = PTR({name});")
        self.run(body)
        self.depth -= 1
        self.add("}")

    def do_with_witness(self, *_):
        raise Unsupported("a type that a `dyn` hides")

    def do_cond(self, condition, on_true, on_false):
        self.add(f"if ({self.operand(condition)[0]}) {{")
        self.nested(on_true)
        if on_false:
            self.add("} else {")
            self.nested(on_false)
        self.add("}")

    def do_switch(self, source, arms, otherwise):
        value, ty = self.operand(source)
        name = "u64" if ty[1] in ("raw", "nonnull") else "u8" if ty[1] == "bool" else unsigned(ty[1])
        if name == "u128":
            for keys, body in arms:
                self.add("if (" + " || ".join(f"(u128){value} == {literal('u128', key)}" for key in keys) + ") {")
                self.nested(body)
                self.add("} else")
            self.add("{")
            self.nested(otherwise)
            return self.add("}")
        self.add(f"switch (({name}){value}) {{")
        for keys, body in arms:
            self.add(" ".join(f"case {literal(name, key)}:" for key in keys) + " {")
            self.nested(body)
            self.add("} break;")
        self.add("default: {")
        self.nested(otherwise)
        self.add("}")
        return self.add("}")

    def target(self):
        self.labels += 1
        self.targets.append([f"l{self.labels}", False])
        return self.targets[-1]

    def do_block(self, body):
        target = self.target()
        self.add("{")
        self.nested(body)
        self.add("}")
        self.targets.pop()
        if target[1]:
            self.add(f"{target[0]}:;")

    def do_loop(self, body):
        target = self.target()
        self.add("for (;;) {")
        self.nested(body)
        if target[1]:
            self.add(f"  {target[0]}:;")
        self.add("}")
        self.targets.pop()

    def do_exit(self, depth):
        target = self.targets[-1 - depth]
        target[1] = True
        self.add(f"goto {target[0]};")

    def do_return(self, source):
        # A type without values is the result of a function that never returns.
        is_possible = self.layout(self.result).inhabited
        self.add(f"return {self.operand(source)[0]};" if is_possible else "UNREACHABLE();")

    def do_label(self, _):
        pass

    def do_abort(self, kind):
        self.add(f"rt_{kind[0]}();")

    def do_unreachable(self):
        self.add("UNREACHABLE();")


def as_word(value):
    """A pointer or a number among the bytes of a constant. For C a pointer of 32 bits is no constant once it is an address
    of 64 bits, so there it stays a pointer."""
    return f"WORD({value[4:-1] if value.startswith('PTR(') else value})"


class Unit:
    """Collects one C file: what its roots reach, and nothing else."""

    def __init__(self, program):
        self.program, self.types = program, Types(program)
        self.sizes, self.names, self.waiting = set(), {}, []
        self.prototypes, self.bodies, self.data, self.tentative = [], [], [], []
        self.readers, self.statics, self.tables, self.thread_locals, self.calls = {}, {}, {}, {}, set()
        self.taken, self.uses, self.shows_uses, self.is_library = set(), {}, False, False

    def c_type(self, ty):
        if ty[0] == "scalar":
            return C_NAMES.get(ty[1], ty[1])
        layout = self.types.layout(ty)
        if layout.size == 0:
            return "empty"
        self.sizes.add((layout.size, layout.align))
        return f"b{layout.size}_{layout.align}"

    def unique(self, name):
        base = re.sub(r"[^A-Za-z0-9]+", "_", name).strip("_")[-60:]
        found, count = base, 1
        while found in self.taken:
            count += 1
            found = f"{base}_{count}"
        self.taken.add(found)
        return found

    def use(self, words):
        return self.uses.setdefault(words, len(self.uses))

    def function(self, item, arguments):
        key = item, tuple(arguments)
        if key not in self.names:
            self.names[key] = "f_" + self.unique(self.program.names[item])
            self.waiting.append(key)
        return self.names[key]

    def finish(self):
        while self.waiting:
            key = self.waiting.pop()
            try:
                function = Function(self, *key)
                text = function.text(self.names[key])
            except (Unsupported, NoValue) as problem:
                raise Unsupported(f"in {self.program.names[key[0]]}: {problem}") from problem
            self.prototypes.append(function.signature(self.names[key]) + ";")
            self.bodies.append(f"// {self.program.names[key[0]]}\n{text}")

    def variant_reader(self, layout):
        key = layout.tag[1], layout.tags, layout.untagged
        if key not in self.readers:
            size, tags, untagged = key
            name = self.readers[key] = f"variant_{len(self.readers)}"
            cases = [f"case {tag}ull: return {index};" for index, tag in enumerate(tags) if tag is not None]
            last = "UNREACHABLE();" if untagged is None else f"return {untagged};"
            self.prototypes.append(f"static inline u32 {name}(u{8 * size} tag) {{ switch (tag) {{ {' '.join(cases)} "
                                   f"default: {last} }} }}")
        return self.readers[key]

    def system_call(self, name):
        if name not in SYSTEM_CALLS:
            raise Unsupported(f"the system call {name}")
        self.calls.add(name)
        return name

    def constant_of(self, witness, trait, index):
        found = self.program.declaration(witness[1], "impl")
        kind, *more = found[3][index]
        if found[0] != trait:
            raise NoValue("a constant's witness is of another trait")
        if kind == "in_static":
            return "address", self.static(more[0])
        argument = witness[2][more[0]]
        if kind == "forwarded":
            return self.constant_of(argument, more[1], more[2])
        return "number", self.types.constant(argument)

    # ---- Statics and tables

    def thread_local(self, item):
        if item not in self.thread_locals:
            terms, ty = self.program.declaration(item, "thread_local")
            layout = self.types.layout(self.types.type(self.types.add_terms([], terms), ty))
            name = self.thread_locals[item] = "t_" + self.unique(self.program.names[item])
            self.prototypes.append(f"static _Thread_local _Alignas({layout.align}) u8 {name}[{max(1, layout.size)}];")
        return f"PTR({self.thread_locals[item]})"

    def static(self, number):
        if number not in self.statics:
            found = self.program.static(number)
            if found is None:
                if number != 2001:
                    raise Unsupported(f"the static {number}, which nothing defines")
                return "PTR(rt_inputs)"
            _, terms, ty, initial, is_writable = found
            name = self.statics[number] = f"g_{len(self.statics)}"
            values = self.types.add_terms([], terms)
            layout = self.types.layout(self.types.type(values, ty))
            image, pointers = bytearray(layout.size), {}
            self.encode(values, initial, image, pointers, 0)
            self.emit(name, layout, image, pointers, is_writable)
        return f"PTR(&{self.statics[number]})"

    def table(self, witness):
        """A witness as a value: two words for each of its parts, and then its methods."""
        if witness not in self.tables:
            name = self.tables[witness] = f"w_{len(self.tables)}"
            found, values = self.types.impl(witness)
            words = []
            for index in found[2]:
                part = self.types.lookup(values, index)
                if part[0] == "impl":
                    words += [self.table(part), "0"]
                elif part[0] == "const":
                    words += [f"{part[1]}ull", "0"]
                else:
                    layout = self.types.layout(part)
                    words += [f"{layout.size}ull", f"{layout.align}ull"]
            methods = []
            for function, own in found[4]:
                count = self.program.item(function)[0][0]
                arguments = tuple(self.types.lookup(values, index) for index in own)
                methods.append(self.function(function, arguments) if len(arguments) == count else "0")
            entries = ", ".join(map(as_word, words + methods))
            shape = f"{{ u64 parts; word words[{len(words) + len(methods)}]; }}"
            self.define(name, "const ", f"s_{name} {shape}", f"{{ {len(words)}, {{ {entries} }} }}")
        return f"PTR(&{self.tables[witness]}.words)"

    def emit(self, name, layout, image, pointers, is_writable):
        """Defines bytes that have pointers among them."""
        const = "" if is_writable else "const "
        fields, values, at = [], [], 0

        def flush(end):
            if end > at:
                fields.append(f"u8 a{at}[{end - at}];")
                part = image[at:end]
                values.append("{" + ",".join(map(str, part)) + "}" if any(part) else "{0}")

        for offset in sorted(pointers):
            flush(offset)
            fields.append(f"word p{offset};")
            values.append(as_word(pointers[offset]))
            at = offset + 8
        flush(len(image))
        if not fields:
            fields, values = ["u8 a0[1];"], ["{0}"]
        shape = f"__attribute__((packed, aligned({layout.align}))) s_{name} {{ {' '.join(fields)} }}"
        self.define(name, const, shape, "{ " + ", ".join(values) + " }")

    def define(self, name, const, shape, value):
        """Declares it first, so that data can point to each other in a cycle."""
        self.tentative.append(f"struct {shape};\nstatic {const}struct s_{name} {name};")
        self.data.append(f"static {const}struct s_{name} {name} = {value};")

    def encode(self, values, constant, image, pointers, at):
        kind, *more = constant
        if kind == "scalar":
            size = self.types.layout(self.types.type(values, more[0])).size
            image[at:at + size] = more[1].to_bytes(size, "little")
        elif kind == "aggregate":
            layout = self.types.layout(self.types.type(values, more[0]))
            fields, variant = more[2], more[1]
            if isinstance(fields, bytes):
                image[at:at + len(fields)] = fields
            else:
                for (offset, _), field in zip(layout.variants[variant], fields):
                    self.encode(values, field, image, pointers, at + offset)
            tag = layout.tags[variant] if layout.tags else None
            if tag is not None:
                offset, size = layout.tag
                image[at + offset:at + offset + size] = tag.to_bytes(size, "little")
        elif kind == "repeat":
            ty, count, element = self.types.type(values, more[0]), more[1], more[2]
            size = self.types.layout(ty).size // count if count else 0
            if isinstance(element, bytes):
                image[at:at + count] = element[:1] * count
            else:
                for number in range(count):
                    self.encode(values, element[0], image, pointers, at + number * size)
        elif kind == "function":
            pointers[at] = self.function(more[0], tuple(self.types.lookup(values, index) for index in more[1]))
        elif kind == "table":
            pointers[at] = self.table(self.types.lookup(values, more[0]))
        elif kind == "static":
            if more[1]:
                raise Unsupported("a pointer into the middle of a static")  # Rattle can't prove one yet either.
            pointers[at] = self.static(more[0])

    def text(self, title, more):
        structs = [f"typedef struct {{ _Alignas({align}) u8 b[{size}]; }} b{size}_{align};"
                   for size, align in sorted(self.sizes)]
        uses = "" if not self.shows_uses else "\n".join([
            f"#define RT_USES {len(self.uses)}", "static const char *const rt_uses[RT_USES] = {",
            *(f'  "{words}",' for words in self.uses), "};"])
        library = "#define RT_LIBRARY" if self.is_library else ""
        parts = [title, uses, library, '#include "runtime.h"', "\n".join(structs), "\n".join(self.tentative), "\n".join(self.prototypes),
                 "\n".join(self.data), "\n\n".join(self.bodies), more]
        return "\n\n".join(part for part in parts if part) + "\n"


def main():
    words = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    words.add_argument("program")
    words.add_argument("output")
    words.add_argument("--exports", metavar="HEADER", help="makes a library of what this C header has, and no main")
    words.add_argument("--uses", action="store_true",
                       help="the program writes down what it runs of the language, to the file $RT_USED")
    options = words.parse_args()
    unit = Unit(Program(options.program))
    unit.shows_uses = options.uses
    if options.exports:
        from exports import wrappers
        unit.is_library = True
        more = wrappers(unit, Path(options.exports))
    else:
        name = unit.function(unit.program.main, ())
        more = f"int main(int count, char **words) {{\n  rt_begin(count, words);\n  {name}();\n  rt_write_uses();\n  return 0;\n}}"
    unit.finish()
    title = f"// Made by tools/translate/to_c.py from the proven program {unit.program.names[unit.program.main]}. Don't edit."
    Path(options.output).write_text(unit.text(title, more))
    print(f"{len(unit.names)} functions, {len(unit.statics)} statics, {len(unit.tables)} tables,"
          f" system calls: {', '.join(sorted(unit.calls)) or 'none'}")


if __name__ == "__main__":
    try:
        main()
    except Unsupported as problem:
        sys.exit(f"to_c.py can't translate this yet: {problem}")
