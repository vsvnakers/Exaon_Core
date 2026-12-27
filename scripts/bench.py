"""Validate a complete Exaon DiffTest sweep and export comparable raw counts."""
import csv
import hashlib
import re
import sys
from pathlib import Path

BUCKETS = "issued redirect mem_wait muldiv_wait fence_wait raw_wait control_wait id_empty".split()


def parse(line):
    _, program, *fields = line.split()
    values = dict(field.split("=", 1) for field in fields)
    if values.pop("diff") != "OK":
        raise ValueError("DiffTest required")
    row = dict(program=Path(program).stem, seed=int(values.pop("seed")),
               cycles=int(values.pop("cyc")), retired=int(values.pop("ret")))
    values.pop("ipc")
    row["ipc"] = round(row["retired"] / row["cycles"], 8)
    for key, metric in (("ic", "ic_hits"), ("dc", "dc_hits"), ("br", "br_correct")):
        hit, total = re.fullmatch(r"(\d+)/(\d+)\([0-9.]+%\)", values.pop(key)).groups()
        row[metric], row[key + "_total"] = int(hit), int(total)
        if int(hit) > int(total):
            raise ValueError(line)
    row.update({key: int(value) for key, value in values.items()})
    if sum(row[key] for key in BUCKETS) != row["cycles"]:
        raise ValueError("Issue cycle accounting mismatch: " + line)
    return row


def main(report, programs, bits, names, seeds, isa, compiler, simulator):
    report = Path(report)
    expected = {(name, int(seed)) for name in names.split() for seed in seeds.split()}
    hashes = {name: hashlib.sha256((Path(programs) / (name + ".bin")).read_bytes()).hexdigest()
              for name in names.split()}
    rows = []
    for width in bits.split():
        seen = set()
        for line in (report / f"d{width}.log").read_text().splitlines():
            if not line.startswith("PASS "):
                continue
            row = parse(line)
            key = row["program"], row["seed"]
            if key in seen or key not in expected:
                raise ValueError(f"Unexpected result {key}")
            seen.add(key)
            rows.append(dict(core="Exaon", icache_bytes=512, dcache_bytes=32 << int(width),
                             **row, binary_sha256=hashes[key[0]], isa=isa,
                             compiler=compiler, simulator=simulator))
        if seen != expected:
            raise ValueError(f"Missing results for d{width}: {expected - seen}")
    if not rows:
        raise ValueError("Empty sweep")
    output = report / "results.csv"
    with output.open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=rows[0].keys())
        writer.writeheader()
        writer.writerows(rows)
    print(f"{len(rows)} checked results in {output}")


if __name__ == "__main__":
    main(*sys.argv[1:])
