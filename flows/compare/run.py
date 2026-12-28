"""Run paired images and reject invalid or non-comparable samples."""
import csv
import hashlib
import math
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "build/compare"
CORES = {"ex": "ex/Vexn_axi4_top", "cv": "cv/Vcv"}
BUCKETS = "issued redirects mem_wait mul_wait div_wait raw_wait control_wait id_empty".split()


def run(name):
    image = OUT / "images" / (name + ".bin")
    row = {"test": name, "sha256": hashlib.sha256(image.read_bytes()).hexdigest()}
    for core, exe in CORES.items():
        # Upstream Verilator tracer always opens the same file. Isolate jobs
        # and discard disassembly to avoid multi-GB traces during a sweep.
        with tempfile.TemporaryDirectory(dir=OUT) as work:
            (Path(work) / "trace_hart_0.dasm").symlink_to(os.devnull)
            proc = subprocess.run([OUT / exe, image], cwd=work, text=True,
                                  capture_output=True, timeout=600)
        log = OUT / "runs" / (name + "." + core)
        log.write_text(proc.stdout + proc.stderr)
        if proc.returncode:
            raise RuntimeError(f"Failed {name} on {core}, see {log}")
        counts = {}
        for line in proc.stdout.splitlines():
            if line.startswith(("issued=", "status=")):
                for item in line.split():
                    key, value = item.split("=")
                    counts[key] = int(value, 16 if key == "crc" else 10)
        if counts["status"] or min(counts["cycles"], counts["retired"]) <= 0:
            raise ValueError(log)
        if core == "ex":
            if sum(counts[k] for k in BUCKETS) != counts["cycles"]:
                raise ValueError(f"Bad timing boundaries in {log}")
            # The instret interval brackets four more instructions than the issue window.
            if counts["issued"] + counts["dual"] + 4 != counts["retired"]:
                raise ValueError(f"Bad issue count in {log}")
            row.update({k: v for k, v in counts.items() if k not in
                        ("status", "cycles", "retired", "crc", "boot", "reads", "writes")})
            row.update(retired=counts["retired"], crc=hex(counts["crc"]))
        elif counts["retired"] != row["retired"] or hex(counts["crc"]) != row["crc"]:
            raise ValueError(f"Instruction count or CRC mismatch in {log}")
        row[core + "_cycles"] = counts["cycles"]
        row[core + "_ipc"] = round(counts["retired"] / counts["cycles"], 6)
    ratio = row["ex_cycles"] / row["cv_cycles"]
    row["ex_over_cv"] = round(ratio, 6)
    print(f"{name:18} {row['ex_cycles']:9} {row['cv_cycles']:9} {ratio:.4f}", flush=True)
    return row


if __name__ == "__main__":
    (OUT / "runs").mkdir(exist_ok=True)
    tests = sorted(d.name for d in (ROOT / "third_party/embench-iot/src").iterdir() if d.is_dir())
    if len(tests) != 19:
        raise ValueError("Unexpected Embench version")
    with ThreadPoolExecutor(max_workers=int(os.getenv("JOBS", "6"))) as pool:
        rows = list(pool.map(run, ["coremark"] + tests))
    mean = math.exp(sum(math.log(r["ex_cycles"] / r["cv_cycles"]) for r in rows[1:]) / len(tests))
    print(f"Embench geometric mean Exaon cycles / CVA6 cycles = {mean:.6f}")
    with (OUT / "results.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]), lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
