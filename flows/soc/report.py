"""Same-clock throughput changes. Keep the boot prelude and RAM timing matched."""
import csv
from pathlib import Path
from statistics import geometric_mean


def report(rows):
    groups = {}
    for r in rows:
        key = (r["profile"], int(r["busy"]), int(r["delay"]))
        cases = groups.setdefault(key, {})
        if r["test"] in cases or int(r["status"]):
            raise ValueError(r)
        cases[r["test"]] = int(r["cycles"])

    def compare(new, ref):
        a, b = groups[new], groups[ref]
        if len(a) != 20 or a.keys() != b.keys():
            raise ValueError((new, ref))
        core = b["coremark"] / a["coremark"]
        emb = geometric_mean(b[k] / a[k] for k in a if k != "coremark")
        print(f"{new} vs {ref}  CoreMark {core-1:+.3%}  Embench {emb-1:+.3%}")

    for v, mode, delay in groups:
        new = v, mode, delay
        idle = (v, 5 if v.startswith("boot") else 0, delay)
        if idle in groups and idle != new:
            compare(new, idle)
        base = {"boot8": "boot1", "boot1": "boot0", "p1": "p0", "wide": "p0", "large": "p0",
                "l2": "p0", "caches": "l2", "l3_256x2": "wide", "l3_512x2": "wide"}.get(v)
        if base:
            compare(new, (base, mode, delay))
        if v == "p1" and ("caches", mode, delay) in groups:
            compare(new, ("caches", mode, delay))
        if mode == 8:
            compare(new, (v, 7, delay))


if __name__ == "__main__":
    with Path(__file__).with_name("soc.csv").open() as f:
        report(csv.DictReader(f))
