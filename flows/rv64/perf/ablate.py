"""Isolate changes to one selection signal at a time in disposable RTL copies."""
import csv
import os
from pathlib import Path
import shutil
from statistics import geometric_mean
import subprocess
import tempfile

perf = Path(__file__).resolve().parent
root = perf.parents[2]
out = root / "build/ipc"
controls = {
    "base": ("exn_pipe64.v", "load_guess=a+", "load_guess=xa+"),
    "bimodal": ("exn_btb64.v", "assign hit[i]=live[rd]", "assign hit[i]=1'b0 && live[rd]"),
    "noras": ("exn_btb64.v", "returns[r] && ras_valid", "1'b0 && returns[r] && ras_valid"),
}


def read(name):
    with (out / f"{name}.csv").open() as f:
        rows = {r["test"]: r for r in csv.DictReader(f)}
    if len(rows) != 20:
        raise ValueError(f"Missing samples for {name}")
    return rows


if int(os.getenv("RV64_READ_LATENCY", "1")) != 1:
    raise ValueError("Use the default RAM latency for the ablation")
current = read("new")
for variant, (name, original, modified) in controls.items():
    with tempfile.TemporaryDirectory(dir=out) as work:
        rtl = Path(work) / "rtl"
        shutil.copytree(root / "rtl", rtl)
        path = rtl / "rv64" / name
        source = path.read_text()
        if source.count(original) != 1:
            raise ValueError(f"Review {name} before repeating {variant}")
        path.write_text(source.replace(original, modified))
        subprocess.run(["bash", perf / "build.sh", variant], check=True,
                       env=dict(os.environ, SOURCE_ROOT=work))
    subprocess.run(["python3", perf / "run.py", variant], check=True)
    ratios = {}
    for test, row in read(variant).items():
        ref = current[test]
        if any(row[k] != ref[k] for k in ("sha256", "crc", "retired", "status")):
            raise ValueError(f"Bad result for {variant} {test}")
        ratios[test] = int(row["cycles"]) / int(ref["cycles"])
    coremark = ratios.pop("coremark")
    print(f"new/{variant} CoreMark={coremark:.5f} Embench={geometric_mean(ratios.values()):.5f}", flush=True)
