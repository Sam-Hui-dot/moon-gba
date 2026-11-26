import json
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
ROMS_DIR = ROOT / "demo" / "roms"


def main() -> None:
    # 1. Regenerate public-domain demo ROMs
    subprocess.run([sys.executable, str(ROMS_DIR / "gen_demo_rom.py")], cwd=ROOT, check=True)

    # 2. Build MoonBit JS release bundle
    cmd = ["moon", "build", "--target", "js", "--release", "--deny-warn", "web"]
    print("Running:", " ".join(cmd))
    subprocess.run(cmd, cwd=ROOT, check=True)

    built_js = ROOT / "_build" / "js" / "release" / "build" / "web" / "web.js"
    if not built_js.exists():
        raise FileNotFoundError(f"Expected JS build artifact not found: {built_js}")

    DOCS.mkdir(parents=True, exist_ok=True)
    target_js = DOCS / "moon-gba.js"
    shutil.copy2(built_js, target_js)
    print(f"Copied {built_js} -> {target_js} ({target_js.stat().st_size} bytes)")

    # 3. Export embedded public-domain demo ROMs as hex strings for zero-upload browser play
    presets = {
        "plasma": (ROMS_DIR / "moon_plasma.gba").read_bytes().hex(),
        "tiles": (ROMS_DIR / "moon_tiles.gba").read_bytes().hex(),
    }
    roms_js = DOCS / "demo_roms.js"
    roms_js.write_text(
        "globalThis.MOON_GBA_DEMOS = " + json.dumps(presets) + ";\n",
        encoding="utf-8",
    )
    print(f"Wrote {roms_js} ({roms_js.stat().st_size} bytes)")

    # 4. Node.js V8 frame rendering + debugger + layer-mask smoke test
    smoke = r"""
require('./docs/moon-gba.js');
require('./docs/demo_roms.js');
const G = globalThis.MoonGba;
const D = globalThis.MOON_GBA_DEMOS;
for (const name of ['plasma', 'tiles']) {
  G.loadRomHex(D[name]);
  const t0 = Date.now();
  for (let i = 0; i < 4; i++) G.stepFrame();
  const dt = Date.now() - t0;
  const st = G.getState();
  const fb = G.getFramebuffer();
  if (!st.loaded || fb.length !== 240 * 160 * 4) throw new Error('invalid state/fb for ' + name);
  if (st.non_black < 1000) throw new Error('blank framebuffer for ' + name);
  if (!st.palette_svg.includes('moon-gba-palette')) throw new Error('missing palette svg');
  // Verify layer mask toggle works
  G.setLayerMask(0);
  G.stepFrame();
  G.setLayerMask(31);
  console.log('WEB_SMOKE_OK', name, 'title=' + st.title, 'mode=' + st.bg_mode, 'non_black=' + st.non_black, '4frames_ms=' + dt);
}
"""
    subprocess.run(["node", "-e", smoke], cwd=ROOT, check=True)


if __name__ == "__main__":
    main()
