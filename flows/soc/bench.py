"""Matched images and first-beat latency. No random pauses in measured runs."""
import csv
import hashlib
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from report import report
import subprocess

root = Path(__file__).resolve().parents[2]
out = root / "build/soc"
with (root / "flows/compare/pipeline.csv").open() as f:
    cases = list(csv.DictReader(f))
with (root / "flows/compare/hybrid.csv").open() as f:
    current = {c["test"]: c for c in csv.DictReader(f)}
for c in cases:
    if any(c[k] != current[c["test"]][k] for k in ("sha256", "retired", "crc")):
        raise ValueError(f"Hybrid reference differs from pipeline.csv for {c['test']}")
if len(cases) != 20 or len({c["test"] for c in cases}) != 20 or cases[0]["test"] != "coremark":
    raise ValueError("expected 20 reference images")

profiles = [("p0", 0, 1), ("p0", 0, 12), ("p0", 1, 12),
            ("p1", 0, 12), ("p1", 1, 12), ("wide", 0, 12), ("wide", 1, 12),
            ("l2", 1, 12), ("caches", 1, 12), ("large", 1, 12),
            ("p0", 3, 12), ("p1", 3, 12), ("p0", 4, 12), ("p1", 4, 12),
            ("p0", 1, 1), ("p1", 0, 1), ("p1", 1, 1)]
profiles.extend((v, mode, 12) for v in ("boot0", "boot1", "boot8") for mode in (5, 6, 7, 8))


profiles.extend((v, mode, 12) for v in ("l3_256x2", "l3_512x2") for mode in (0, 1))


def run(job):
    c, (v, busy, delay) = job
    image = root / "build/compare/images" / (c["test"] + ".bin")
    if hashlib.sha256(image.read_bytes()).hexdigest() != c["sha256"]:
        raise ValueError(f"{image} differs from pipeline.csv")
    command = [out / v / "Vexn_soc_tb", image, str(busy), str(delay)]
    if v.startswith("boot"):
        command.append(out / "boot.bin")
    result = subprocess.check_output(command, timeout=600, text=True)
    vals = dict(x.split("=") for x in result.strip().split())
    if (vals["status"] != "0" or vals["retired"] != c["retired"]
            or int(vals["crc"], 16) != int(c["crc"], 16)):
        raise ValueError((job, vals))
    if (v, busy, delay) == ("p0", 0, 1) and vals["cycles"] != current[c["test"]]["ex_cycles"]:
        raise ValueError(f"Unexpected bypass cost for {image}: {vals}")
    print(c["test"], v, busy, delay, vals["cycles"], flush=True)
    return dict(test=c["test"], profile=v, busy=busy, delay=delay, **vals)


with ThreadPoolExecutor(int(os.getenv("JOBS", "5"))) as pool:
    rows = list(pool.map(run, [(c, p) for p in profiles for c in cases]))
with (out / "soc.csv").open("w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=rows[0], lineterminator="\n")
    w.writeheader()
    w.writerows(rows)
report(rows)
