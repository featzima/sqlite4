"""planted.py MIR EXPECTED THREADS: checks that tests/language would notice a mistake in the translator.

MIR is the proven MIR of the program in this folder. EXPECTED is what its official build prints, and THREADS what it
prints for the argument `threads`. Each mistake goes into a copy of tools/translate. It is noticed if the copy fails,
clang refuses its C, or the program ends badly or prints anything else. Without a mistake the same steps must succeed.
"""
import os
import shutil
import subprocess
import sys
import tempfile
import threading
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

TO_C, LAYOUT, RUNTIME = "to_c.py", "layout.py", "runtime.h"

# A title, the build that has to notice it, a file, and the edit
MISTAKES = [
    ("less than also takes equal numbers", "plain", TO_C, '"lt": "<"', '"lt": "<="'),
    ("the least of two is the largest", "plain", TO_C, "'<' if kind == 'min' else '>'", "'>' if kind == 'min' else '<'"),
    ("a negative number is shifted without its sign", "plain", TO_C, 'f"({name})({a} >> {amount})"',
     'f"({name})(({bits}){a} >> {amount})"'),
    ("a shift by more than the width", "checked", TO_C, 'f"((u32){b} & {width - 1})"', 'f"((u32){b})"'),
    ("a cast forgets the sign", "plain", TO_C, 'return f"({self.c(self.type(to))}){operand(source)[0]}"',
     'n = self.type(from_)[1]; return f"({self.c(self.type(to))})({unsigned(n) if n[0] == "i" else self.c(self.type(from_))}){operand(source)[0]}"'),
    ("a variant's tag isn't written", "plain", TO_C, "        if tag is not None:\n            offset, size = layout.tag\n            self.add(",
     "        if tag == 1:\n            offset, size = layout.tag\n            self.add("),
    ("both branches of an `if` change places", "plain", TO_C, "def do_cond(self, condition, on_true, on_false)",
     "def do_cond(self, condition, on_false, on_true)"),
    ("a `break` leaves only the innermost loop", "plain", TO_C, "target = self.targets[-1 - depth]", "target = self.targets[-1]"),
    ("a `switch` runs on into the next case", "plain", TO_C, 'self.add("} break;")', 'self.add("}")'),
    ("a nested field is at its inner offset", "plain", TO_C, "                offset += by\n", "                offset = by\n"),
    ("elements stand as far apart as they are aligned", "plain", TO_C,
     "self.operand(projection[1])[0]} * {self.layout(ty).size}u)\"\n            elif", "self.operand(projection[1])[0]} * {self.layout(ty).align}u)\"\n            elif"),
    ("a static's second pointer is its first", "plain", TO_C, "values.append(as_word(pointers[offset]))", "values.append(as_word(pointers[min(pointers)]))"),
    ("a trait object calls the next method", "plain", RUNTIME, "[-1] + index]", "[-1] + index + 1]"),
    ("an array is only half filled", "plain", TO_C, "CONVERT(u8, {self.c(element)}, {value}), {ty[2]}ull", "CONVERT(u8, {self.c(element)}, {value}), {ty[2] // 2}ull"),
    ("fetch_add gives the new number", "plain", TO_C, 'f"__atomic_fetch_{change[operator[0]]}(', 'f"__atomic_{change[operator[0]]}_fetch('),
    ("threads share their thread locals", "plain", TO_C, "static _Thread_local", "static"),
    ("atomics don't order other accesses", "threads", TO_C, '"acquire_release": ("ACQUIRE", "RELEASE", "ACQ_REL")',
     '"acquire_release": ("RELAXED", "RELAXED", "RELAXED")'),
    ("the untagged variant is read as the first", "plain", TO_C, 'f"return {untagged};"', '"return 0;"'),
    ("a niche starts one value late", "plain", LAYOUT, "gap.start + (0 if at_end else wanted)", "gap.start + (1 if at_end else wanted)"),
    ("zero has no zeros at its end", "plain", RUNTIME, "(u32)__builtin_ctzll(a) : W", "(u32)__builtin_ctzll(a) : 0"),
    ("a sum always saturates upward", "plain", RUNTIME, "(b < 0 ? LEAST(T) : MOST(T))", "MOST(T)"),
    ("the high half of a product is the low one", "plain", RUNTIME, "*high = (T)(both >> W);", "*high = (T)both;"),
    ("a rotation goes the wrong way", "plain", RUNTIME, "(u##W)((a << n) | (a >> (W - n)))", "(u##W)((a >> n) | (a << (W - n)))"),
    ("two bytes aren't swapped", "plain", RUNTIME, "return __builtin_bswap16(a);", "return a;"),
    ("a float is rounded up in place of down", "plain", RUNTIME, "return __builtin_floor##S(a);", "return __builtin_ceil##S(a);"),
    ("a float at the limit doesn't saturate", "plain", RUNTIME, "if (a >= limit) return MOST(T);", "if (a > limit) return MOST(T);"),
    ("overlapping bytes are copied as if they didn't", "checked", RUNTIME, "memmove(REAL(to), REAL(from), size)", "memcpy(REAL(to), REAL(from), size)"),
    ("a block that moves loses its second half", "plain", RUNTIME, "size < new_size ? size : new_size", "size / 2"),
    ("bytes compare as signed numbers", "plain", RUNTIME, "int order = memcmp(REAL(a), REAL(b), size);",
     "int order = 0; for (u64 i = 0; i < size && !order; i++) order = (i8)a[i] - (i8)b[i];"),
]


