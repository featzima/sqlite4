"""Writes the C functions that a library offers. Each checks its pointers and calls the translated function.

The library's header is the list. Its prototype `RESULT sqlite4_NAME(..);` in crates/CRATE/sqlite4.h stands for the
function CRATE::NAME, whose types have to fit:

    &[u8], &mut [u8]       a pointer, and a size_t called `size`. NULL is fine if the size is 0.
    &T, &mut T, Box<T>     a pointer, which must not be NULL
    Option<Box<T>>         a pointer, where NULL is None
    a number or a bool     C's type of the same size and sign
    -> &[u8]               a pointer, and one more parameter at the end that gets the size

MIR doesn't say what a reference points to, whether it is `mut`, or how a parameter is called. The crate's source does, so
the whole prototype also has to be the one that follows from the signature in crates/CRATE/src/lib.rt.
"""

import re

NUMBERS = {"uint8_t": "u8", "uint16_t": "u16", "uint32_t": "u32", "uint64_t": "u64", "size_t": "u64", "int8_t": "i8",
           "int16_t": "i16", "int32_t": "i32", "int64_t": "i64", "bool": "bool", "float": "f32", "double": "f64"}
POINTER, OPTIONAL = "pointer", "optional pointer"


class Mismatch(Exception):
    pass


def prototypes(header, keep_nullable=False):
    """Each prototype's result, name and parameters. A parameter is its type and its name."""
    text = re.sub(r"/\*.*?\*/|//[^\n]*", " ", header.read_text(), flags=re.S)
    text = re.sub(r"^\s*#.*$", "", text, flags=re.M)
    prefix = header.stem + "_"
    text = re.sub(rf"\b{prefix.upper()}NULLABLE\b", "NULLABLE" if keep_nullable else " ", text)
    for result, name, words in re.findall(rf"\b{prefix.upper()}API\s+([^();]*?)\b{prefix}(\w+)\(([^)]*)\)\s*;", text):
        parameters = []
        for word in words.split(","):
            if word.strip() != "void":
                kind, own = re.fullmatch(r"\s*(.*?)(\w+)\s*", word, flags=re.S).groups()
                parameters.append((" ".join(kind.split()), own))
        yield " ".join(result.split()), prefix + name, name, parameters


def spelled(prototype):
    """A prototype's result and parameters, all in the same spelling. Only here it counts whether a pointer may be NULL."""
    return [" ".join(re.sub(r"\*", " * ", word).split()) for word in prototype]


def expected(name, prefix, words, result):
    """The prototype that follows from a signature. A `?` at the end stands for any name."""
    def named(ty):
        found = {own: c_type for c_type, own in NUMBERS.items() if c_type != "size_t"} | {"usize": "size_t"}
        return found.get(ty) or prefix + ty.lower()

    def c_type(ty):
        for form, spelling in ((r"&mut \[(\w+)\]", "{} * NULLABLE"), (r"&\[(\w+)\]", "const {} * NULLABLE"), (r"&mut (\w+)", "{} *"),
                               (r"&(\w+)", "const {} *"), (r"Option<Box<(\w+)>>", "{} * NULLABLE"), (r"Box<(\w+)>", "{} *"), (r"(\w+)", "{}")):
            if found := re.fullmatch(form, ty):
                return spelling.format(named(found[1]))
        raise Mismatch(f"`{ty}` has no form in C")

    parameters = []
    for word in filter(None, (word.strip() for word in words.split(","))):
        own, ty = (part.strip() for part in word.split(":", 1))
        own = own.removeprefix("_")
        parameters.append(f"{c_type(ty)} {own}")
        if ty.endswith("]"):
            parameters.append(f"size_t {own}_size")
    gives = c_type(result) if result else "void"
    if result.endswith("]"):
        gives = gives.removesuffix(" NULLABLE")
        parameters.append("size_t * ?")
    return [gives, *parameters]


def check_signatures(header):
    """Refuses a header whose prototypes aren't those of the crate's functions."""
    source = re.sub(r"'\w+ ?|<'\w+>|//[^\n]*", "", (header.parent / "src/lib.rt").read_text())
    prefix = header.stem + "_"
    functions = {}
    for name, words, result in re.findall(r"^pub fn (\w+)(?:<>)?\(([^)]*)\)(?: -> ([^\n{]*))?", source, flags=re.M):
        functions[name] = expected(name, prefix, words.replace("<>", ""), result.replace("<>", "").strip())
    for result, c_name, name, parameters in prototypes(header, keep_nullable=True):
        if name not in functions:
            raise SystemExit(f"{header}: {c_name}: the crate has no such function")
        said = spelled([result, *(f"{kind} {own}" for kind, own in parameters)])
        for given, wanted in zip([*said, *[""] * 9], [*functions[name], *[""] * 9]):
            # A function with only one size may call it just that.
            alike = (given == "size_t size" and wanted.endswith("_size")) or (wanted.endswith("?") and given.startswith(wanted[:-1]))
            if given != wanted and not alike:
                raise SystemExit(f"{header}: {c_name}: it has `{given}`, but the function stands for `{wanted}`")


