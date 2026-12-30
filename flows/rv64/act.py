"""Generate and run the pinned architecture tests for Exaon RV64GC+B."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import re
import shutil
import subprocess

root = Path(__file__).resolve().parents[2]
out = root / "build/rv64/act"
cfg = out / "cfg"
act = root / "build/zve/riscv-arch-test-act4"
jobs = int(os.environ.get("JOBS", "5"))
prefix = os.getenv("RV_PREFIX") or "riscv-none-elf-"
extensions = "I,M,Zmmul,Zaamo,Zalrsc,F,D,Zca,Zcd,Zicsr,Zifencei,Zicntr,Zba,Zbb,Zbs,PMP,Sv,Svade,Svbare"


def counter_mask(match):
    # Expose cycle, time and instret only. There are no programmable counters.
    name = match[1]
    enabled = 3 if name in ("SCOUNTENABLE_EN", "MCOUNTENABLE_EN") else 0
    mask = ["true"] * enabled + ["false"] * (32 - enabled)
    return f"  {name}: [{', '.join(mask)}]"


def generate():
    template = act / "config/sail/sail-RVA20S64"
    cfg.mkdir(parents=True, exist_ok=True)
    for name in ("link.ld", "rvmodel_macros.h"):
        shutil.copyfile(template / name, cfg / name)
    config = (template / "test_config.yaml").read_text().replace("riscv64-unknown-elf-", prefix)
    config = re.sub(r"^objdump_exe:.*\n", "", config, flags=re.M)
    (cfg / "test_config.yaml").write_text(config)
    profile = (template / "sail-RVA20S64.yaml").read_text()
    profile = re.sub(r"^  - \{ name: (Zicclsm|Sv48|Zihpm),.*$", "", profile, flags=re.M)
    profile = re.sub(r"(?m)^  (SCOUNTENABLE_EN|MCOUNTENABLE_EN|COUNTINHIBIT_EN|HPM_COUNTER_EN):\s*\[[^]]+\]",
                     counter_mask, profile)
    profile = profile.replace("MCOUNTINHIBIT_IMPLEMENTED: true", "MCOUNTINHIBIT_IMPLEMENTED: false")
    profile = profile.replace("EXCEPTION_PRIORITY: low", "EXCEPTION_PRIORITY: high")
    profile = re.sub(r"^  (HPM_COUNTER[0-9]+_WIDTH|HPM_EVENTS|COUNTINHIBIT_EN):.*", "", profile, flags=re.M)
    extra = "".join(f'  - {{ name: {x}, version: "= 1.0.0" }}\n' for x in ("Zba", "Zbb", "Zbs"))
    profile = profile.replace("params:", extra + "params:", 1)
    profile = profile.replace("MISALIGNED_LDST: true", "MISALIGNED_LDST: false")
    profile = re.sub(r"^  MISALIGNED_(MAX|SPLIT).*", "", profile, flags=re.M)
    profile = profile.replace("PMP_GRANULARITY: 2", "PMP_GRANULARITY: 12")
    profile = profile.replace("PMP_NA4_SUPPORTED: true", "PMP_NA4_SUPPORTED: false")
    (cfg / "sail-RVA20S64.yaml").write_text(profile)
    sail = (template / "sail.json").read_text()
    sail = re.sub(r'("Zb[abs]": \{\s*"supported": )false', r'\1true', sail)
    sail = re.sub(r'("Sv48": \{\s*"supported": )true', r'\1false', sail)
    sail = sail.replace('"grain": 0', '"grain": 10').replace('"na4_supported": true', '"na4_supported": false')
    sail = re.sub(r'("load_store": \{\s*)"None": null', r'\1"Some": "AlignmentException"', sail, count=1)
    (cfg / "sail.json").write_text(sail)
    subprocess.run(["uv", "run", "--frozen", "--no-dev", "act", cfg / "test_config.yaml",
                    "--workdir", out / "work", "--extensions", extensions, "--jobs", str(jobs)],
                   check=True, cwd=act)


def run(elf):
    names = subprocess.check_output([prefix + "nm", elf], text=True)
    tohost = re.search(r"^([0-9a-f]+) . tohost$", names, re.M)[1]
    image = elf.with_suffix(".bin")
    subprocess.run([prefix + "objcopy", "-O", "binary", elf, image], check=True)
    proc = subprocess.run([root / "build/rv64/gc/obj/Vcv", image, tohost],
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return elf.stem, proc.returncode, proc.stdout.decode(errors="replace")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--replay", action="store_true")
    args = parser.parse_args()
    if not args.replay:
        generate()
    files = sorted((out / "work/sail-RVA20S64/elfs").rglob("*.elf"))
    if len(files) != 506:
        raise SystemExit(f"Expected 506 ACT4 ELFs, found {len(files)}")
    failed = 0
    with ThreadPoolExecutor(jobs) as pool:
        for name, rc, detail in pool.map(run, files):
            if rc:
                print(name, rc, detail, flush=True)
                failed += 1
    print(f"RV64 ACT4 {len(files)-failed}/{len(files)} passed")
    raise SystemExit(bool(failed))