def run(words, most):
    """Returns a program's status, what it printed and its messages. One that prints more than `most` bytes is stopped there,
    with 0 as its status. After two minutes the status is None: the right one took 17 seconds when the machine was busy."""
    late = []
    with (subprocess.Popen(words, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as program,
          ThreadPoolExecutor(1) as pool):
        timer = threading.Timer(120, lambda: (late.append(True), program.kill()))
        timer.start()
        said = pool.submit(program.stderr.read, 1 << 20)
        text = program.stdout.read(most + 1)
        if len(text) > most:
            program.kill()
        status = program.wait()
        timer.cancel()
        return (None if late else 0 if len(text) > most else status), text, said.result()


def outcome(mistake, mir, texts):
    """Returns None if everything works, and otherwise how the mistake was noticed."""
    title, build, name, old, new = mistake
    with tempfile.TemporaryDirectory() as folder:
        copy = Path(folder) / "translate"
        shutil.copytree("tools/translate", copy, ignore=shutil.ignore_patterns("__pycache__"))
        if name:
            text = (copy / name).read_text()
            if text.count(old) != 1:
                raise SystemExit(f"{title}: {name} has {text.count(old)} times: {old}")
            (copy / name).write_text(text.replace(old, new))
        flags = {"plain": ["fast", "-O0", "-Wno-frame-larger-than"], "checked": ["checked", "-O0"],
                 "threads": ["fast", "-O1", "-fsanitize=thread", "-Wno-frame-larger-than"]}[build]
        steps = [("the translator fails", [sys.executable, copy / "to_c.py", mir, f"{folder}/it.c"]),
                 ("clang refuses it", [copy / "cc.sh", *flags, "-o", f"{folder}/it", f"{folder}/it.c"])]
        for failure, command in steps:
            if subprocess.run(command, capture_output=True).returncode:
                return failure
        expected = texts[build == "threads"]
        status, text, said = run([f"{folder}/it"] + (["threads"] if build == "threads" else []), len(expected))
        if status is None:
            return "it doesn't end"
        if status:
            said = [line for line in said.decode(errors="replace").splitlines() if "rror" in line or "WARNING" in line]
            return f"it ends with {status}" + (f": {said[0].strip()[:90]}" if said else "")
        if text != expected:
            lines = zip(text.splitlines(), expected.splitlines())
            return f"line {next((number for number, (a, b) in enumerate(lines, 1) if a != b), 'count')} differs"


def main():
    mir, texts = sys.argv[1], [Path(name).read_bytes() for name in sys.argv[2:4]]
    controls = [(f"no mistake, {build}", build, None, None, None) for build in ("plain", "checked", "threads")]
    with ThreadPoolExecutor(max(2, os.cpu_count() * 2 // 3)) as pool:
        results = list(pool.map(lambda it: outcome(it, mir, texts), controls + MISTAKES))
    wrong = 0
    for (title, *_), result in zip(controls, results):
        wrong += result is not None
        print(f"  {title}: {result or 'the same text as the official build'}")
    for (title, *_), result in zip(MISTAKES, results[len(controls):]):
        wrong += result is None
        print(f"  {title}: {result or 'NOT NOTICED'}")
    print(f"{len(MISTAKES)} mistakes planted in the translator, {wrong} ended wrongly")
    return wrong > 0


if __name__ == "__main__":
    sys.exit(main())
