#!/usr/bin/env python3
"""proven_mir.py FOLDER TARGET..., inside the container. Writes FOLDER/NAME.mir, the MIR that the verdict of the proved
program NAME is about.

It runs the verdict step of the proved build again, with the same arguments and `--mir`. With that option, Rattle's
own compiler checks the whole program's proof and then writes the MIR that it verified, in place of an executable.
"""
import json
import os
import subprocess
import sys

folder, targets = os.path.abspath(sys.argv[1]), sys.argv[2:]


def bazel(*words):
    quiet = ["--noshow_progress", "--ui_event_filters=-info", "--show_result=0"]
    return subprocess.run(["bazel", words[0], *quiet, *words[1:]], cwd="/src", check=True, stdout=subprocess.PIPE).stdout


bazel("build", *targets)
query = json.loads(bazel("aquery", f'mnemonic("RattleVerdict", set({" ".join(targets)}))', "--output=jsonproto"))
if len(query["actions"]) != len(targets):
    sys.exit(f"{len(targets)} programs, but {len(query['actions'])} verdicts")
root = bazel("info", "execution_root").decode().strip()
running = []
for action in query["actions"]:
    arguments = action["arguments"]
    name = arguments[arguments.index("--crate-name") + 1]
    arguments[arguments.index("--output") + 1] = f"{folder}/{name}.mir"
    at = arguments.index("verdict") + 1
    environment = os.environ | {it["key"]: it["value"] for it in action.get("environmentVariables", [])}
    running.append(subprocess.Popen(arguments[:at] + ["--mir"] + arguments[at:], cwd=root, env=environment))
sys.exit(any([process.wait() for process in running]))
