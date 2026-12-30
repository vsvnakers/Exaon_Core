"""Verify the common payloads, then report same-clock speed and IPC."""
import csv
import os
from pathlib import Path
from statistics import geometric_mean

out = Path(__file__).resolve().parents[3] / "build/ipc"
latency = int(os.getenv("RV64_READ_LATENCY", "1"))
if latency != 1:
    out = out / f"read-{latency}"
print(f"AXI first read beat after {latency} cycle(s)")
variants = ("old", "p0", "p1", "p2", "new", "cv", "rv32", "nopred", "nopref", "l1small", "l1large", "bypass", "nostream", "cluster")
events = ("reads", "writes", "pairs", "branches", "wrong", "redirects", "memory_wait", "fetch_empty", "loads", "stores",
          "fast_loads", "load_use", "buffered", "deferred", "held", "lines", "tage_matches", "returns_correct")


def read(variant):
    with (out / f"{variant}.csv").open() as f:
        rows = {row["test"]: row for row in csv.DictReader(f)}
    if len(rows) != 20 or "coremark" not in rows:
        raise ValueError(f"Incomplete results for {variant}")
    return rows


# A rebuilt but different compiler payload must not silently redefine
# the reference. The archived cycle counts apply only to one-cycle RAM.
with Path(__file__).with_name("split.csv").open() as f:
    archive = {row["test"]: row for row in csv.DictReader(f)}
with Path(__file__).with_name("p2.csv").open() as f:
    p2 = {row["test"]: row for row in csv.DictReader(f)}
samples = {v: read(v) for v in variants}
results = []
for test, row in samples["new"].items():
    pinned = archive[test]
    if (row["sha256"] != pinned["sha256"] or row["retired"] != pinned["retired"]
            or (latency == 1 and pinned["new"] != samples["old"][test]["cycles"])):
        raise ValueError(f"{test} differs from the archived RV64 baseline")
    if latency == 1 and p2[test]["new"] != samples["p2"][test]["cycles"]:
        raise ValueError(f"{test} differs from the archived P2 cycles")
    result = {k: row[k] for k in ("test", "sha256", "crc", "retired")}
    for v in variants:
        ref = samples[v][test]
        if int(ref["status"]) or ref["crc"] != row["crc"]:
            raise ValueError(f"{test} {v} failed validation")
        if v == "rv32":
            result["rv32_retired"] = ref["retired"]
        elif ref["sha256"] != row["sha256"] or ref["retired"] != row["retired"]:
            raise ValueError(f"{test} {v} LP64 image or retired count mismatch")
        result[v] = int(ref["cycles"])
    for config in ("cluster", "nostream"):
        result[config+"_reads"] = samples[config][test]["reads"]
    result.update({k: row[k] for k in events})
    results.append(result)

with (out / "results.csv").open("w", newline="") as f:
    writer = csv.DictWriter(f, fieldnames=results[0], lineterminator="\n")
    writer.writeheader()
    writer.writerows(results)

for name, group in (("CoreMark", [r for r in results if r["test"] == "coremark"]),
                    ("Embench", [r for r in results if r["test"] != "coremark"])):
    print(name, len(group), "tests, geometric means")
    for v in variants:
        retired = "rv32_retired" if v == "rv32" else "retired"
        ipc = geometric_mean(int(r[retired]) / r[v] for r in group)
        speed = geometric_mean(r[v] / r["new"] for r in group)
        wins = sum(r[v] > r["new"] for r in group)
        print(f"  {v:7} IPC={ipc:.5f}  new/{v}={speed:.5f}x  new wins={wins}")
