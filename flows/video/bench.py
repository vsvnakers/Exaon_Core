"""Measure the same Linux PID 1 on two cache sizes and two render paths."""
import csv
import hashlib
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess

root = Path(__file__).resolve().parents[2]
out = root / "build/video"
out.mkdir(parents=True, exist_ok=True)
linux = root / "build/os"
warm, count = 8, 128
hz = 10_000_000  # 1 MHz DTS timebase, MTIME_DIV=10


def run(case):
    size, renderer, paced = case
    prefix = out / f"{size}-{renderer}-{'paced' if paced else 'free'}"
    raw = prefix.with_suffix(".raw")
    log = prefix.with_suffix(".log")
    sim = linux / ("soc" if size == 8 else "soc4") / "Vexn_linux_soc_tb"
    cmd = [sim, "--bios", root / "build/sw/rustsbi-exaon.bin",
           "--kernel", linux / "Image", "--dtb", linux / "exaon.dtb",
           "--quiet", "--capture", raw, "--max-cycles", "250000000"]
    if renderer == "cpu":
        cmd.append("--software")
    cmd += ["--paced", "--expect", "PACE DONE"] if paced else ["--frames", str(warm + count)]
    with log.open("wb") as f:
        subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, check=True, timeout=1200)
    text = log.read_text(errors="replace")
    samples = [list(map(int, r.split())) for r in re.findall(r'\[raster\] ([0-9 ]+)', text)]
    if [s[0] for s in samples] != list(range(1, warm+count+1)) or raw.stat().st_size != 10240*(warm+count):
        raise ValueError(f"Missing frames in {log}")
    _, cycles, retired, commands, busy = [x-y for x, y in zip(samples[-1], samples[warm-1])]
    if bool(commands) != (renderer == "gpu") or bool(busy) != bool(commands):
        raise ValueError(f"Unexpected command count in {log}")
    cpu_us = wall_us = usage = ""
    if paced:
        cpu_us, wall_us = [int(re.search(k+r"_US (\d+)", text)[1]) for k in ("CPU", "WALL")]
        if not 0 < cpu_us <= wall_us:
            raise ValueError(f"Invalid CPU time in {log}")
        usage = round(100*cpu_us/wall_us, 3)
    # Compare the complete raster, including warmup and clipped sprites.
    digest = hashlib.sha256(raw.read_bytes()).hexdigest()
    fps = count * (1_000_000 / wall_us if paced else hz / cycles)
    row = dict(l1_kib=size, renderer=renderer, paced=int(paced), frames=count,
               cycles=cycles, retired=retired, commands=commands, busy=busy,
               fps=round(fps, 3), cpu_us=cpu_us, wall_us=wall_us, cpu_pct=usage,
               sha256=digest)
    print(row, flush=True)
    return row


cases = [(n, r, p) for p in (False, True) for n in (4, 8) for r in ("cpu", "gpu")]
with ThreadPoolExecutor(int(os.getenv("JOBS", 4))) as pool:
    rows = list(pool.map(run, cases))
if len({r["sha256"] for r in rows}) != 1:
    raise ValueError("Frame mismatch between software and hardware or pacing modes")
with (out/"results.csv").open("w", newline="") as f:
    writer = csv.DictWriter(f, fieldnames=rows[0], lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
