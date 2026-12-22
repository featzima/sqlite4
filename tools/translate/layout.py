"""Types with all generic arguments filled in, and how they lie in memory.

This follows rattle/logic/semantics/language/src: Types.antt, Layout.antt and Layout/{Scalars,Shapes,Rules}.antt,
with the same names. The proofs hold for these layouts, so the translated program has to use the same.

A type is a tuple: ("scalar", NAME), ("array", TYPE, LENGTH), ("simd", TYPE, COUNT), ("maybe_uninit", TYPE) or
("named", ID, ARGUMENTS). A generic argument can also be ("const", NUMBER) or a witness, ("impl", ID, ARGUMENTS).
"""

from collections import namedtuple

WIDTHS = {kind + str(width): width for kind in "ui" for width in (8, 16, 32, 64, 128)}
FLOATS = {"f32": 32, "f64": 64}
MAX_ALIGN = 16  # of a number

Niche = namedtuple("Niche", "offset size start count")  # these numbers never occur in these bytes
NO_NICHE = Niche(0, 0, 0, 0)

# Each variant lists its fields' offsets and types. `tags` has the number that each variant puts into the tag, if
# any, and any other number stands for `untagged`.
Layout = namedtuple("Layout", "size align inhabited niche variants tag tags untagged")

Case = namedtuple("Case", "index discriminant order fields size align niche")
Plan = namedtuple("Plan", "size align start tag tag_of untagged niche")


class NoValue(Exception):
    """A term has no value, or a type has no layout."""


def scalar(name):
    return ("scalar", name)


UNIT, BOOL, USIZE, RAW, NONNULL = map(scalar, ("unit", "bool", "u64", "raw", "nonnull"))


def round_up(number, align):
    return number + -number % align


def largest(numbers):
    return max(numbers, default=0)


def last_best(score, items):
    """The last item with the highest score."""
    best = None
    for item in items:
        if best is None or score(item) >= score(best):
            best = item
    return best


def is_empty(layout):
    return layout.size == 0 and layout.align == 1


def place(order, start, fields):
    """The offset of each field, if they lie in this order from `start` on."""
    offsets, end = [0] * len(fields), start
    for number in order or range(len(fields)):
        offsets[number] = round_up(end, fields[number].align)
        end = offsets[number] + fields[number].size
    return offsets


def fields_end(offsets, fields):
    return largest(offset + field.size for offset, field in zip(offsets, fields))


def best_niche(size, niches):
    most = largest(gap.count for gap in niches)
    equals = [gap for gap in niches if gap.count >= max(1, most)]
    if not equals:
        return NO_NICHE
    first = last_best(lambda gap: size - gap.offset, equals)
    last = last_best(lambda gap: gap.offset, equals)
    return last if 0 < first.offset and size - (first.offset + first.size) < last.offset else first


def has_no_values(case):
    return any(not field.inhabited for field in case.fields)


def is_present(case):
    return not (has_no_values(case) and all(map(is_empty, case.fields)))


def fits_in(size, numbers):
    below_zero = largest(-n for n in numbers if n < 0)
    limit = 256 ** size if below_zero == 0 else 256 ** size // 2
    return below_zero <= limit and largest(n for n in numbers if n > 0) < limit


def longest_gap(count, used):
    if not used:
        return 1, count - 1
    greatest = max(used)

    def steps(start, end):
        return (end + count - start - 1) % count

    def score(number):
        return min(min(steps(number, other) for other in used), count) * count + steps(number, greatest)

    best = last_best(score, used)
    return (best + 1) % count, min(min(steps(best, other) for other in used), count)


def takes_the_end(gap, wanted):
    count = 256 ** gap.size
    first_valid, last_valid = (gap.start + gap.count) % count, (gap.start + count - 1) % count

    def from_zero(number):
        return min(number % count, count - number % count)

    if wanted == 1 and not (first_valid == 0 and last_valid == 1):
        return from_zero(gap.start + gap.count - 1) <= from_zero(gap.start)
    if first_valid > last_valid:
        return False
    return wanted <= first_valid if first_valid + last_valid < count else count < last_valid + wanted


def cases_align(cases):
    return max(1, largest(case.align for case in cases))


def discriminants(cases):
    return [case.discriminant for case in cases if not has_no_values(case)]


