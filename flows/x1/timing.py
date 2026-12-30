"""Report standalone block timing. Do not extrapolate a core clock from these paths."""
import argparse
import csv
from pathlib import Path
import re

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--stage", choices=("cts", "closed"), default="closed")
parser.add_argument("runs", type=Path, nargs=4, metavar="DIR",
                    help="runs for prf, prf-dense, x1-select and prf-array, in order")
args = parser.parse_args()
configs = {
    "prf": "ROWS=16 READS=2 WRITES=1 TOP=x1_prf_bank",
    "prf-dense": "ROWS=16 READS=16 WRITES=8 TOP=x1_prf_bank",
    "x1-select": "W=8 IQ=48 CLUSTER=1 TOP=x1_select",
    "prf-array": "BANKS=16 ROWS=16 READS=2 WRITES=1 TOP=x1_prf",
}
root = Path(__file__).resolve().parents[2]
script = (root / "flows/openroad/measure.sh").read_text()
image = re.search(r"^image=(openroad/orfs@\S+)$", script, re.M)[1]


def measure(name, folder):
    config = (folder / "config.txt").read_text().split()
    sdc = (folder / "constraint.sdc").read_text()
    period = float(re.search(r"^set clk_period ([0-9.]+)$", sdc, re.M)[1])
    if (config[0] != image or config[1:-1] != configs[name].split()
            or not config[-1].startswith("CLOCK_NS=") or float(config[-1].split("=")[1]) != period
            or period != 4 or "set_false_path" in sdc):
        raise ValueError(f"Expected {name} at 4 ns with synchronous reset in {folder}")
    area = (folder / "area.rpt").read_text()
    mapped = float(re.search(r"Chip area for module .*: ([\d.]+)", area)[1])
    log_file = "close.log" if args.stage == "closed" else "physical.log"
    _, stage, log = (folder / log_file).read_text().rpartition("STAGE " + args.stage)
    if not stage or not (folder / (args.stage + ".odb")).is_file():
        raise ValueError(f"Missing {args.stage} checkpoint in {folder}")

    def field(label):
        return float(re.search(re.escape(label) + r" ([-\d.]+)", log)[1])

    setup, hold, tns = field("worst slack max"), field("worst slack min"), field("tns max")
    row = dict(block=name, stage=args.stage, period_ns=period, mapped_um2=mapped,
               area_um2=int(field("Design area")), setup_ns=setup, hold_ns=hold,
               tns_ns=tns, passed=int(min(setup, hold, tns) >= 0))
    print(row)
    return row


rows = [measure(name, path) for name, path in zip(configs, args.runs)]
out = root / "build/x1"
out.mkdir(parents=True, exist_ok=True)
with (out / f"timing-{args.stage}.csv").open("w", newline="") as f:
    writer = csv.DictWriter(f, fieldnames=rows[0], lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
if not all(r["passed"] for r in rows):
    raise SystemExit("At least one standalone block misses timing.")
