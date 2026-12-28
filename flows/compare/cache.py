"""After make compare, isolate L1 capacity effects using the same binaries."""
import csv
import hashlib
import os
import subprocess
from concurrent.futures import ThreadPoolExecutor
from statistics import geometric_mean

from run import ROOT, OUT, BUCKETS


def measure(row):
    name = row["test"]
    image = OUT / "images" / (name + ".bin")
    if hashlib.sha256(image.read_bytes()).hexdigest() != row["sha256"]:
        raise ValueError(f"Changed image for {name}")
    result = dict(test=name, sha256=row["sha256"])
    for tag in ("i4d4", "i8d4", "i4d8"):
        text = subprocess.check_output([OUT / tag / "Vexn_axi4_top", image],
                                       text=True, timeout=600)
        values = {k: int(v, 16 if k == "crc" else 10) for line in text.splitlines()
                  if line.startswith(("issued=", "status="))
                  for k, v in (item.split("=") for item in line.split())}
        if (values["status"] or values["crc"] != int(row["crc"], 16)
                or values["retired"] != int(row["retired"])
                or values["issued"] + values["dual"] + 4 != values["retired"]
                or sum(values[k] for k in BUCKETS) != values["cycles"]):
            raise ValueError(f"Verification failed for {name} on {tag}")
        for k in ("cycles", "imiss", "dmiss", "id_empty", "mem_wait", "raw_wait"):
            if tag == "i4d4" and values[k] != int(row["ex_cycles" if k == "cycles" else k]):
                raise ValueError(f"Stale baseline for {name}. Rerun make compare.")
            result[f"{tag}_{k}"] = values[k]
    return result


if __name__ == "__main__":
    with (OUT / "results.csv").open() as stream:
        cases = list(csv.DictReader(stream))
    if len({r["test"] for r in cases}) != 20 or len(cases) != 20 or cases[0]["test"] != "coremark":
        raise ValueError("Expected CoreMark and 19 Embench cases")
    for i, d in [(4, 4), (8, 4), (4, 8)]:
        subprocess.run([os.getenv("VERILATOR", "verilator"), "--cc", "--exe", "--build",
                        "-j", "4", "-DSYNTHESIS", ROOT / "flows/compare/sim.cpp",
                        "--top-module", "exn_axi4_top", "--Mdir", OUT / f"i{i}d{d}",
                        f"-GICACHE_INDEX_BITS={7 if i == 4 else 8}",
                        f"-GDCACHE_INDEX_BITS={7 if d == 4 else 8}",
                        "-GICACHE_BURST_ENABLE=1", "-f", "rtl/filelist.f",
                        "flows/compare/profile.sv"], cwd=ROOT, check=True)
    with ThreadPoolExecutor(max_workers=int(os.getenv("JOBS", "4"))) as pool:
        rows = list(pool.map(measure, cases))
    with (OUT / "cache.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=rows[0], lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    for tag in ("i8d4", "i4d8"):
        gains = [r["i4d4_cycles"] / r[tag + "_cycles"] for r in rows]
        print(tag, "CoreMark", gains[0], "Embench", geometric_mean(gains[1:]))
