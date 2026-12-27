"""Replay the scalar model on current RTL, validate the retired stream and report issue-width scenarios."""
import csv
import hashlib
import os
import statistics
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "build/pairing"
IMAGES = ROOT / "build/compare/images"
REF = ROOT / "flows/compare"


def read_table(path):
    with path.open() as f:
        return {row["test"]: row for row in csv.DictReader(f)}


def save(name, rows):
    with (OUT / name).open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0]), lineterminator="\n")
        writer.writeheader()
        for row in rows:
            writer.writerow({k: round(v, 7) if isinstance(v, float) else v for k, v in row.items()})


def run(name):
    image = IMAGES / (name + ".bin")
    digest = hashlib.sha256(image.read_bytes()).hexdigest()
    log = OUT / "logs" / (name + ".log")
    with log.open("w") as stream:
        subprocess.run([OUT / "Vexn_axi4_top", image], check=True, timeout=300,
                       stdout=stream, stderr=subprocess.STDOUT)
    counts, policies = {}, {}
    for line in log.read_text().splitlines():
        if line.startswith("pair "):
            _, policy, ideal, scheduled, bubbles = line.split()
            policies[policy] = tuple(map(int, [ideal, scheduled, bubbles]))
        elif line.startswith(("trace ", "issued=", "status=")):
            counts.update(field.split("=") for field in line.split() if "=" in field)
    n, cycles, misses = (int(counts[k]) for k in ("n", "cycles", "mispred"))
    if (counts["status"] != "0" or counts["markers"] != "2" or n <= 0 or
            n != int(counts["issued"]) + int(counts["dual"]) or n + 4 != int(counts["retired"]) or
            counts["controls"] != counts["branches"] or not policies):
        raise ValueError(f"Window or validation failure in {log}")
    if (digest == baseline[name]["sha256"] and
            (counts["retired"] != baseline[name]["retired"] or
             int(counts["crc"], 16) != int(baseline[name]["crc"], 16))):
        raise ValueError(f"Retired count or CRC differs in {name}")
    # The model removes pair slots from a scalar timeline. Using current
    # dual-issue cycles here would count the same benefit twice.
    replay_cycles, replay_misses = cycles, misses
    if digest != baseline[name]["sha256"] or digest != scalar[name]["sha256"]:
        raise ValueError(f"Missing matching scalar timeline for {name}")
    cycles = int(scoreboard[name]["updated_cycles"])
    misses = int(scalar[name]["mispred"])
    trace = dict(test=name, sha256=digest, replay_cycles=replay_cycles, replay_mispred=replay_misses, instructions=n,
                 cycles=cycles, instruction_bytes=int(counts["bytes"]), adjacent_raw=int(counts["raw"]),
                 adjacent_waw=int(counts["waw"]), controls=int(counts["controls"]), mispred=misses,
                 mpki=1000*misses/n, extra_5_break_even=1+5*misses/cycles,
                 extra_10_break_even=1+10*misses/cycles)
    rows = []
    for policy, (ideal, scheduled, bubbles) in policies.items():
        if not 0 <= scheduled <= ideal <= n // 2 or bubbles < 0:
            raise ValueError(f"Invalid pair counts for {name} {policy}")
        rows.append(dict(test=name, policy=policy, ideal_pairs=ideal, pairable_fraction=2*ideal/n,
                         issue_ceiling=n/(n-ideal), fixed_stall_speedup=cycles/(cycles-ideal),
                         scheduled_pairs=scheduled, extra_bubbles=bubbles,
                         modeled_speedup=cycles/(cycles-scheduled+bubbles)))
    print(f"{name:18} {n:9} instructions, {cycles:9} scalar cycles, {replay_cycles} replay cycles", flush=True)
    return trace, rows


if __name__ == "__main__":
    baseline = read_table(REF / "baseline.csv")
    scalar = read_table(ROOT / "flows/pairing/traces.csv")
    scoreboard = read_table(REF / "scoreboard.csv")
    if baseline.keys() != scoreboard.keys() or len(baseline) != 20:
        raise ValueError("Expected CoreMark and all 19 Embench cases")
    (OUT / "logs").mkdir(exist_ok=True)
    with ThreadPoolExecutor(max_workers=int(os.environ.get("JOBS", "5"))) as pool:
        runs = list(pool.map(run, baseline))
    traces, groups = zip(*runs)
    detail = [r for rows in groups for r in rows]
    summaries = []
    for policy in (row["policy"] for row in groups[0]):
        rows = [r for r in detail if r["policy"] == policy and r["test"] != "coremark"]
        if len(rows) != 19:
            raise ValueError(policy)
        summary = dict(policy=policy, mean_pairable_fraction=statistics.mean(r["pairable_fraction"] for r in rows))
        for k in ("issue_ceiling", "fixed_stall_speedup", "modeled_speedup"):
            summary[k] = statistics.geometric_mean(r[k] for r in rows)
        summaries.append(summary)
        print(f"{policy:16} issue={summary['issue_ceiling']:.4f} model={summary['modeled_speedup']:.4f}")
    save("traces.csv", traces)
    save("policies.csv", detail)
    save("embench.csv", summaries)
