"""Measure LP64 on one image per workload. Match RV32 only against ILP32 references."""
from concurrent.futures import ThreadPoolExecutor
from functools import partial
import csv
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[3]
build = root / "build/ipc"
latency = int(os.getenv("RV64_READ_LATENCY", "1"))
if not 1 <= latency <= 64:
    raise ValueError("RV64_READ_LATENCY must be between 1 and 64 cycles")
out = build if latency == 1 else build / f"read-{latency}"
refs = list(csv.DictReader((root / "flows/compare/hybrid.csv").open()))
if len(refs) != 20:
    raise ValueError("Expected 20 RV32 references")


def sample(core, ref):
    name = ref["test"]
    rv32 = core == "rv32"
    # Keep the compiler experiment separate from the same-image comparison.
    images = {"rv32": "images", "bitmanip": "images-rv64-b"}.get(core, "images-rv64")
    image = root / "build/compare" / images / (name + ".bin")
    digest = hashlib.sha256(image.read_bytes()).hexdigest()
    exe = build / ("new" if core == "bitmanip" else core) / ("Vexn_axi4_top" if rv32 else "Vcv")
    with tempfile.TemporaryDirectory(dir=out) as work:
        (Path(work) / "trace_hart_0.dasm").symlink_to(os.devnull)
        proc = subprocess.run([exe, image, str(latency)], cwd=work, capture_output=True, text=True, timeout=900)
    log = out / core / f"{name}.log"
    log.write_text(proc.stdout + proc.stderr)
    if proc.returncode:
        print(name, proc.returncode, log, flush=True)
        raise RuntimeError(name)
    fields = {}
    for line in proc.stdout.splitlines():
        if line.startswith(("status=", "pairs=", "fast_loads=")):
            fields.update(pair.split("=") for pair in line.split())
    if int(fields["status"]) or int(fields["crc"], 16) != int(ref["crc"], 16):
        raise ValueError(f"Bad result {log}")
    if rv32 and (digest != ref["sha256"] or (latency == 1 and fields["cycles"] != ref["ex_cycles"])
                 or fields["retired"] != ref["retired"]):
        raise ValueError(f"RV32 baseline mismatch {log}")
    print(core, name, fields["cycles"], fields["retired"], flush=True)
    return dict(test=name, sha256=digest, **fields)


for core in sys.argv[1:]:
    (out / core).mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(int(os.getenv("JOBS", "5"))) as pool:
        rows = list(pool.map(partial(sample, core), refs))
    with (out / f"{core}.csv").open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0]), lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
