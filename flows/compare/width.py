"""Compare the same images against the previous scalar and a width-one control."""
import csv
import hashlib
import statistics
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from run import OUT

HERE = Path(__file__).resolve().parent


def table(path):
    with path.open() as stream:
        return {r["test"]: r for r in csv.DictReader(stream)}


def measure(name):
    d, ref = current[name], scalar[name]
    image = OUT / "images" / (name + ".bin")
    if (hashlib.sha256(image.read_bytes()).hexdigest() != d["sha256"] or
            any(d[key] != ref[key] for key in ("sha256", "retired", "crc", "cv_cycles"))):
        raise ValueError(f"Changed image or reference for {name}")
    log = subprocess.check_output([OUT / "narrow/Vexn_axi4_top", image], text=True, timeout=600)
    (OUT / "runs" / (name + ".narrow")).write_text(log)
    counts = dict(pair.split("=") for line in log.splitlines()
                  if line.startswith(("issued=", "status=")) for pair in line.split())
    if (counts["status"] != "0" or counts["dual"] != "0" or counts["retired"] != d["retired"]
            or int(counts["crc"], 16) != int(d["crc"], 16)):
        raise ValueError(f"Invalid width-one result for {name}")
    old, narrow, dual, cv = map(int, (ref["ex_cycles"], counts["cycles"], d["ex_cycles"], d["cv_cycles"]))
    return dict(d, scalar_cycles=old, width_one_cycles=narrow,
                frontend_pipeline_gain=round(old/narrow, 6), slot_gain=round(narrow/dual, 6),
                overall_gain=round(old/dual, 6), gain_vs_cv=round(cv/dual, 6))


if __name__ == "__main__":
    scalar = table(HERE / "single_issue.csv")
    current = table(OUT / "results.csv")
    if current.keys() != scalar.keys() or len(current) != 20:
        raise ValueError("Expected 20 matching workloads")
    with ThreadPoolExecutor(max_workers=5) as pool:
        rows = list(pool.map(measure, current))
    with (OUT / "dual_issue.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]), lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    for key in ("frontend_pipeline_gain", "slot_gain", "overall_gain", "gain_vs_cv"):
        print(key, "CoreMark", next(r[key] for r in rows if r["test"] == "coremark"),
              "Embench", statistics.geometric_mean(r[key] for r in rows if r["test"] != "coremark"))
