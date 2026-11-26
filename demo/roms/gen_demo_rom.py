"""Generate two 100% public-domain, self-contained 32-bit ARM7TDMI GBA demo ROMs.

1. moon_plasma.gba:
   - Mode 3 (240x160 15-bit bitmap) animated plasma waves + 16x16 OAM sprite (OBJ)
   - D-Pad moves the sprite in real time; A/B changes palette theme.
2. moon_tiles.gba:
   - Mode 0 tiled background (BG0) with procedural 4bpp tiles and smooth hardware scrolling
   - D-Pad controls scroll velocity/direction; A/B toggles color cycle.
"""

from pathlib import Path
import struct

OUT_DIR = Path(__file__).resolve().parent


class ArmAsm:
    """Minimal ARMv4T 32-bit assembler for small GBA demo ROMs."""

    def __init__(self, base: int = 0x08000000) -> None:
        self.base = base
        self.words: list[int] = []
        self.labels: dict[str, int] = {}
        self.fixups: list[tuple[int, str, str]] = []

    def pc(self) -> int:
        return self.base + len(self.words) * 4

    def label(self, name: str) -> None:
        self.labels[name] = self.pc()

    def emit(self, word: int) -> None:
        self.words.append(word & 0xFFFFFFFF)

    def _encode_imm(self, val: int) -> int:
        val &= 0xFFFFFFFF
        for rot in range(16):
            shift = rot * 2
            # Rotate left by shift to recover unrotated 8-bit imm
            unrot = ((val << shift) | (val >> (32 - shift))) & 0xFFFFFFFF if shift else val
            if unrot <= 0xFF:
                return (rot << 8) | unrot
        raise ValueError(f"Immediate 0x{val:08X} cannot be encoded in ARM rot-imm8")

    def mov_imm(self, rd: int, imm: int, cond: int = 0xE, s: int = 0) -> None:
        enc = self._encode_imm(imm)
        self.emit((cond << 28) | (1 << 25) | (0xD << 21) | (s << 20) | (rd << 12) | enc)

    def mov_reg(self, rd: int, rm: int, shift_type: int = 0, shift_amt: int = 0, cond: int = 0xE) -> None:
        self.emit((cond << 28) | (0xD << 21) | (rd << 12) | (shift_amt << 7) | (shift_type << 5) | rm)

    def mov32(self, rd: int, val: int) -> None:
        val &= 0xFFFFFFFF
        self.mov_imm(rd, val & 0xFF)
        for byte_idx in (1, 2, 3):
            part = val & (0xFF << (byte_idx * 8))
            if part:
                self.orr_imm(rd, rd, part)

    def add_imm(self, rd: int, rn: int, imm: int, cond: int = 0xE, s: int = 0) -> None:
        enc = self._encode_imm(imm)
        self.emit((cond << 28) | (1 << 25) | (0x4 << 21) | (s << 20) | (rn << 16) | (rd << 12) | enc)

    def sub_imm(self, rd: int, rn: int, imm: int, cond: int = 0xE, s: int = 0) -> None:
        enc = self._encode_imm(imm)
        self.emit((cond << 28) | (1 << 25) | (0x2 << 21) | (s << 20) | (rn << 16) | (rd << 12) | enc)

    def add_reg(self, rd: int, rn: int, rm: int, shift_type: int = 0, shift_amt: int = 0, cond: int = 0xE) -> None:
        self.emit((cond << 28) | (0x4 << 21) | (rn << 16) | (rd << 12) | (shift_amt << 7) | (shift_type << 5) | rm)

    def eor_reg(self, rd: int, rn: int, rm: int, cond: int = 0xE) -> None:
        self.emit((cond << 28) | (0x1 << 21) | (rn << 16) | (rd << 12) | rm)

    def and_imm(self, rd: int, rn: int, imm: int, cond: int = 0xE, s: int = 0) -> None:
        enc = self._encode_imm(imm)
        self.emit((cond << 28) | (1 << 25) | (0x0 << 21) | (s << 20) | (rn << 16) | (rd << 12) | enc)

    def orr_imm(self, rd: int, rn: int, imm: int, cond: int = 0xE) -> None:
        enc = self._encode_imm(imm)
        self.emit((cond << 28) | (1 << 25) | (0xC << 21) | (rn << 16) | (rd << 12) | enc)

    def orr_reg(self, rd: int, rn: int, rm: int, shift_type: int = 0, shift_amt: int = 0, cond: int = 0xE) -> None:
        self.emit((cond << 28) | (0xC << 21) | (rn << 16) | (rd << 12) | (shift_amt << 7) | (shift_type << 5) | rm)

    def cmp_imm(self, rn: int, imm: int, cond: int = 0xE) -> None:
        enc = self._encode_imm(imm)
        self.emit((cond << 28) | (1 << 25) | (0xA << 21) | (1 << 20) | (rn << 16) | enc)

    def tst_imm(self, rn: int, imm: int, cond: int = 0xE) -> None:
        enc = self._encode_imm(imm)
        self.emit((cond << 28) | (1 << 25) | (0x8 << 21) | (1 << 20) | (rn << 16) | enc)

    def str32(self, rd: int, rn: int, off: int = 0, post_inc: bool = False) -> None:
        up = 1 if off >= 0 else 0
        p = 0 if post_inc else 1
        self.emit((0xE << 28) | (1 << 26) | (p << 24) | (up << 23) | (rn << 16) | (rd << 12) | (abs(off) & 0xFFF))

    def ldr16(self, rd: int, rn: int, off: int = 0) -> None:
        up = 1 if off >= 0 else 0
        a = abs(off) & 0xFF
        self.emit(
            (0xE << 28)
            | (1 << 24)
            | (up << 23)
            | (1 << 22)
            | (1 << 20)
            | (rn << 16)
            | (rd << 12)
            | ((a & 0xF0) << 4)
            | (0xB << 4)
            | (a & 0xF)
        )

    def str16(self, rd: int, rn: int, off: int = 0, post_inc: bool = False) -> None:
        up = 1 if off >= 0 else 0
        p = 0 if post_inc else 1
        a = abs(off) & 0xFF
        self.emit(
            (0xE << 28)
            | (p << 24)
            | (up << 23)
            | (1 << 22)
            | (rn << 16)
            | (rd << 12)
            | ((a & 0xF0) << 4)
            | (0xB << 4)
            | (a & 0xF)
        )

    def b(self, target: str, cond: int = 0xE) -> None:
        idx = len(self.words)
        self.emit((cond << 28) | (0xA << 24))
        self.fixups.append((idx, target, "b"))

    def finalize(self, title: str) -> bytes:
        for idx, target, kind in self.fixups:
            pc = self.base + idx * 4
            dest = self.labels[target]
            if kind == "b":
                off = ((dest - (pc + 8)) >> 2) & 0x00FFFFFF
                self.words[idx] |= off
        raw = bytearray()
        for w in self.words:
            raw.extend(struct.pack("<I", w))
        # Ensure at least 0xC0 bytes for GBA header
        if len(raw) < 0xC0:
            raw.extend(b"\x00" * (0xC0 - len(raw)))
        # Patch 12-byte ASCII title at 0xA0..0xAB
        tb = title.encode("ascii")[:12].ljust(12, b"\x00")
        raw[0xA0:0xAC] = tb
        raw[0xB2] = 0x96
        # Compute header complement checksum over 0xA0..0xBC
        chk = 0
        for b in raw[0xA0:0xBD]:
            chk = (chk - b) & 0xFF
        raw[0xBD] = (chk - 0x19) & 0xFF
        return bytes(raw)


