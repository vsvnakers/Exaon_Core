"""Replay P4 cache scans on X1, checking signatures and retirement traces."""
import csv
import hashlib
from pathlib import Path
import subprocess

out = Path("build/x1")
traces = out / "scans"
traces.mkdir(parents=True, exist_ok=True)
rows = []
with open("flows/rv64/perf/working-set.csv") as f:
    tests = [row for row in csv.DictReader(f) if row["variant"] == "new"]
for test in tests:
    name = test["kib"] + "-" + test["step"]
    image = Path("build/ipc/working-set") / (name + ".bin")
    if hashlib.sha256(image.read_bytes()).hexdigest() != test["sha256"]:
        raise ValueError(f"changed scan {image}")
    row = {k: test[k] for k in ("kib", "step", "latency", "retired")}
    trace = traces / (name + ".trace")
    for variant in ("ref", "wide", "outer"):
        option = "+record=" if variant == "ref" else "+check="
        log = subprocess.check_output(
            [out / variant / "obj/Vcv", image, test["latency"], option + str(trace)],
            text=True, timeout=180)
        data = dict(kv.split("=") for line in log.splitlines()
                    if line.startswith(("status=", "ooo=")) for kv in line.split())
        if (int(data["status"]) or data["retired"] != test["retired"] or
                (variant == "ref" and data["cycles"] != test["cycles"])):
            raise ValueError(log)
        row[variant] = data["cycles"]
        row[variant + "_reads"] = data["reads"]
    print(row, flush=True)
    rows.append(row)
with (out / "p13-scans.csv").open("w", newline="") as f:
    w = csv.DictWriter(f, rows[0].keys(), lineterminator="\n")
    w.writeheader()
    w.writerows(rows)
