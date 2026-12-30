"""Join completed post-CTS runs to the same-clock benchmark table."""
import argparse
import csv
from pathlib import Path
import re
from statistics import geometric_mean

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("runs", type=Path, nargs=4, metavar="DIR",
                    help="closed directories in order: previous RV64, new RV64, CVA6, RV32")
parser.add_argument("--bypass", type=Path, help="Optional direct Load-use timing run")
out = Path(__file__).resolve().parents[3] / "build/ipc"
variants = ("p2", "new", "cv", "rv32")


def measure(name, folder):
    sdc = (folder / "constraint.sdc").read_text()
    period = float(re.search(r"^set clk_period ([0-9.]+)$", sdc, re.M)[1])
    config = (folder / "config.txt").read_text().split()
    top = {"rv32": "exn_axi4_top", "cv": "cv"}.get(name, "exn_axi64")
    if f"TOP={top}" not in config or not (folder / "closed.odb").is_file():
        raise ValueError(f"Check top and final checkpoint in {folder}")
    capacity = {"rv32": "L1_BITS=7", "cv": "L1_BYTES=8192",
                "p2": "L1_BYTES=8192"}.get(name, "L1_BYTES=16384")
    if capacity not in config:
        raise ValueError(f"{name} needs the benchmark L1 configuration {capacity}")
    if (name == "bypass") != ("LOAD_BYPASS=1" in config):
        raise ValueError(f"Wrong Load-use configuration for {name}")
    _, stage, log = (folder / "close.log").read_text().rpartition("STAGE closed")
    if not stage:
        raise ValueError(f"No final timing report in {folder}")

    def field(prefix):
        return float(re.search(re.escape(prefix) + r" ([-0-9.]+)", log)[1])

    setup, hold, tns = field("worst slack max"), field("worst slack min"), field("tns max")
    core = field("fmax =")
    # Keep the I/O delays fixed when deriving the period implied by slack.
    mhz = min(core, 1000 / (period - setup))
    return dict(variant=name, period_ns=period, area_um2=int(field("Design area")),
                setup_ns=setup, hold_ns=hold, tns_ns=tns, core_mhz=core,
                estimated_mhz=round(mhz, 3), passed=int(min(setup, hold, tns) >= 0))


args = parser.parse_args()
rows = [measure(name, folder) for name, folder in zip(variants, args.runs)]
if args.bypass:
    rows.append(measure("bypass", args.bypass))
folders = args.runs + ([args.bypass] if args.bypass else [])
if len({(folder / "config.txt").read_text().split()[0] for folder in folders}) != 1:
    parser.error("Use the same ORFS image for all designs")
if len({row["period_ns"] for row in rows}) != 1:
    parser.error("Use the same target period for all designs")
with (out / "results.csv").open() as f:
    samples = {r["test"]: r for r in csv.DictReader(f)}
if len(samples) != 20:
    raise ValueError("Run make compare-rv64 first")
for row in rows:
    v = row["variant"]
    clock = rows[1]["estimated_mhz"] / row["estimated_mhz"]
    speed = {k: clock * int(r[v]) / int(r["new"]) for k, r in samples.items()}
    row["new_coremark_ratio"] = round(speed.pop("coremark"), 5)
    row["new_embench_ratio"] = round(geometric_mean(speed.values()), 5)
    print(row)
with (out / "timing.csv").open("w", newline="") as f:
    writer = csv.DictWriter(f, fieldnames=rows[0], lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
if not all(row["passed"] for row in rows):
    raise SystemExit("At least one design misses timing. Ratios are estimates only.")