def with_no_tag(cases):
    present, align = [case for case in cases if is_present(case)], cases_align(cases)
    only = present[0] if present else None
    size = round_up(largest(case.size for case in cases), align)
    return Plan(size, align, lambda case: 0, (0, 0), lambda case: None,
                only and only.index, only.niche if only else NO_NICHE)


def tag_size(cases):
    def first_align(case):
        in_memory = [case.fields[number] for number in case.order] or case.fields
        return next((field.align for field in in_memory if not is_empty(field)), 32)

    room = min([32, *map(first_align, cases)])
    narrowest = min([8, *(size for size in (1, 2, 4) if fits_in(size, discriminants(cases)))])
    return max(narrowest, min(room, 8)) if room <= 16 else narrowest


def with_tag_in_front(cases, size):
    align, count = max(size, cases_align(cases)), 256 ** size
    last_byte = largest(fields_end(place(case.order, size, case.fields), case.fields) for case in cases)
    start, free = longest_gap(count, [number % count for number in discriminants(cases)])
    return Plan(round_up(max(size, last_byte), align), align, lambda case: size, (0, size),
                lambda case: None if has_no_values(case) else case.discriminant % count,
                None, Niche(0, size, start, free))


def with_tag_in_niche(cases):
    host = last_best(lambda case: case.size, cases)
    gap = host.niche
    guests = [case.index for case in cases if is_present(case) and case.index != host.index]
    lowest = min([len(cases), *guests])
    wanted = max(0, largest(guests) + 1 - lowest)
    left, at_end = gap.count - wanted, takes_the_end(gap, wanted) if gap.size else False
    first_tag = gap.start + (left if at_end else 0)
    align = cases_align(cases)
    size = round_up(host.size, align)

    def start(case):
        fits_before = case.index == host.index or case.size <= gap.offset
        return 0 if fits_before else round_up(gap.offset + gap.size, case.align)

    def tag_of(case):
        if lowest <= case.index < lowest + wanted and case.index != host.index:
            return (first_tag + case.index - lowest) % 256 ** gap.size
        return None

    if wanted > gap.count or any(start(case) + case.size > size for case in cases):
        return None
    niche = Niche(gap.offset, gap.size, gap.start + (0 if at_end else wanted), left)
    return Plan(size, align, start, (gap.offset, gap.size), tag_of, host.index, niche)


def best_plan(cases):
    if sum(map(is_present, cases)) <= 1:
        return with_no_tag(cases)
    plain, other = with_tag_in_front(cases, tag_size(cases)), with_tag_in_niche(cases)
    if other and (other.size < plain.size or other.size == plain.size and plain.niche.count < other.niche.count):
        return other
    return plain


