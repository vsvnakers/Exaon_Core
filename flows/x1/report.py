"""Join complete runs, verify matching payloads and produce compact snapshots."""
import argparse
import csv
from pathlib import Path
from statistics import geometric_mean

p = argparse.ArgumentParser()
p.add_argument("--uart", action="store_true")
p.add_argument("--save", action="store_true", help="update checked-in snapshot")
args = p.parse_args()
out = Path("build/x1")
reference = Path("flows/rv64/perf")
variants = ("base", "four", "six", "safe", "coarse", "unified", "wide", "l1small", "outer")


def read(path):
    with path.open() as f:
        rows = list(csv.DictReader(f))
    if len(rows) != 20 or len(set(r["test"] for r in rows)) != 20:
        raise ValueError(f"incomplete suite {path}")
    return {r["test"]: r for r in rows}


def load(variant):
    return read(out / variant / "results.csv")


if args.uart:
    ref = load("ref/uart")
    cases = {"wide": load("wide/uart")}
    result = "uart.csv"
else:
    ref = read(reference / "results.csv")
    slow = read(reference / "read-12.csv")
    cases = {v: load(v) for v in variants}
    cases["wide12"] = load("wide/read-12")
    result = "results.csv"

rows = []
for name, r in ref.items():
    row = {k: r[k] for k in ("test", "sha256", "crc", "retired")}
    row["p4"] = r["cycles" if args.uart else "new"]
    if not args.uart:
        row.update(cv=r["cv"], p4_12=slow[name]["new"])
    for variant, table in cases.items():
        sample = table[name]
        if (any(sample[k] != r[k] for k in ("sha256", "crc", "retired")) or
                sample["status"] != "0" or sample["p4"] != row["p4_12" if variant == "wide12" else "p4"]):
            raise ValueError(f"unmatched result {variant} {name}")
        row[variant] = sample["cycles"]
    for key in "ooo wrong branches conflicts forwarded fold peak rob issue commit replays checked".split():
        row[key] = cases["wide"][name][key]
    rows.append(row)

for key in (["p4"] if args.uart else ["p4", "cv"]) + list(cases):
    base = "p4_12" if key == "wide12" else "p4"
    print(key, rows[0][key], end="")
    for group in (rows[:1], rows[1:]):
        ipc = geometric_mean(int(r["retired"]) / int(r[key]) for r in group)
        ratio = geometric_mean(int(r[base]) / int(r[key]) for r in group)
        print(f"  IPC {ipc:.5f} {ratio:.5f}x", end="")
    print()
path = (Path("flows/x1") if args.save else out) / result
with path.open("w", newline="") as f:
    w = csv.DictWriter(f, rows[0].keys(), lineterminator="\n")
    w.writeheader()
    w.writerows(rows)
