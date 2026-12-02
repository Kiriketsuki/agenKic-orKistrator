"""Run both motion profiles in isolated Godot projects, then summarize the logs."""
import argparse
import collections
import os
import re
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument("godot", type=Path)
parser.add_argument("output", type=Path)
args = parser.parse_args()
args.output.mkdir(parents=True, exist_ok=True)
samples = collections.defaultdict(list)
frames = collections.defaultdict(list)
with tempfile.TemporaryDirectory(prefix="orki-motion-") as work:
    project = Path(work) / "godot"
    shutil.copytree(Path(__file__).resolve().parents[1], project,
                    ignore=shutil.ignore_patterns(".godot", "override.cfg"))
    (project / "override.cfg").write_text("[threading]\nworker_pool/max_threads=2\n")
    env = dict(os.environ, APPDATA=str(Path(work) / "profile"),
               XDG_DATA_HOME=str(Path(work) / "data"))
    command = [str(args.godot.resolve()), "--headless", "--path", str(project)]
    tokens = project / "scripts/autoload/ui_motion.gd"
    original = tokens.read_text(encoding="utf8")
    subprocess.run(command + ["--import"], env=env, check=True)
    for profile in ["short", "long"]:
        candidate = original
        if profile == "long":
            for name, seconds in dict(TAP="0.10", FEEDBACK="0.16", REVEAL="0.22", TRAVEL="0.36").items():
                candidate = re.sub(rf"const {name} := [\d.]+", f"const {name} := {seconds}", candidate)
        tokens.write_text(candidate, encoding="utf8")
        for scene in ["motion", "pointer_motion"]:
            log = args.output / f"{profile}-{scene}.log"
            with log.open("w", encoding="utf8") as out:
                subprocess.run(command + ["--max-fps", "120", f"res://benchmarks/{scene}.tscn"],
                               env=env, stdout=out, stderr=subprocess.STDOUT, check=True, timeout=300)
            pending = []
            for line in log.read_text(encoding="utf8").splitlines():
                if "SCRIPT ERROR" in line or line.startswith("ERROR:"):
                    raise RuntimeError(f"{log}: {line}")
                row = line.split(",")
                if row[0] == "FRAME":
                    pending.append(tuple(map(int, row[-2:])))
                if row[0] == "RESULT":
                    key = (row[2], row[1], profile)
                    samples[key].append(tuple(map(int, row[-2:])))
                    frames[key].extend(pending)
                    pending = []

def timing(values):
    valid = [v / 1000 for v in values if v >= 0]
    if not valid:
        return "static"
    return f"{statistics.median(valid):.2f} [{min(valid):.2f}–{max(valid):.2f}]"

with (args.output / "measurements.md").open("w", encoding="utf8") as out:
    print("| Interaction | Reduced | Profile | First change ms, median [range] | Settle ms, median [range] | Process µs, median [p95] | Physics µs, median [p95] |", file=out)
    print("|---|---|---|---:|---:|---:|---:|", file=out)
    for key in sorted(samples):
        trials = samples[key]
        assert len(trials) == 10, key
        first, last = zip(*trials)
        costs = []
        for values in zip(*frames[key]):
            p95 = statistics.quantiles(values, n=100, method="inclusive")[94]
            costs.append(f"{statistics.median(values):.0f} [{p95:.0f}]")
        print("|", " | ".join([*key, timing(first), timing(last), *costs]), "|", file=out)
