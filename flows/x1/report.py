"""Join complete runs, verify matching payloads and produce compact snapshots."""
import argparse
import csv
from pathlib import Path
from statistics import geometric_mean

p = argparse.ArgumentParser()
profile = p.add_mutually_exclusive_group()
profile.add_argument("--uart", action="store_true")
profile.add_argument("--system", action="store_true", help="ordered-LSU system profiles")
p.add_argument("--save", action="store_true", help="update checked-in snapshot")
args = p.parse_args()
out = Path("build/x1")
reference = Path("flows/rv64/perf")
variants = ("p10", "balanced", "p11", "base", "four", "six", "safe", "coarse", "unified", "wide", "l1small", "outer")


def read(path):
    with path.open() as f:
        rows = list(csv.DictReader(f))
    if len(rows) != 20 or len(set(r["test"] for r in rows)) != 20:
        raise ValueError(f"incomplete suite {path}")
    return {r["test"]: r for r in rows}


def load(variant):
    return read(out / variant / "results.csv")


if args.system:
    rows = []
    cases = {v: load(v) for v in ("sys2", "sys8", "phys8")}
    for name, r in read(Path("flows/x1/p13-results.csv")).items():
        row = {k: r[k] for k in ("test", "sha256", "crc", "retired", "checked", "p4", "cv", "wide", "l1small")}
        for variant, table in cases.items():
            sample = table[name]
            if sample["status"] != "0" or any(sample[k] != r[k] for k in
                    ("sha256", "crc", "retired", "checked", "p4")):
                raise ValueError(f"unmatched result {variant} {name}")
            row[variant] = sample["cycles"]
        rows.append(row)
    for key in cases:
        for group in (rows[:1], rows[1:]):
            ipc = geometric_mean(int(r["retired"]) / int(r[key]) for r in group)
            ratio = geometric_mean(int(r["sys2"]) / int(r[key]) for r in group)
            print(f"{key}, {len(group)} tests: IPC {ipc:.5f}, {ratio:.5f}x vs sys2")
    path = (Path("flows/x1") if args.save else out) / "p19-system.csv"
    with path.open("w", newline="") as f:
        w = csv.DictWriter(f, rows[0].keys(), lineterminator="\n")
        w.writeheader()
        w.writerows(rows)
    raise SystemExit(0)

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

previous = read(Path("flows/x1") / ("banked-" + result))
rows = []
for name, r in ref.items():
    row = {k: r[k] for k in ("test", "sha256", "crc", "retired")}
    row["p4"] = r["cycles" if args.uart else "new"]
    old = previous[name]
    if any(old[k] != row[k] for k in ("sha256", "crc", "retired", "p4")):
        raise ValueError(f"unmatched previous snapshot {name}")
    row["previous"] = old["wide"]
    if not args.uart:
        if old["cv"] != r["cv"] or old["p4_12"] != slow[name]["new"]:
            raise ValueError(f"reference cycle drift {name}")
        row.update(cv=r["cv"], p4_12=slow[name]["new"])
    for variant, table in cases.items():
        sample = table[name]
        if (any(sample[k] != r[k] for k in ("sha256", "crc", "retired")) or
                sample["status"] != "0" or sample["p4"] != row["p4_12" if variant == "wide12" else "p4"]):
            raise ValueError(f"unmatched result {variant} {name}")
        row[variant] = sample["cycles"]
    for key in "ooo wrong branches conflicts forwarded fold peak rob issue commit replays checked read_bank write_bank late bypass".split():
        row[key] = cases["wide"][name][key]
    if not args.uart:
        for step in ("p10", "balanced", "p11"):
            for key in ("write_bank", "late"):
                row[f"{step}_{key}"] = cases[step][name][key]
    rows.append(row)

for key in (["p4"] if args.uart else ["p4", "cv"]) + ["previous"] + list(cases):
    base = "p4_12" if key == "wide12" else "p4"
    print(key, rows[0][key], end="")
    for group in (rows[:1], rows[1:]):
        ipc = geometric_mean(int(r["retired"]) / int(r[key]) for r in group)
        ratio = geometric_mean(int(r[base]) / int(r[key]) for r in group)
        print(f"  IPC {ipc:.5f} {ratio:.5f}x", end="")
    print()
for key in (["previous", "p4"] if args.uart else ["previous", "p4", "cv"]):
    ratios = [int(r[key]) / int(r["wide"]) for r in rows]
    print(f"wide vs {key}, same clock: {ratios[0]:.5f}x / {geometric_mean(ratios[1:]):.5f}x")
path = (Path("flows/x1") if args.save else out) / ("p13-" + result)
with path.open("w", newline="") as f:
    w = csv.DictWriter(f, rows[0].keys(), lineterminator="\n")
    w.writeheader()
    w.writerows(rows)