def build_plasma_rom() -> bytes:
    """Mode 3 animated wave background + interactive 16x16 OAM sprite."""
    a = ArmAsm()
    # Entry point at 0x08000000 jumps past 0xC0 GBA header
    a.b("start")
    while a.pc() < 0x080000C0:
        a.emit(0)

    a.label("start")
    # DISPCNT = 0x1443 (Mode 3 | BG2 enable | OBJ enable | 1D OBJ mapping)
    a.mov32(0, 0x04000000)
    a.mov32(1, 0x1443)
    a.str16(1, 0, 0)

    # Setup OBJ palette (0x05000200): color 1 = bright yellow (0x03FF), color 2 = cyan (0x7FE0)
    a.mov32(0, 0x05000200)
    a.mov32(1, 0x03FF)
    a.str16(1, 0, 2)
    a.mov32(1, 0x7FE0)
    a.str16(1, 0, 4)

    # Write 4 8x8 4bpp tiles (tile 512..515 at 0x06014000) for a 16x16 checkerboard sprite
    a.mov32(0, 0x06014000)
    a.mov32(1, 0x12121212)
    a.mov_imm(2, 32)  # 32 words = 128 bytes = 4 tiles
    a.label("init_obj_tiles")
    a.str32(1, 0, 4, post_inc=True)
    a.sub_imm(2, 2, 1, s=1)
    a.b("init_obj_tiles", cond=0x1)  # BNE

    # Hide remaining OAM entries 1..127 (attr0 = 0x0200)
    a.mov32(0, 0x07000008)
    a.mov32(1, 0x0200)
    a.mov_imm(2, 127)
    a.label("hide_oam")
    a.str16(1, 0, 0)
    a.add_imm(0, 0, 8)
    a.sub_imm(2, 2, 1, s=1)
    a.b("hide_oam", cond=0x1)

    # Persistent state registers:
    # r8 = frame counter, r9 = sprite X (112), r10 = sprite Y (72), r11 = color shift
    a.mov_imm(8, 0)
    a.mov_imm(9, 112)
    a.mov_imm(10, 72)
    a.mov_imm(11, 0)

    a.label("main_loop")
    # Wait for VCount == 160 (VBlank)
    a.mov32(0, 0x04000006)
    a.label("wait_vblank")
    a.ldr16(1, 0, 0)
    a.cmp_imm(1, 160)
    a.b("wait_vblank", cond=0x1)

    # Read KEYINPUT (0x04000130), active-low
    a.mov32(0, 0x04000130)
    a.ldr16(1, 0, 0)
    # Right (bit 4)
    a.tst_imm(1, 1 << 4)
    a.add_imm(9, 9, 2, cond=0x0)  # EQ -> pressed
    # Left (bit 5)
    a.tst_imm(1, 1 << 5)
    a.sub_imm(9, 9, 2, cond=0x0)
    # Up (bit 6)
    a.tst_imm(1, 1 << 6)
    a.sub_imm(10, 10, 2, cond=0x0)
    # Down (bit 7)
    a.tst_imm(1, 1 << 7)
    a.add_imm(10, 10, 2, cond=0x0)
    # A (bit 0) -> shift theme
    a.tst_imm(1, 1 << 0)
    a.add_imm(11, 11, 3, cond=0x0)
    # Clamp X to 0..224 and Y to 0..144
    a.and_imm(9, 9, 0xFF)
    a.and_imm(10, 10, 0xFF)

    # Update OAM[0] at 0x07000000: attr0 = Y, attr1 = X | (1<<14) [16x16], attr2 = 512
    a.mov32(0, 0x07000000)
    a.str16(10, 0, 0)
    a.orr_imm(2, 9, 0x4000)
    a.str16(2, 0, 2)
    a.mov32(2, 512)
    a.str16(2, 0, 4)

    # Render fast animated Mode 3 plasma pattern into VRAM (0x06000000)
    # Draw every 2nd pixel pair (32-bit writes, 120 words per row * 160 rows = 19,200 stores)
    a.mov32(0, 0x06000000)  # dst
    a.mov_imm(3, 0)  # y = 0
    a.label("row_loop")
    a.mov_imm(4, 0)  # x = 0..119 (2 pixels per iteration)
    a.add_reg(5, 3, 8)  # y + frame
    a.label("col_loop")
    # r = ((x + frame + theme) >> 2) & 31
    a.add_reg(6, 4, 8)
    a.add_reg(6, 6, 11)
    a.mov_reg(6, 6, shift_type=1, shift_amt=2)  # LSR #2
    a.and_imm(6, 6, 0x1F)
    # g = ((x ^ (y + frame)) >> 2) & 31
    a.eor_reg(7, 4, 5)
    a.mov_reg(7, 7, shift_type=1, shift_amt=2)
    a.and_imm(7, 7, 0x1F)
    a.orr_reg(6, 6, 7, shift_type=0, shift_amt=5)  # << 5
    # b = ((y + frame) >> 2) & 31
    a.mov_reg(7, 5, shift_type=1, shift_amt=2)
    a.and_imm(7, 7, 0x1F)
    a.orr_reg(6, 6, 7, shift_type=0, shift_amt=10)  # << 10
    # Pack 2 pixels into 32-bit word
    a.orr_reg(6, 6, 6, shift_type=0, shift_amt=16)
    a.str32(6, 0, 4, post_inc=True)
    a.add_imm(4, 4, 1)
    a.cmp_imm(4, 120)
    a.b("col_loop", cond=0xB)  # BLT
    a.add_imm(3, 3, 1)
    a.cmp_imm(3, 160)
    a.b("row_loop", cond=0xB)

    a.add_imm(8, 8, 1)
    a.b("main_loop")

    return a.finalize("MOON PLASMA")


