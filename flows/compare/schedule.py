"""Measure alternative compiler schedules without changing make compare images."""
import csv
import hashlib
import os
import subprocess
from concurrent.futures import ThreadPoolExecutor
from statistics import geometric_mean

from run import OUT, BUCKETS

PROFILES = ("gcc-base", "gcc-tuned", "clang-base", "clang-tuned")


def measure(case):
    name = case["test"]
    row = dict(test=name)
    for tag in PROFILES:
        folder = "images" if tag == "gcc-base" else "images-" + tag
        image = OUT / folder / (name + ".bin")
        log = OUT / "runs" / (name + "." + tag)
        proc = subprocess.run([OUT / "ex/Vexn_axi4_top", image], text=True,
                              capture_output=True, timeout=600)
        log.write_text(proc.stdout + proc.stderr)
        data = dict(i.split("=") for line in proc.stdout.splitlines()
                    if line.startswith(("issued=", "status=")) for i in line.split())
        if (proc.returncode or data["status"] != "0" or int(data["crc"], 16) != int(case["crc"], 16)
                or sum(int(data[k]) for k in BUCKETS) != int(data["cycles"])
                or int(data["issued"]) + int(data["dual"]) + 4 != int(data["retired"])):
            raise ValueError(log)
        sha = hashlib.sha256(image.read_bytes()).hexdigest()
        if tag == "gcc-base" and (sha != case["sha256"] or data["cycles"] != case["ex_cycles"]
                                  or data["retired"] != case["retired"]):
            raise ValueError(f"Stale reference for {name}. Rerun make compare.")
        row[tag + "_sha256"] = sha
        row[tag + "_bytes"] = image.stat().st_size
        for key in ("cycles", "retired", "raw_wait", "dual"):
            row[tag + "_" + key] = int(data[key])
    return row


if __name__ == "__main__":
    with (OUT / "results.csv").open() as stream:
        cases = list(csv.DictReader(stream))
    if len(cases) != 20 or cases[0]["test"] != "coremark":
        raise ValueError("Expected CoreMark and 19 Embench cases")
    with ThreadPoolExecutor(max_workers=int(os.getenv("JOBS", "4"))) as pool:
        rows = list(pool.map(measure, cases))
    with (OUT / "schedule.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=rows[0], lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    for cc in ("gcc", "clang"):
        gains = [r[cc + "-base_cycles"] / r[cc + "-tuned_cycles"] for r in rows]
        print(cc, "CoreMark", gains[0], "Embench", geometric_mean(gains[1:]))
