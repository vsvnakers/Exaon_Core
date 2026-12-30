"""Time short dependency chains, with a P4 commit trace for each image."""
import csv
import hashlib
import os
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[2]
fd = sys.argv[1:] == ["--extensions"]
suite = "extensions" if fd else "chains"
out = root / "build/x1" / suite
out.mkdir(exist_ok=True, parents=True)
prefix = os.environ.get("RV_PREFIX") or str(root / "build/compare/xpack-riscv-none-elf-gcc-15.2.0-1/bin/riscv-none-elf-")
if fd:
    variants = ["ref-fd", "wide-fd"]
    cases = ("amoadd.d", "lr-sc.d", "fmadd.s", "fmadd.d", "fmadd.d-8acc", "dot.d-l1")
    isa = ["-march=rv64gc", "-mabi=lp64d"]
else:
    variants = ["ref", *(sys.argv[1:] or ["p10", "p11", "wide"])]
    cases = ("alu", "move", "load-hit", "load-cold", "mul-div")
    isa = ["-march=rv64imc", "-mabi=lp64"]
rows = []
for index, name in enumerate(cases):
    elf, image, trace = (out / f"{name}.{suffix}" for suffix in ("elf", "bin", "trace"))
    subprocess.run([prefix+"gcc", *isa, "-mcmodel=medany",
                    "-msmall-data-limit=0", "-O2", "-nostdlib", "-ffreestanding",
                    "-Wl,--no-relax", "-T", "tb/programs/link.ld", f"-DCASE={index}",
                    "flows/compare/start.S", "flows/compare/port.c", f"flows/x1/{suite}.S",
                    "-o", elf], cwd=root, check=True)
    subprocess.run([prefix+"objcopy", "-O", "binary", elf, image], check=True)
    row = dict(test=name)
    if fd:
        row["sha256"] = hashlib.sha256(image.read_bytes()).hexdigest()
    for v in variants:
        opt = "+record=" if v == variants[0] else "+check="
        log = subprocess.check_output([out.parent / v / "obj/Vcv", image, "1", opt + str(trace)],
                                      text=True, timeout=60)
        fields = dict(k.split("=") for line in log.splitlines()
                      if line.startswith(("status=", "ooo=")) for k in line.split())
        if v == variants[0]:
            row["retired"] = fields["retired"]
        if int(fields["status"]) or fields["retired"] != row["retired"]:
            raise ValueError(f"{v} {name} {log}")
        row[v] = fields["cycles"]
    print(row, flush=True)
    rows.append(row)
with (out / "results.csv").open("w", newline="") as f:
    writer = csv.DictWriter(f, rows[0].keys(), lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
