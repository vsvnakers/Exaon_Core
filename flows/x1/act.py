"""ACT4 self-checking RV64 integer tests for the X1 bare machine."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import re
import shutil
import subprocess

root = Path(__file__).resolve().parents[2]
out = root / "build/x1/act"
cfg = out / "cfg"
act = root / "build/zve/riscv-arch-test-act4"
jobs = int(os.getenv("JOBS", "5"))
prefix = os.getenv("RV_PREFIX") or "riscv-none-elf-"
extensions = "I,M,Zmmul,Zca,Zicsr,Zifencei,Zicntr,Zba,Zbb,Zbs"
template = act / "config/sail/sail-RVI20U64"


def generate():
    cfg.mkdir(parents=True, exist_ok=True)
    for name in ("link.ld", "rvmodel_macros.h"):
        shutil.copyfile(template / name, cfg / name)
    config = (template / "test_config.yaml").read_text().replace("riscv64-unknown-elf-", prefix)
    config = re.sub(r"^objdump_exe:.*\n", "", config, flags=re.M)
    (cfg / "test_config.yaml").write_text(config)
    name = "sail-RVI20U64.yaml"
    profile = (template / name).read_text()
    omit = "A|F|D|Zicclsm|Zihpm|Zaamo|Zalrsc|Zcd"
    profile = re.sub(r"^  - \{ name: (" + omit + r"),.*$", "", profile, flags=re.M)
    extra = "".join(f'  - {{ name: {x}, version: "= 1.0.0" }}\n' for x in ("Zba", "Zbb", "Zbs"))
    profile = profile.replace("params:", extra + "params:", 1)
    profile = profile.replace("MISALIGNED_LDST: true", "MISALIGNED_LDST: false")
    profile = profile.replace("EXCEPTION_PRIORITY: low", "EXCEPTION_PRIORITY: high")
    profile = re.sub(r"^  MISALIGNED_(MAX|SPLIT).*", "", profile, flags=re.M)
    profile = re.sub(r"^  COUNTINHIBIT_EN:\s*\[[^]]+\]", "", profile, flags=re.M)
    profile = profile.replace("MCOUNTINHIBIT_IMPLEMENTED: true", "MCOUNTINHIBIT_IMPLEMENTED: false")
    profile = re.sub(r"^  (MISALIGNED_AMO|LRSC_\w+|MUTABLE_MISA_[AFD]|HW_MSTATUS_FS_DIRTY_UPDATE|"
                     r"MSTATUS_FS_LEGAL_VALUES|MTVEC_BASE_ALIGNMENT_VECTORED):.*", "", profile, flags=re.M)
    profile = profile.replace("MTVEC_MODES: [0, 1]", "MTVEC_MODES: [0]")
    (cfg / name).write_text(profile)
    sail = (template / "sail.json").read_text()
    sail = re.sub(r'("Zb[abs]": \{\s*"supported": )false', r'\1true', sail)
    sail = re.sub(r'("(' + omit + r')": \{[^{}]*?"supported": )true', r'\1false', sail)
    sail = re.sub(r'("load_store": \{\s*)"None": null', r'\1"Some": "AlignmentException"', sail, count=1)
    sail = sail.replace('"fs_legal_states": "ExtContext_FourState"', '"fs_legal_states": "ExtContext_Off"')
    (cfg / "sail.json").write_text(sail)
    subprocess.run(["uv", "run", "--frozen", "--no-dev", "act", cfg / "test_config.yaml",
                    "--workdir", out / "work", "--extensions", extensions, "--jobs", str(jobs)],
                   check=True, cwd=act)


def run(elf):
    names = subprocess.check_output([prefix + "nm", elf], text=True)
    tohost = re.search(r"^([0-9a-f]+) . tohost$", names, re.M)[1]
    image = elf.with_suffix(".bin")
    subprocess.run([prefix + "objcopy", "-O", "binary", elf, image], check=True)
    proc = subprocess.run([out / args.variant / "Vcv", image, tohost],
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
    return elf.stem, proc.returncode, proc.stdout.decode(errors="replace")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--replay", action="store_true")
    parser.add_argument("--variant", default="wide")
    args = parser.parse_args()
    if not args.replay:
        generate()
    files = sorted((out / "work/sail-RVI20U64/elfs").rglob("*.elf"))
    if len(files) != 150:
        raise SystemExit(f"Expected 150 X1 ACT4 ELFs, found {len(files)}")
    failed = 0
    with ThreadPoolExecutor(jobs) as pool:
        for name, rc, detail in pool.map(run, files):
            if rc:
                print(name, rc, detail, flush=True)
                failed += 1
    print(f"X1 ACT4 {len(files)-failed}/{len(files)} passed")
    raise SystemExit(bool(failed))
