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

CASES = CAT
