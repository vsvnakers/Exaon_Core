"""Replay the same 20 images on tagged P1 and the working tree after make compare."""
import csv
import hashlib
import os
import statistics
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from run import BUCKETS, OUT, ROOT

HERE = Path(__file__).resolve().parent
JOBS = int(os.getenv("JOBS", "4"))


def table(path):
    with path.open() as f:
        rows = list(csv.DictReader(f))
    by_name = {r["test"]: r for r in rows}
    if len(rows) != 20 or len(by_name) != 20 or "coremark" not in by_name:
        raise ValueError(path)
    return by_name


def simulate(src, bits, ref):
    dest = src / f"obj{bits}"
    subprocess.run(["verilator", "--cc", "--exe", "--build", "-j", str(JOBS),
                    "-DSYNTHESIS", str(HERE / "sim.cpp"), "--top-module", "exn_axi4_top",
                    "--Mdir", str(dest), f"-GICACHE_INDEX_BITS={bits}",
                    f"-GDCACHE_INDEX_BITS={bits}", "-GICACHE_BURST_ENABLE=1",
                    "-f", "rtl/filelist.f", str(HERE / "profile.sv")], cwd=src, check=True)

    def run(name):
        image = OUT / "images" / (name + ".bin")
        log = subprocess.check_output([dest / "Vexn_axi4_top", image], text=True, timeout=600)
        values = dict(item.split("=") for line in log.splitlines()
                      if line.startswith(("issued=", "status=")) for item in line.split())
        r = ref[name]
        cycles = int(values["cycles"])
        if (values["status"] != "0" or values["retired"] != r["retired"]
                or int(values["crc"], 16) != int(r["crc"], 16)
                or sum(int(values[k]) for k in BUCKETS) != cycles
                or (bits == 7 and cycles != int(r["ex_cycles"]))):
            raise ValueError((src, bits, name, values))
        return name, cycles

    with ThreadPoolExecutor(JOBS) as pool:
        return dict(pool.map(run, ref))


def main():
    p1 = table(HERE / "eight.csv")
    dev = table(OUT / "results.csv")
    pipeline_ref = table(HERE / "pipeline.csv")
    for name, r in dev.items():
        digest = hashlib.sha256((OUT / "images" / (name + ".bin")).read_bytes()).hexdigest()
        if digest != r["sha256"] or any(r[k] != other[name][k] for other in (p1, pipeline_ref)
                                       for k in ("sha256", "retired", "crc", "cv_cycles")):
            raise ValueError(name)
    with tempfile.TemporaryDirectory(dir=OUT) as tmp:
        old = Path(tmp) / "p1"
        new = Path(tmp) / "dev"
        old.mkdir()
        new.mkdir()
        archive = Path(tmp) / "p1.tar"
        subprocess.run(["git", "archive", "-o", archive, "p1-v1.0", "rtl"], cwd=ROOT, check=True)
        subprocess.run(["tar", "-xf", archive], cwd=old, check=True)
        (new / "rtl").symlink_to(ROOT / "rtl", target_is_directory=True)
        rows = []
        for bits in (7, 8):
            a, b = simulate(old, bits, p1), simulate(new, bits, dev)
            kib = 1 << (bits - 5)
            for name in dev:
                rows.append([kib, name, a[name], b[name]])
            ratios = {k: a[k] / b[k] for k in a}
            print(kib, "KiB CoreMark", ratios.pop("coremark"),
                  "Embench", statistics.geometric_mean(ratios.values()), flush=True)
    with (OUT / "frontend_l1.csv").open("w", newline="") as f:
        writer = csv.writer(f, lineterminator="\n")
        writer.writerow(["l1_kib", "test", "p1_cycles", "dev_cycles"])
        writer.writerows(rows)


if __name__ == "__main__":
    main()
