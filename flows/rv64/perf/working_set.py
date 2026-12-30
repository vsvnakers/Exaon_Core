"""Measure cache capacity and prefetch separately from the 20 LP64 images."""
import csv
import hashlib
import os
from pathlib import Path
import struct
import subprocess

root = Path(__file__).resolve().parents[3]
out = root / "build/ipc/working-set"
out.mkdir(exist_ok=True, parents=True)
xpack = root / "build/compare/xpack-riscv-none-elf-gcc-15.2.0-1/bin"
prefix = os.getenv("RV_PREFIX") or (str(xpack / "riscv-none-elf-") if xpack.is_dir() else "riscv-none-elf-")
rows = []
for kib in (8, 128, 512):
    lines = kib * 16
    for step in (1, 997):
        elf, image = out / "scan.elf", out / f"{kib}-{step}.bin"
        subprocess.run([prefix + "gcc", "-march=rv64imc", "-mabi=lp64", "-mcmodel=medany",
                        "-msmall-data-limit=0", "-O2", "-nostdlib", "-ffreestanding",
                        "-Wl,--no-relax", "-T", "tb/programs/link.ld", f"-DLINES={lines}",
                        f"-DSTEP={step}", "flows/compare/start.S", "flows/compare/port.c",
                        "flows/rv64/perf/working_set.c", "-o", elf], cwd=root, check=True)
        subprocess.run([prefix + "objcopy", "-O", "binary", elf, image], check=True)
        with image.open("r+b") as stream:
            stream.seek(0x100000)
            for i in range(lines):
                stream.write(struct.pack("<Q56x", i + 1))
        digest = hashlib.sha256(image.read_bytes()).hexdigest()
        retired = None
        for latency in (1, 12):
            for core in ("new", "nostream", "cluster"):
                log = subprocess.check_output([root / "build/ipc" / core / "Vcv", image, str(latency)],
                                              text=True, timeout=120)
                data = dict(x.split("=") for line in log.splitlines()
                            if line.startswith(("status=", "fast_loads=")) for x in line.split())
                if retired is None:
                    retired = data["retired"]
                if retired != data["retired"] or int(data["status"]):
                    raise ValueError(log)
                rows.append(dict(kib=kib, step=step, latency=latency, variant=core,
                                 cycles=data["cycles"], line_reads=data["lines"],
                                 retired=retired, sha256=digest))
                print(kib, step, latency, core, data["cycles"], data["lines"], flush=True)
with (out / "results.csv").open("w", newline="") as stream:
    writer = csv.DictWriter(stream, fieldnames=list(rows[0]), lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
