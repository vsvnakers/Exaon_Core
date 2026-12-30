"""Verify committed traces, common binaries and timing windows against P4."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
import hashlib
import os
from pathlib import Path
from statistics import geometric_mean
import subprocess

root = Path(__file__).resolve().parents[2]
out = root / "build/x1"
parser = argparse.ArgumentParser()
parser.add_argument("variant", help="ref, four, wide or another simulator directory")
parser.add_argument("names", nargs="*")
parser.add_argument("--latency", type=int, default=1, choices=[1, 12])
parser.add_argument("--uart", action="store_true", help="common XS UART test image")
args = parser.parse_args()
if args.uart and args.latency != 1:
    parser.error("UART images use single-cycle reads")
with (root / "flows/rv64/perf" / ("results.csv" if args.latency == 1 else "read-12.csv")).open() as f:
    baseline = {row["test"]: row for row in csv.DictReader(f)}
jobs = int(os.environ.get("JOBS", 5))
folder = out / args.variant
exe = folder / "obj/Vcv"
if args.uart:
    folder = folder / "uart"
if args.latency > 1:
    folder = folder / "read-12"
folder.mkdir(exist_ok=True, parents=True)


def run(name):
    ref = baseline[name]
    profile = "images-rv64-xs" if args.uart else "images-rv64"
    image = root / "build/compare" / profile / (name + ".bin")
    if args.uart and args.variant != "ref":
        with (out / "ref/uart/results.csv").open() as f:
            ref = next(row for row in csv.DictReader(f) if row["test"] == name)
            ref["new"] = ref["cycles"]
    digest = hashlib.sha256(image.read_bytes()).hexdigest()
    if not (args.uart and args.variant == "ref") and digest != ref["sha256"]:
        raise ValueError(f"{name}: LP64 payload changed")
    trace = out / "ref" / ("uart" if args.uart else "") / (name + ".trace")
    cmd = [exe, image, str(args.latency)]
    if args.variant == "ref":
        cmd += ["+record=" + str(trace)]
    else:
        if not trace.is_file():
            raise ValueError(f"missing {trace}")
        cmd += ["+check=" + str(trace)]
    log = folder / (name + ".log")
    with log.open("w") as f:
        proc = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, timeout=1800)
    if proc.returncode:
        raise ValueError(f"{name}: {log}\n" + log.read_text()[-500:])
    metrics = dict(kv.split("=", 1) for line in log.read_text().splitlines()
                   if line.startswith(("status=", "ooo=")) for kv in line.split())
    new_profile = args.uart and args.variant == "ref"
    if (int(metrics["status"]) or metrics["crc"] != ref["crc"] or
            (not new_profile and metrics["retired"] != ref["retired"])):
        raise ValueError(f"bad signature {log}")
    cycles = int(metrics['cycles'])
    if args.variant == "ref" and not args.uart and cycles != int(ref["new"]):
        raise ValueError(f"P4 cycle drift {log}")
    if args.variant != "ref" and "ooo" not in metrics:
        raise ValueError(f"missing hardware counters {log}")
    if args.variant == "ref" and args.uart:
        ref["new"] = str(cycles)
    print(name, cycles, round(int(ref['retired']) / cycles, 4), flush=True)
    return dict(test=name, sha256=digest, p4=ref["new"], **metrics)


with ThreadPoolExecutor(jobs) as pool:
    results = list(pool.map(run, args.names or baseline.keys()))
if not args.names:
    if args.variant == "wide-fd" and not args.uart and args.latency == 1:
        with (root / "flows/x1/p13-results.csv").open() as f:
            p13 = {row["test"]: row for row in csv.DictReader(f)}
        if len(results) != len(p13):
            raise ValueError("Incomplete P13 comparison")
        for row in results:
            old = p13[row["test"]]
            for key in ("sha256", "retired", "crc", "checked", "cycles"):
                if row[key] != old["wide" if key == "cycles" else key]:
                    raise ValueError(f"{row['test']}: P13 {key} changed")
        print(f"{len(results)} integer workloads match the P13 eight-wide baseline")
    with (folder / "results.csv").open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(results[0]), lineterminator="\n")
        w.writeheader()
        w.writerows(results)
    for group in (results[:1], results[1:]):
        ipc = geometric_mean(int(r["retired"]) / int(r["cycles"]) for r in group)
        speedup = geometric_mean(int(r["p4"]) / int(r["cycles"]) for r in group)
        print(len(group), "tests, IPC", round(ipc, 5), "speed vs P4", round(speedup, 5))
