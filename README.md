# moon-gba

Pure-MoonBit 32-bit **ARM7TDMI Game Boy Advance** emulator, ARM/Thumb disassembler, scanline PPU (Modes 0–5 + 128 OAM sprites), HLE BIOS, headless CLI, and zero-upload 60 FPS browser console & real-time debugger.

- **Live Browser Console & Debugger**: <https://sam-hui-dot.github.io/moon-gba/>
- **Mooncakes Package**: `Sam-Hui-dot/moon-gba@0.1.0`
- **License**: Apache-2.0

## Features

1. **Zero-Dependency Root Library (`wasm` / `wasm-gc` / `js` / `native`)**
   - **ARM7TDMI CPU (`cpu.mbt`, `arm.mbt`, `thumb.mbt`)**: All 6 banked processor modes (`USR/SYS`, `FIQ`, `IRQ`, `SVC`, `ABT`, `UND`), CPSR/SPSR switching, exact 3-stage pipeline PC offsets, full ARMv4T 32-bit ARM instruction set (ALU + barrel shifter carry edge cases, MUL/MLA/UMULL/UMLAL/SMULL/SMLAL, unaligned rotating LDR/LDRH/LDRSH, LDM/STM with S-bit and writeback quirks, SWP/SWPB, MRS/MSR, B/BL/BX, SWI), and all 19 Thumb 16-bit instruction formats.
   - **ARM/Thumb Disassembler (`disasm.mbt`)**: Real-time disassembly for CLI and browser debugger.
   - **32-bit Memory Bus & Peripherals (`bus.mbt`, `dma.mbt`, `timer.mbt`, `bios.mbt`)**: BIOS, EWRAM (256 KB), IWRAM (32 KB), I/O registers, Palette RAM (1 KB), VRAM (96 KB with 8-bit write duplication & mirror semantics), OAM (1 KB), ROM WaitStates 0–2, SRAM (64 KB with 8-bit lane duplication), 4-channel DMA (Immediate/VBlank/HBlank), 4 hardware timers with prescalers & cascade, interrupt controller (`IME`/`IE`/`IF`), keypad (`KEYINPUT`), and clean-room HLE BIOS (`SoftReset`, `RegisterRamReset`, `Halt`, `IntrWait`, `VBlankIntrWait`, `Div`/`DivArm`, `Sqrt`, `CpuSet`, `CpuFastSet`, `LZ77UnCompWram`/`LZ77UnCompVram`).
   - **240×160 Scanline PPU (`ppu.mbt`)**: Exact 1,232-cycle scanlines (960 HDraw + 272 HBlank × 228 lines = 280,896 cycles/frame), Modes 0–5 (regular tiled 4bpp/8bpp, affine rotation/scaling BG2/BG3, direct 15-bit & paletted 8-bit bitmaps), 128 OAM sprites (1D/2D, regular & affine), per-layer debug visibility toggles (BG0–BG3, OBJ), RGBA8888 framebuffer, binary PPM export, and native SVG Palette RAM inspector.
2. **Headless CLI (`cmd/main`)**
   - Execute any `.gba` ROM for N frames, inspect registers/CPSR/framebuffer stats as JSON, export PPM screenshots & SVG palettes, and disassemble ARM/Thumb code.
3. **Zero-Upload 60 FPS Browser Console (`web/`, `docs/index.html`)**
   - Ships with two public-domain built-in interactive 32-bit GBA demo ROMs (`MOON PLASMA` Mode 3 + OBJ sprite, `MOON TILES` Mode 0 scrolling tilemap) and supports dragging local `.gba` homebrew ROMs directly in the browser.

## Official Hardware Verification (`jsmolka/gba-tests`)

Verified automatically in CI via `python3 demo/verify_gba.py`:

| Test ROM | Coverage | Status | Verified Output |
| --- | --- | :---: | --- |
| `arm/arm.gba` | Full 32-bit ARMv4T instruction suite | **PASS** | `r12=0`, `pc=0x08001EC4` |
| `thumb/thumb.gba` | Full 16-bit Thumb instruction suite | **PASS** | `r12=0`, `pc=0x08000AAC` |
| `memory/memory.gba` | Unaligned loads, VRAM/PRAM/OAM 8-bit quirks, mirrors, SRAM | **PASS** | `r12=0`, `pc=0x080004C8` |
| `ppu/hello.gba` | Mode 4 bitmap text rendering | **PASS** | `dispcnt=0x0404`, `non_black=209` |
| `ppu/shades.gba` | Mode 0 tiled 32-shade blue gradient | **PASS** | `dispcnt=0x0100`, `avg_rgb=[0,0,115]` |
| `ppu/stripes.gba` | Mode 0 tiled RGB stripe pattern | **PASS** | `dispcnt=0x0100`, `non_black=38400` |

## Quick Start

### Library Usage

```moonbit
let gba = @gba.Gba::new(rom_bytes)
gba.set_key(@gba.KEY_RIGHT, true)
gba.run_frames(60)
let ppm = gba.framebuffer_ppm()
let lines = gba.disassemble_around_pc(8)
```

### Build & Verify Locally

```bash
# Run unit tests across all 4 targets
for target in wasm wasm-gc js native; do
  moon test --target "$target" --deny-warn .
done

# Build native CLI and run jsmolka/gba-tests oracle
moon build --target native --release --deny-warn cmd/main
python3 demo/verify_gba.py --skip-build

# Build browser console bundle and run V8 smoke test
python3 demo/build_web.py
```