class Types:
    """Works out terms, types and layouts, given the program's declarations."""

    def __init__(self, program):
        self.program, self._layouts, self._parts = program, {}, {}

    # ---- Terms

    def environment(self, generics, arguments):
        count, terms = generics
        if len(arguments) != count:
            raise NoValue("the number of generic arguments is wrong")
        return self.add_terms(list(arguments), terms)

    def add_terms(self, values, terms):
        """Adds the terms' values. One with no value is harmless until it is used."""
        for term in terms:
            try:
                values.append(self._term(values, term))
            except NoValue as error:
                values.append(error)
        return values

    def lookup(self, values, index):
        if isinstance(values[index], NoValue):
            raise values[index]
        return values[index]

    def type(self, values, ty):
        name = ty[0]
        if name == "term":
            return self.lookup(values, ty[1])
        if name in ("int", "float"):
            return scalar(ty[1][0])
        if name == "maybe_nan":
            return scalar("maybe_nan_" + ty[1][0])
        return scalar({"usize": "u64", "isize": "i64"}.get(name, name))

    def _term(self, values, term):
        name, *parts = term
        if name == "type":
            return self.type(values, parts[0])
        if name in ("fixed_array", "fixed_simd"):
            return (name.removeprefix("fixed_"), self.type(values, parts[0]), parts[1])
        if name == "maybe_uninit":
            return (name, self.type(values, parts[0]))
        if name == "const":
            return term
        if name in ("array", "simd"):
            return (name, self.lookup(values, parts[0]), self.constant(self.lookup(values, parts[1])))
        if name in ("named", "impl"):
            return (name, parts[0], tuple(self.lookup(values, index) for index in parts[1]))
        witness = self.lookup(values, parts[0])
        if name == "part":
            return self.part(witness, parts[1])
        return ("impl", witness[1], witness[2] + tuple(self.lookup(values, index) for index in parts[1]))

    def constant(self, value):
        if value[0] != "const":
            raise NoValue("a length is no constant")
        return value[1]

    def impl(self, witness):
        """A witness's impl, and the values of its terms."""
        found = self.program.declaration(witness[1], "impl")
        return found, self.environment(found[1], witness[2])

    def part(self, witness, index, depth=0):
        key = witness, index
        if key not in self._parts:
            self._parts[key] = NoValue("a part is defined by itself")
            found, values = self.impl(witness)
            self._parts[key] = self.lookup(values, found[2][index])
        if isinstance(self._parts[key], NoValue):
            raise self._parts[key]
        return self._parts[key]

    def method(self, witness, trait, index, more):
        """The function and all the generic arguments that a witness's method stands for."""
        found, values = self.impl(witness)
        if found[0] != trait:
            raise NoValue("a method's witness is of another trait")
        function, own = found[4][index]
        return function, tuple(self.lookup(values, argument) for argument in own) + tuple(more)

    # ---- Layouts

    def layout(self, ty):
        if ty not in self._layouts:
            self._layouts[ty] = None  # A type that holds itself by value has no layout.
            self._layouts[ty] = self._lay_out(ty)
        if self._layouts[ty] is None:
            raise NoValue(f"{ty} has no layout")
        return self._layouts[ty]

    def _lay_out(self, ty):
        kind = ty[0]
        if kind == "scalar":
            return self._scalar(ty[1])
        if kind == "maybe_uninit":
            inner = self.layout(ty[1])
            return Layout(inner.size, inner.align, True, NO_NICHE, (), (0, 0), (), None)
        if kind in ("array", "simd"):
            element, count = self.layout(ty[1]), ty[2]
            fields = [(number * element.size, ty[1]) for number in range(count)] if count <= 4096 else None
            align = element.align if kind == "array" else count * element.size
            return Layout(count * element.size, align, count == 0 or element.inhabited,
                          element.niche if count else NO_NICHE, (fields,), (0, 0), (), 0)
        if kind == "named":
            return self._arrange(*self.program.declaration(ty[1], "type"), ty[2])
        raise NoValue(f"{kind} is no type")

    def _scalar(self, name):
        def plain(size, start=0, count=0):
            niche = Niche(0, size, start, count) if count else NO_NICHE
            return Layout(size, max(1, min(size, MAX_ALIGN)), True, niche, (), (0, 0), (), None)

        if name == "unit":
            return plain(0)
        if name == "bool":
            return plain(1, 2, 254)
        if name in ("raw", "nonnull"):
            return plain(8, 0, int(name == "nonnull"))
        return plain((WIDTHS.get(name) or FLOATS[name.removeprefix("maybe_nan_")]) // 8)

    def _arrange(self, generics, variants, repr_, hides_niche, arguments):
        orders, numbers, tag, least_align, valid = repr_
        values = self.environment(generics, arguments)
        types = [[self.type(values, field) for field in fields] for fields in variants]
        cases = []
        for index, its_types in enumerate(types):
            fields = [self.layout(field) for field in its_types]
            order = orders[index] if index < len(orders) else ()
            offsets = place(order, 0, fields)
            align = max(1, least_align, largest(field.align for field in fields))
            size = round_up(fields_end(offsets, fields), align)
            niches = [field.niche._replace(offset=offset + field.niche.offset) for offset, field in zip(offsets, fields)]
            number = numbers[index] if index < len(numbers) else index
            cases.append(Case(index, number, order, fields, size, align, best_niche(size, niches)))
        plan = with_tag_in_front(cases, WIDTHS[tag[0]] // 8) if tag else best_plan(cases)
        niche = plan.niche
        if valid:
            count, (first, last) = 256 ** plan.size, valid
            past = min(last + 1, count)
            niche = Niche(0, plan.size, past % count, count - (past - first))
        placed = tuple(list(zip(place(case.order, plan.start(case), case.fields), its_types))
                       for case, its_types in zip(cases, types))
        return Layout(plan.size, plan.align, not all(map(has_no_values, cases)), NO_NICHE if hides_niche else niche,
                      placed, plan.tag, tuple(map(plan.tag_of, cases)), plan.untagged)
