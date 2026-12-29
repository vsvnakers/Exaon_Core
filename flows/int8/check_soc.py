"""Verify the same dot-product image under idle and concurrent traffic."""
from pathlib import Path
import subprocess


def i8(x):
    return (x + 128) % 256 - 128


expected = sum(i8(n*n) * i8(n-17) for n in range(1, 257)) & 0xffffffff
root = Path(__file__).resolve().parents[2] / "build/soc"
results = []
for mode in (5, 7):
    line = subprocess.check_output([root/"int8/Vexn_soc_tb", root/"int8.bin",
                                    str(mode), "12", root/"boot.bin"], text=True)
    r = dict(item.split("=") for item in line.split())
    if int(r["crc"], 16) != expected or int(r["status"]):
        raise ValueError(r)
    print(f"mode={mode} {line.strip()}")
    results.append(r)
if results[0]["retired"] != results[1]["retired"]:
    raise ValueError("retire mismatch")
print("PASS signed dot, two-way shared L3, concurrent GPU/NPU traffic and DMA")
