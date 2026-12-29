"""Replay the same 20 images on P1, the preceding front end and the working tree after make compare."""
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


EVENTS = "i_join i_under d_restart d_join d_under local_predictions".split()


def simulate(src, bits, ref, profile=False):
    dest = src / f"obj{bits}"
    monitors = [str(HERE / "profile.sv")]
    if profile:
        monitors.append(str(HERE / "hybrid_profile.sv"))
    subprocess.run(["verilator", "--cc", "--exe", "--build", "-j", str(JOBS),
                    "-DSYNTHESIS", str(HERE / "sim.cpp"), "--top-module", "exn_axi4_top",
                    "--Mdir", str(dest), f"-GICACHE_INDEX_BITS={bits}",
                    f"-GDCACHE_INDEX_BITS={bits}", "-GICACHE_BURST_ENABLE=1",
                    "-f", "rtl/filelist.f", *monitors], cwd=src, check=True)

    def run(name):
        image = OUT / "images" / (name + ".bin")
        log = subprocess.check_output([dest / "Vexn_axi4_top", image], text=True, timeout=600)
        values = dict(item.split("=") for line in log.splitlines()
                      if line.startswith(("issued=", "status=", "i_join=")) for item in line.split())
        r = ref[name]
        cycles = int(values["cycles"])
        if (values["status"] != "0" or values["retired"] != r["retired"]
                or int(values["crc"], 16) != int(r["crc"], 16)
                or sum(int(values[k]) for k in BUCKETS) != cycles
                or (bits == 7 and cycles != int(r["ex_cycles"]))):
            raise ValueError((src, bits, name, values))
        return name, (cycles, [int(values[key]) for key in EVENTS] if profile else [])

    with ThreadPoolExecutor(JOBS) as pool:
        results = dict(pool.map(run, ref))
    return {k: v[0] for k, v in results.items()}, {k: v[1] for k, v in results.items()}


def main():
    p1 = table(HERE / "eight.csv")
    previous = table(HERE / "frontend.csv")
    dev = table(OUT / "results.csv")
    pipeline_ref = table(HERE / "pipeline.csv")
    for name, r in dev.items():
        digest = hashlib.sha256((OUT / "images" / (name + ".bin")).read_bytes()).hexdigest()
        if digest != r["sha256"] or any(r[k] != other[name][k] for other in (p1, previous, pipeline_ref)
                                       for k in ("sha256", "retired", "crc", "cv_cycles")):
            raise ValueError(name)
    with tempfile.TemporaryDirectory(dir=OUT) as tmp:
        old, front, new = (Path(tmp) / name for name in ("p1", "front", "dev"))
        new.mkdir()
        for directory, revision in ((old, "p1-v1.0"), (front, "eefe7aa")):
            directory.mkdir()
            archive = directory / "rtl.tar"
            subprocess.run(["git", "archive", "-o", archive, revision, "rtl"], cwd=ROOT, check=True)
            subprocess.run(["tar", "-xf", archive], cwd=directory, check=True)
        (new / "rtl").symlink_to(ROOT / "rtl", target_is_directory=True)
        rows = []
        for bits in (7, 8):
            a, _ = simulate(old, bits, p1)
            prev, _ = simulate(front, bits, previous)
            b, events = simulate(new, bits, dev, profile=True)
            kib = 1 << (bits - 5)
            for name in dev:
                rows.append([kib, name, a[name], prev[name], b[name], *events[name]])
            for label, base in (("P1", a), ("eefe7aa", prev)):
                ratios = {k: base[k] / b[k] for k in base}
                print(kib, "KiB vs", label, "CoreMark", ratios.pop("coremark"),
                      "Embench", statistics.geometric_mean(ratios.values()), flush=True)
    with (OUT / "hybrid_l1.csv").open("w", newline="") as f:
        writer = csv.writer(f, lineterminator="\n")
        writer.writerow(["l1_kib", "test", "p1_cycles", "frontend_cycles", "dev_cycles", *EVENTS])
        writer.writerows(rows)


if __name__ == "__main__":
    main()
