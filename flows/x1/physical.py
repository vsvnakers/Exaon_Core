"""Audit a whole-core storage checkpoint and optional closed timing at 4 ns."""
import argparse
from collections import Counter
import csv
from pathlib import Path
import re
from statistics import geometric_mean

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("run", type=Path)
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--storage-only", action="store_true")
mode.add_argument("--mapped-only", action="store_true", help="sum standard cells and L1 macros before placement")
args = parser.parse_args()
run = args.run
root = Path(__file__).resolve().parents[2]
config = (run / "config.txt").read_text().split()
expected = "-GW=8 -GR=256 -GP=256 -GIQ=48 -GLD=3 -GST=2 -GMUL=2 -GLQ=96 -GSQ=64 -GCLUSTER=1 -GINDEX=8 TOP=x1_core".split()
system = "TOP=x1_axi64" in config
ram = "fakeram45_64x32" if system and (run / "x1-sram64").is_file() else "fakeram45_256x32"
if system:
    expected = ["-DEXN_X1_SYSTEM", "TOP=x1_axi64"]
# Older checkpoints predate the explicit SRAM name in config.txt.
if f"SRAM={ram}" in config:
    expected.insert(-1, f"SRAM={ram}")
image = re.search(r"^image=(openroad/orfs@\S+)$", (root / "flows/openroad/measure.sh").read_text(), re.M)[1]
sdc = (run / "constraint.sdc").read_text()
if (config[0] != image or config[1:-1] != expected or float(config[-1].split("=")[1]) != 4
        or "set_false_path" in sdc or float(re.search(r"set clk_period ([\d.]+)", sdc)[1]) != 4):
    parser.error("expected x1 or x1-linux with the pinned libraries at 4 ns")
log = (run / "storage.log").read_text()
peak = re.search(r"End of script\..*MEM: ([\d.]+) MB peak", log)
if not peak:
    parser.error("missing completed storage run")
cells = Counter()
bits = Counter()
area = macro_area = None
cell = None
with (run / "storage.il").open() as f:
    for line in f:
        if line.startswith("attribute \\area "):
            area = float(line.split()[-1].strip('"'))
        elif line.strip() == f"module \\{ram}":
            macro_area = area
        elif line.startswith("  cell "):
            cell = line.split()[1].lstrip("\\")
            cells[cell] += 1
        elif cell in ("$dff", "$mux") and line.startswith("    parameter \\WIDTH "):
            bits[cell] += int(line.split()[-1])
count = cells[ram]
if count != 128 or cells["$mem_v2"] or not macro_area or not bits["$dff"]:
    parser.error("incomplete memory mapping")
print(f"Storage peak {peak[1]} MB, {count} L1 macros, {count*macro_area:.3f} um^2 in macros")
print(f"Before technology mapping, {bits['$dff']} DFF bits, {bits['$mux']} mux output bits")
if args.storage_only:
    raise SystemExit
if args.mapped_only:
    if not (run / "mapped.v").is_file() or not (run / "area.rpt").is_file():
        parser.error("missing technology mapping")
    stat = (run / "area.rpt").read_text()
    name = "x1_axi64" if system else "x1_core"
    logic = re.search(r"Chip area for module '\\" + name + r"':\s+([\d.]+)", stat)
    if not logic or not re.search(rf"^\s*{count}\s+-\s+{ram}$", stat, re.M):
        parser.error("cell count changed or stat already includes macro area")
    print(f"{name} mapped logic {float(logic[1]):.3f} um^2, "
          f"including macros {float(logic[1])+count*macro_area:.3f} um^2")
    raise SystemExit
if not (run / "closed.odb").is_file():
    parser.error("missing closed.odb, whole-core area and frequency unavailable")
_, stage, log = (run / "close.log").read_text().rpartition("STAGE closed")
if not stage:
    parser.error("missing post-repair timing report")


def field(label):
    return float(re.search(re.escape(label) + r" ([-\d.]+)", log)[1])


setup, hold, tns = field("worst slack max"), field("worst slack min"), field("tns max")
print(f"Area {field('Design area'):.0f} um^2, setup {setup} ns, hold {hold} ns, TNS {tns} ns")
if min(setup, hold, tns) < 0:
    raise SystemExit("4 ns timing failed, skipping throughput estimates")
mhz = min(field("fmax ="), 1000 / (4 - setup))
print(f"Estimated whole-core clock {mhz:.2f} MHz")
table, profile = ("p19-system.csv", "sys2") if system else ("p13-results.csv", "wide")
with (root / "flows/x1" / table).open() as f:
    bench = {r["test"]: r for r in csv.DictReader(f)}
if len(bench) != 20:
    parser.error("incomplete benchmark table")
with (root / "flows/rv64/perf/timing.csv").open() as f:
    clocks = {r["variant"]: float(r["estimated_mhz"]) for r in csv.DictReader(f)
              if r["passed"] == "1" and float(r["period_ns"]) == 4}
for name, key in (("p4", "new"), ("cv", "cv")):
    ratios = {n: int(row[name])/int(row[profile])*mhz/clocks[key] for n, row in bench.items()}
    coremark = ratios.pop("coremark")
    print(f"Estimated vs {name}, CoreMark {coremark:.4f}x, Embench {geometric_mean(ratios.values()):.4f}x")
