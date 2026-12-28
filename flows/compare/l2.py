"""Measure the optional shared RAM read cache against matched AXI delays."""
import csv
import hashlib
import os
import subprocess
from concurrent.futures import ThreadPoolExecutor
from statistics import geometric_mean

from run import BUCKETS, ROOT, OUT

CONFIGS = {0: 0, 16: 10, 32: 11, 64: 12}
LATENCIES = (1, 12)


def measure(job):
    row, latency, kib = job
    name = row["test"]
    image = OUT / "images" / (name + ".bin")
    if hashlib.sha256(image.read_bytes()).hexdigest() != row["sha256"]:
        raise ValueError(f"Changed image for {name}")
    exe = OUT / f"l2_{kib}" / "Vexn_axi4_top"
    text = subprocess.check_output([exe, image, str(latency)], text=True, timeout=600)
    counts = {k: int(v, 16 if k == "crc" else 10) for line in text.splitlines()
              if line.startswith(("issued=", "status="))
              for k, v in (item.split("=") for item in line.split())}
    if (counts["status"] or counts["crc"] != int(row["crc"], 16)
            or counts["retired"] != int(row["retired"])
            or counts["issued"] + counts["dual"] + 4 != counts["retired"]
            or sum(counts[k] for k in BUCKETS) != counts["cycles"]):
        raise ValueError(f"Verification failed {job}")
    if not kib and latency == 1 and counts["cycles"] != int(row["ex_cycles"]):
        raise ValueError("Stale baseline. Rerun make compare.")
    return dict(test=name, first_beat=latency, l2_kib=kib, cycles=counts["cycles"],
                total_axi_reads=counts["reads"], mem_wait=counts["mem_wait"],
                id_empty=counts["id_empty"])


if __name__ == "__main__":
    with (OUT / "results.csv").open() as f:
        cases = list(csv.DictReader(f))
    if len(cases) != 20 or cases[0]["test"] != "coremark":
        raise ValueError("Run make compare first")
    for kib, bits in CONFIGS.items():
        subprocess.run([os.getenv("VERILATOR", "verilator"), "--cc", "--exe", "--build",
                        "-j", "5", "-DSYNTHESIS", ROOT / "flows/compare/sim.cpp",
                        "--top-module", "exn_axi4_top", "--Mdir", OUT / f"l2_{kib}",
                        "-GICACHE_INDEX_BITS=7", "-GDCACHE_INDEX_BITS=7",
                        "-GICACHE_BURST_ENABLE=1", f"-GL2_INDEX_BITS={bits}",
                        "-f", "rtl/filelist.f", "flows/compare/profile.sv"], cwd=ROOT, check=True)
    jobs = [(r, delay, k) for delay in LATENCIES for r in cases for k in CONFIGS]
    with ThreadPoolExecutor(max_workers=int(os.getenv("JOBS", "5"))) as pool:
        rows = list(pool.map(measure, jobs))
    with (OUT / "l2.csv").open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=rows[0], lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    cycles = {(r["test"], r["first_beat"], r["l2_kib"]): r["cycles"] for r in rows}
    for delay in LATENCIES:
        for k in CONFIGS:
            gains = [cycles[r["test"], delay, 0] / cycles[r["test"], delay, k] for r in cases]
            print(delay, k, "CoreMark", gains[0], "Embench", geometric_mean(gains[1:]),
                  "wins", sum(x > 1 for x in gains))
