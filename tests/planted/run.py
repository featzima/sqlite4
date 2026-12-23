"""Checks that the prover refuses every planted bug, and for the reason that was planted.

Each case is a copy of its crate with an edit in it. The copies stand in /src/planted, beside the copy of
the project that docker/run.sh makes, and Bazel proves as many at once as there is room for on the disk.
Some edits are harmless and have to prove, which shows that a refusal comes from the bug itself.
Arguments choose crates, such as //crates/varint. After --show it prints what the prover said about each edit. While you
write new cases, give them `?` as the text of the refusal: after --new it tries only those.
"""
import json
import shutil
import subprocess
import sys
import tempfile
import time
from collections import defaultdict
from pathlib import Path
from urllib.parse import unquote, urlparse

from cases import CASES

copy = Path("/src")
planted = copy / "planted"

# Rattle reserves 3,520 MB for a crate's theorem, but none of ours takes more than 1,400 MB. This lets six run at once.
MEMORY = "--local_resources=memory=21500"


def room(case):
    """What Bazel makes of an edited crate takes about as much of the disk as what it made of the crate itself."""
    made = copy / "bazel-bin" / case.target.removeprefix("//")
    return sum(file.lstat().st_size for file in made.rglob("*") if file.is_file()) or 100_000_000


def plant(number, case):
    """Copies the case's crate, edits the copy and returns its label."""
    source = copy / case.target.removeprefix("//")
    folder = planted / str(number)
    shutil.copytree(source, folder)
    for name, old, new in case.edits:
        file = folder / name
        text = file.read_text()
        if old not in text:
            raise SystemExit(f"{case.target}, {case.title}: {name} doesn't have the text: {old}")
        file.write_text(text.replace(old, new))
    return f"//planted/{number}:{source.name}"


def build(labels):
    """Builds all of them. Returns which ones succeeded, and what the failed steps of each one said."""
    with tempfile.NamedTemporaryFile() as events:
        subprocess.run(["bazel", "build", "--keep_going", "--noshow_progress", "--ui_event_filters=-info,-stderr,-error", MEMORY,
                        f"--build_event_json_file={events.name}", *labels], cwd=copy, stderr=subprocess.DEVNULL)
        succeeded, said, is_whole = set(), defaultdict(str), False
        for line in events:
            try:
                event = json.loads(line)
            except json.JSONDecodeError:
                break
            is_whole = event.get("lastMessage", False)
            if done := event["id"].get("targetCompleted"):
                if event.get("completed", {}).get("success"):
                    succeeded.add(done["label"])
            elif done := event["id"].get("actionCompleted"):
                for stream in "stdout", "stderr":
                    if uri := event["action"].get(stream, {}).get("uri"):
                        said[done["label"]] += Path(unquote(urlparse(uri).path)).read_text(errors="replace")
    if not is_whole:
        raise SystemExit("Bazel broke off before it had said how each build ended. Is the disk full?")
    return succeeded, said


def judge(case, succeeded, said):
    """Returns None if the build ended as it should, and otherwise what went wrong."""
    if case.refused is None:
        return None if succeeded else f"a harmless edit was refused:\n{said}"
    if succeeded:
        return "THE BUG WAS PROVEN"
    return None if case.refused in said else f"refused, but not for `{case.refused}`:\n{said}"


def main():
    if Path(__file__).resolve().parents[2] != copy:
        raise SystemExit("run this with docker/run.sh prove")
    wanted = [word for word in sys.argv[1:] if not word.startswith("--")]
    cases = [case for case in CASES if (not wanted or case.target in wanted) and ("--new" not in sys.argv or case.refused == "?")]
    start, failures, waiting = time.monotonic(), 0, list(enumerate(cases))
    while waiting:
        shutil.rmtree(planted, ignore_errors=True)
        free, now = shutil.disk_usage(copy).free * 0.8, []
        while waiting and (not now or room(waiting[0][1]) < free):
            free -= room(waiting[0][1])
            now.append(waiting.pop(0))
        try:
            labels = [plant(number, case) for number, case in now]
            succeeded, said = build(labels)
        finally:
            shutil.rmtree(planted, ignore_errors=True)
            shutil.rmtree(copy / "bazel-bin/planted", ignore_errors=True)
        for (_, case), label in zip(now, labels):
            problem = judge(case, label in succeeded, said[label])
            print(f"{'FAILED' if problem else 'refused' if case.refused else 'still proves'}: {case.target}, {case.title}")
            if problem:
                failures += 1
                print(problem)
            elif "--show" in sys.argv:
                print(said[label])
        sys.stdout.flush()
    print(f"{len(cases)} edits tried, {failures} ended wrongly ({time.monotonic() - start:.0f} s)")
    sys.exit(failures > 0 or not cases)


if __name__ == "__main__":
    main()