def parts(types, ty, at=0):
    """The numbers and pointers that a value consists of, each with its place in the value."""
    if ty[0] == "scalar":
        return [] if ty[1] == "unit" else [(at, POINTER if ty[1] in ("raw", "nonnull") else ty[1])]
    layout = types.layout(ty)
    if len(layout.variants) == 1:
        return [part for offset, field in layout.variants[0] for part in parts(types, field, at + offset)]
    if layout.size == 8 and layout.tags == (0, None):  # None is the null that no pointer has
        [(offset, field)] = layout.variants[1]
        if parts(types, field, at + offset) == [(at, POINTER)]:
            return [(at, OPTIONAL)]
    raise Mismatch(f"a value of {layout.size} bytes has no form in C")


def item_of(unit, path):
    """A function's number."""
    found = [number for number, name in unit.program.names.items() if name == path]
    if len(found) != 1:
        raise Mismatch(f"the program has {len(found)} functions {path}. It has to call each one.")
    return found[0]


def wrapper(unit, crate, result, c_name, name, parameters):
    item = item_of(unit, f"{crate}::{name}")
    generics, wanted, gives, *_ = unit.program.item(item)
    if generics[0]:
        raise Mismatch("it is generic")
    values = unit.types.environment(generics, ())
    words = ", ".join(f"{kind}{'' if kind.endswith('*') else ' '}{own}" for kind, own in parameters) or "void"
    lines = [f"SQLITE4_API {result}{'' if result.endswith('*') else ' '}{c_name}({words}) {{"]
    left, given = list(parameters), []

    def take(expected):
        if not left:
            raise Mismatch(f"the header has too few parameters: {expected} is missing")
        kind, own = left.pop(0)
        if (POINTER if kind.endswith("*") else NUMBERS.get(kind)) != expected:
            raise Mismatch(f"`{kind} {own}` stands for {expected}")
        return own

    for number, ty in enumerate(unit.types.type(values, ty) for ty in wanted):
        found = parts(unit.types, ty)
        kinds = [kind for _, kind in found]
        c_type = unit.c_type(ty)
        if kinds == [POINTER, "u64"]:
            own, size = take(POINTER), take("u64")
            if size != "size" and not size.endswith("_size"):  # Two numbers in the wrong order look the same.
                raise Mismatch(f"the size of `{own}` is called `{size}`")
            given_here = [f'rt_bytes(PTR({own}), {size}, "{c_name}: `{own}` is NULL")', size]
        elif kinds == [POINTER]:
            own = take(POINTER)
            given_here = [f'rt_given(PTR({own}), "{c_name}: `{own}` is NULL")']
        elif kinds == [OPTIONAL]:
            given_here = [f"PTR({take(POINTER)})"]
        elif len(kinds) == 1:
            given_here = [take(kinds[0])]
        else:
            raise Mismatch(f"parameter {number + 1} has no form in C")
        if ty[0] == "scalar":
            given.append(given_here[0])
            continue
        lines.append(f"  {c_type} p{number};")
        for (offset, kind), value in zip(found, given_here):
            lines.append(f"  PUT({'ptr' if 'pointer' in kind else kind}, p{number}.b + {offset}, {value});")
        given.append(f"p{number}")

    gives = unit.types.type(values, gives)
    found = parts(unit.types, gives)
    kinds = [kind for _, kind in found]
    call = f"{unit.function(item, ())}({', '.join(given)})"
    if not kinds:
        expected = "void"
        lines.append(f"  {call};")
    elif kinds == [POINTER, "u64"]:
        expected, size = POINTER, take(POINTER)
        lines += [f"  {unit.c_type(gives)} rt_back = {call};", f"  u64 rt_count = LOAD(u64, rt_back.b + {found[1][0]});",
                  f'  *(size_t *)REAL(rt_given(PTR({size}), "{c_name}: `{size}` is NULL")) = (size_t)rt_count;',
                  f'  return ({result})REAL(rt_count ? LOAD(ptr, rt_back.b + {found[0][0]}) : PTR(rt_nothing));']
    elif len(kinds) == 1:
        expected = POINTER if "pointer" in kinds[0] else kinds[0]
        value = call if gives[0] == "scalar" else f"LOAD(ptr, ({{ {unit.c_type(gives)} r = {call}; r; }}).b)"
        lines.append(f"  return {f'({result})REAL({value})' if expected == POINTER else value};")
    else:
        raise Mismatch("its result has no form in C")
    if left:
        raise Mismatch(f"the header has more parameters than the function: `{left[0][0]} {left[0][1]}`")
    if (POINTER if result.endswith("*") else NUMBERS.get(result, result)) != expected:
        raise Mismatch(f"the result `{result}` stands for {expected}")
    return "\n".join([*lines, "}"])


def wrappers(unit, header):
    """The C text of all wrappers, and of what a thread does at its end."""
    check_signatures(header)
    crate, found = header.parent.name, []
    for result, c_name, name, parameters in prototypes(header):
        try:
            found.append(wrapper(unit, crate, result, c_name, name, parameters))
        except Mismatch as problem:
            raise SystemExit(f"{header}: {c_name}: {problem}") from problem
    ending = unit.function(item_of(unit, "os::thread_local::destroy_all"), ())
    unit.finish()
    # The thread may call the library again from another destructor. It then has to look like a new one.
    resets = [f"  FILL({name}, 0, sizeof {name});" for name in unit.thread_locals.values()]
    leave = "\n".join(["static void rt_leave_thread(void) {", f"  {ending}();", *resets, "}"])
    return "\n\n".join([f'#include "{header.name}"', leave, *found])