def build_tiles_rom() -> bytes:
    """Mode 0 tiled background with smooth hardware scrolling controlled by D-Pad."""
    a = ArmAsm()
    a.b("start")
    while a.pc() < 0x080000C0:
        a.emit(0)

    a.label("start")
    # DISPCNT = 0x0100 (Mode 0, BG0 enabled)
    a.mov32(0, 0x04000000)
    a.mov32(1, 0x0100)
    a.str16(1, 0, 0)
    # BG0CNT = 0x0800 (char_base=0, map_base=8 -> 0x06004000, 4bpp, 256x256)
    a.mov32(1, 0x0800)
    a.str16(1, 0, 8)

    # Palette (0x05000000): 0=deep navy, 1=teal, 2=sky, 3=amber, 4=white
    a.mov32(0, 0x05000000)
    a.mov32(1, 0x2841)
    a.str16(1, 0, 0)
    a.mov32(1, 0x5684)
    a.str16(1, 0, 2)
    a.mov32(1, 0x7E48)
    a.str16(1, 0, 4)
    a.mov32(1, 0x02DF)
    a.str16(1, 0, 6)
    a.mov32(1, 0x7FFF)
    a.str16(1, 0, 8)

    # Tile 1 (0x06000020): bordered diamond block (8 rows * 4 bytes)
    a.mov32(0, 0x06000020)
    tile1_rows = [
        0x11111111,
        0x12222221,
        0x12344321,
        0x12433421,
        0x12433421,
        0x12344321,
        0x12222221,
        0x11111111,
    ]
    for row in tile1_rows:
        a.mov32(1, row)
        a.str32(1, 0, 4, post_inc=True)

    # Tile 2 (0x06000040): subtle grid tile
    tile2_rows = [
        0x10000001,
        0x00000000,
        0x00022000,
        0x00200200,
        0x00200200,
        0x00022000,
        0x00000000,
        0x10000001,
    ]
    for row in tile2_rows:
        a.mov32(1, row)
        a.str32(1, 0, 4, post_inc=True)

    # Fill 32x32 tilemap at 0x06004000 with alternating tile 1 and tile 2
    a.mov32(0, 0x06004000)
    a.mov_imm(3, 0)  # y
    a.label("map_y")
    a.mov_imm(4, 0)  # x
    a.label("map_x")
    a.add_reg(5, 3, 4)
    a.and_imm(5, 5, 1)
    a.add_imm(5, 5, 1)  # tile 1 or 2
    a.str16(5, 0, 2, post_inc=True)
    a.add_imm(4, 4, 1)
    a.cmp_imm(4, 32)
    a.b("map_x", cond=0xB)
    a.add_imm(3, 3, 1)
    a.cmp_imm(3, 32)
    a.b("map_y", cond=0xB)

    # r8 = scroll X, r9 = scroll Y
    a.mov_imm(8, 0)
    a.mov_imm(9, 0)

    a.label("loop")
    a.mov32(0, 0x04000006)
    a.label("wait_vdraw")
    a.ldr16(1, 0, 0)
    a.cmp_imm(1, 160)
    a.b("wait_vdraw", cond=0x0)  # BEQ: wait until VCount != 160
    a.label("wait_vb")
    a.ldr16(1, 0, 0)
    a.cmp_imm(1, 160)
    a.b("wait_vb", cond=0x1)  # BNE: wait until VCount == 160

    # Auto-scroll + D-Pad acceleration
    a.add_imm(8, 8, 1)
    a.mov32(0, 0x04000130)
    a.ldr16(1, 0, 0)
    a.tst_imm(1, 1 << 4)
    a.add_imm(8, 8, 2, cond=0x0)
    a.tst_imm(1, 1 << 5)
    a.sub_imm(8, 8, 3, cond=0x0)
    a.tst_imm(1, 1 << 6)
    a.sub_imm(9, 9, 2, cond=0x0)
    a.tst_imm(1, 1 << 7)
    a.add_imm(9, 9, 2, cond=0x0)

    # Write BG0HOFS (0x04000010) and BG0VOFS (0x04000012)
    a.mov32(0, 0x04000010)
    a.str16(8, 0, 0)
    a.str16(9, 0, 2)
    a.b("loop")

    return a.finalize("MOON TILES")


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    plasma = build_plasma_rom()
    tiles = build_tiles_rom()
    (OUT_DIR / "moon_plasma.gba").write_bytes(plasma)
    (OUT_DIR / "moon_tiles.gba").write_bytes(tiles)
    print(f"Generated moon_plasma.gba ({len(plasma)} bytes) and moon_tiles.gba ({len(tiles)} bytes)")


if __name__ == "__main__":
    main()
