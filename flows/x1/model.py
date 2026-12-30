"""Run model points from the same P4 trace, with a bounded number of workers."""
from concurrent.futures import ThreadPoolExecutor
import csv
import os
from pathlib import Path
import subprocess

out = Path("build/x1")
with open("flows/rv64/perf/results.csv") as f:
    names = [row["test"] for row in csv.DictReader(f)]


def sweep(name):
    return subprocess.check_output(
        [out / "model", out / "ref" / (name + ".trace"), name], text=True)


with ThreadPoolExecutor(int(os.getenv("JOBS", "4"))) as pool:
    rows = list(pool.map(sweep, names))
(out / "model.csv").write_text(
    "test,model,cycles,instructions,ipc,wrong,imisses,dmisses\n" + "".join(rows))
