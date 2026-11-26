import argparse
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_TESTS_DIR = ROOT / "demo" / ".gba-tests"
OUT_DIR = ROOT / "demo" / "out"


def find_cli_exe() -> Path:
    base = ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main"
    for name in ("main.exe", "main"):
        p = base / name
        if p.exists():
            return p
    raise FileNotFoundError(f"Native CLI binary not found under {base}")


def ensure_gba_tests(tests_dir: Path) -> None:
    if (tests_dir / "arm" / "arm.gba").exists():
        return
    tests_dir.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "git",
            "clone",
            "--depth",
            "1",
            "https://github.com/jsmolka/gba-tests.git",
            str(tests_dir),
        ],
        check=True,
    )


def run_rom(exe: Path, rom: Path, frames: int, ppm: Path | None = None) -> dict:
    cmd = [str(exe), "run", str(rom), "--frames", str(frames)]
    if ppm is not None:
        cmd.extend(["--ppm", str(ppm)])
    proc = subprocess.run(cmd, capture_output=True, text=True, check=True)
    return json.loads(proc.stdout.strip().splitlines()[-1])


def main() -> None:
    parser = argparse.ArgumentParser(description="Verify moon-gba against jsmolka/gba-tests")
    parser.add_argument("--tests-dir", type=Path, default=DEFAULT_TESTS_DIR)
    parser.add_argument("--skip-build", action="store_true")
    args = parser.parse_args()

    if not args.skip_build:
        subprocess.run(
            ["moon", "build", "--target", "native", "--release", "--deny-warn", "cmd/main"],
            cwd=ROOT,
            check=True,
        )

    ensure_gba_tests(args.tests_dir)
    exe = find_cli_exe()
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    rows = []

    # 1. Core CPU & Memory hardware test ROMs (must complete with r12 == 0 and halted in infinite loop)
    core_roms = [
        ("arm/arm.gba", "ARMv4T full 32-bit ARM instruction suite"),
        ("thumb/thumb.gba", "ARMv4T full 16-bit Thumb instruction suite"),
        ("memory/memory.gba", "Unaligned loads, VRAM/PRAM/OAM 8-bit quirks, mirrors, SRAM"),
    ]
    for rel, desc in core_roms:
        rom_path = args.tests_dir / rel
        ppm_path = OUT_DIR / (rom_path.stem + ".ppm")
        res = run_rom(exe, rom_path, frames=5, ppm=ppm_path)
        r12 = int(res["r12"])
        disasm0 = res["disasm"][0] if res["disasm"] else ""
        if r12 != 0:
            raise AssertionError(f"{rel} FAILED with test code r12={r12} (pc={res['pc']}, disasm={disasm0})")
        if "EAFFFFFE" not in disasm0:
            raise AssertionError(f"{rel} did not reach PASS halt loop: {disasm0}")
        if not ppm_path.exists() or ppm_path.stat().st_size != 240 * 160 * 3 + 15:
            raise AssertionError(f"{rel} PPM output invalid")
        rows.append((rel, desc, "PASS", f"r12=0, pc={res['pc']}, dispcnt={res['dispcnt']}, non_black={res['non_black_pixels']}"))
        print(f"[PASS] {rel}: r12=0 pc={res['pc']} non_black={res['non_black_pixels']}")

    # 2. PPU visual hardware test ROMs
    ppu_checks = [
        ("ppu/hello.gba", "Mode 4 bitmap text rendering", lambda r: r["dispcnt"] == "0x0404" and r["non_black_pixels"] == 209),
        ("ppu/shades.gba", "Mode 0 tiled 32-shade blue gradient", lambda r: r["dispcnt"] == "0x0100" and r["avg_rgb"][2] > 100 and r["non_black_pixels"] == 35840),
        ("ppu/stripes.gba", "Mode 0 tiled RGB stripe pattern", lambda r: r["dispcnt"] == "0x0100" and r["non_black_pixels"] == 38400 and r["avg_rgb"][0] > 80 and r["avg_rgb"][2] > 150),
    ]
    for rel, desc, pred in ppu_checks:
        rom_path = args.tests_dir / rel
        ppm_path = OUT_DIR / (rom_path.stem + ".ppm")
        res = run_rom(exe, rom_path, frames=5, ppm=ppm_path)
        if not pred(res):
            raise AssertionError(f"{rel} PPU check failed: {res}")
        if not ppm_path.exists() or ppm_path.stat().st_size != 240 * 160 * 3 + 15:
            raise AssertionError(f"{rel} PPM output invalid")
        rows.append((rel, desc, "PASS", f"dispcnt={res['dispcnt']}, avg_rgb={res['avg_rgb']}, non_black={res['non_black_pixels']}"))
        print(f"[PASS] {rel}: dispcnt={res['dispcnt']} avg_rgb={res['avg_rgb']} non_black={res['non_black_pixels']}")

    # Write Markdown summary
    md_lines = [
        "## `moon-gba` Official `jsmolka/gba-tests` Hardware Verification",
        "",
        "| Test ROM | Coverage | Status | Verified Output |",
        "| --- | --- | :---: | --- |",
    ]
    for rel, desc, status, detail in rows:
        md_lines.append(f"| `{rel}` | {desc} | **{status}** | `{detail}` |")
    summary_path = OUT_DIR / "gba-tests-summary.md"
    summary_path.write_text("\n".join(md_lines) + "\n", encoding="utf-8")
    print(f"Summary written to {summary_path}")


if __name__ == "__main__":
    main()
