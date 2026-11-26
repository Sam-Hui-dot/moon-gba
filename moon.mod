name = "Sam-Hui-dot/moon-gba"

version = "0.1.0"

license = "Apache-2.0"

readme = "README.md"

repository = "https://github.com/Sam-Hui-dot/moon-gba"

keywords = [
  "gba",
  "arm7tdmi",
  "emulator",
  "ppu",
  "disassembler",
  "gameboy-advance",
]

description = "Pure-MoonBit 32-bit ARM7TDMI Game Boy Advance emulator, ARM/Thumb disassembler, scanline PPU (Modes 0-5 + OBJ), HLE BIOS, headless CLI, and 60 FPS browser debugger"

preferred_target = "wasm"

import {
  "moonbitlang/async@0.22.4",
}
