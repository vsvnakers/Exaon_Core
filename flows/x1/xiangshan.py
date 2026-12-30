"""Build and run a pinned Kunminghu-v3 simulator on a large Linux host."""
import argparse
import csv
import hashlib
import os
from pathlib import Path
import re
import subprocess

root = Path(__file__).resolve().parents[2]
out = root / "build/x1/xiangshan"
repo = out / "src"
revision = "40cb85a47063e68c06de0535fda9a665e5cec9e9"
origin = "https://github.com/OpenXiangShan/XiangShan.git"
parser = argparse.ArgumentParser()
parser.add_argument("action", choices=["verify", "build", "run"])
args = parser.parse_args()
out.mkdir(parents=True, exist_ok=True)


def git(*argv):
    return subprocess.check_output(["git", *argv], cwd=repo, text=True).strip()


def verify_image(row):
    path = root / "build/compare/images-rv64-xs" / (row["test"] + ".bin")
    if hashlib.sha256(path.read_bytes()).hexdigest() != row["sha256"]:
        raise SystemExit(f"UART image mismatch: {path}")
    return path


with (root / "flows/x1/p13-uart.csv").open() as f:
    tests = list(csv.DictReader(f))
if args.action == "verify":
    for row in tests:
        verify_image(row)
    print(f"{len(tests)} UART payload hashes verified")
    raise SystemExit
if args.action == "build" and not repo.exists():
    repo.mkdir()
    git("init", "-q")
    git("remote", "add", "origin", origin)
    git("fetch", "--depth=1", "origin", revision)
    git("checkout", "--detach", revision)
if git("rev-parse", "HEAD") != revision or git("status", "--porcelain", "--untracked-files=no"):
    raise SystemExit("Use a clean, pinned XiangShan tree in build/x1/xiangshan/src")
env = dict(os.environ, NOOP_HOME=str(repo))
if args.action == "build":
    subprocess.run(["make", "init"], cwd=repo, env=env, check=True)
    subprocess.run(["make", "emu", "CONFIG=DefaultConfig", "EMU_THREADS=2",
                    "-j" + os.environ.get("JOBS", "6")], cwd=repo, env=env, check=True)
    raise SystemExit

results = []
for row in tests:
    log = out / (row["test"] + ".log")
    cmd = ["./build/emu", "-b", "0", "-e", "0", "-i", str(verify_image(row)),
           "--diff", "./ready-to-run/riscv64-nemu-interpreter-so"]
    with log.open("wb") as dst:
        subprocess.run(cmd, stdout=dst, stderr=subprocess.STDOUT, check=True, cwd=repo,
                       env=env, timeout=int(os.environ.get("XS_TIMEOUT", "21600")))
    frames = re.findall(rb"@([\da-f]{32})\r?\n", log.read_bytes())
    if len(frames) != 1:
        raise SystemExit(f"Missing unique UART report in {log}")
    status, cycles, retired, crc = (int(frames[0][i:i+8], 16) for i in range(0, 32, 8))
    if status or not cycles or int(row["retired"]) != retired or int(row["crc"], 16) != crc:
        raise SystemExit(f"Failed signature check in {log}")
    results.append(dict(row, xs=cycles, revision=revision))
    print(row["test"], cycles, retired / cycles, flush=True)
with (out / "results.csv").open("w", newline="") as f:
    writer = csv.DictWriter(f, results[0].keys(), lineterminator="\n")
    writer.writeheader()
    writer.writerows(results)
