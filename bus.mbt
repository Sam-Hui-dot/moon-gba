///|
/// Complete GBA 32-bit memory bus, I/O register bank, DMA, timers, IRQ, and keypad state.
pub struct GbaBus {
  bios : FixedArray[Byte] // 16 KB (0x00000000)
  ewram : FixedArray[Byte] // 256 KB (0x02000000)
  iwram : FixedArray[Byte] // 32 KB (0x03000000)
  pram : FixedArray[Byte] // 1 KB (0x05000000)
  vram : FixedArray[Byte] // 96 KB (0x06000000)
  oam : FixedArray[Byte] // 1 KB (0x07000000)
  sram : FixedArray[Byte] // 64 KB (0x0E000000)
  mut rom : Bytes
  mut bios_latch : UInt32
  // Interrupts & Keypad
  mut irq_ime : UInt32
  mut irq_ie : UInt32
  mut irq_if : UInt32
  mut keyinput : UInt32 // 10 bits, active-low (0x03FF = all released)
  mut keycnt : UInt32
  mut waitcnt : UInt32
  mut postflg : UInt32
  // Subsystems
  dma : FixedArray[DmaChannel]
  timers : FixedArray[TimerChannel]
  ppu : Ppu
}

///|
pub fn GbaBus::new(rom : Bytes) -> GbaBus {
  let bios = FixedArray::make(0x4000, b'\x00')
  init_hle_bios(bios)
  let dma : FixedArray[DmaChannel] = [
    DmaChannel::new(),
    DmaChannel::new(),
    DmaChannel::new(),
    DmaChannel::new(),
  ]
  let timers : FixedArray[TimerChannel] = [
    TimerChannel::new(),
    TimerChannel::new(),
    TimerChannel::new(),
    TimerChannel::new(),
  ]
  {
    bios,
    ewram: FixedArray::make(0x40000, b'\x00'),
    iwram: FixedArray::make(0x8000, b'\x00'),
    pram: FixedArray::make(0x400, b'\x00'),
    vram: FixedArray::make(0x18000, b'\x00'),
    oam: FixedArray::make(0x400, b'\x00'),
    sram: FixedArray::make(0x10000, b'\xFF'),
    rom,
    bios_latch: 0xE129F000U,
    irq_ime: 0U,
    irq_ie: 0U,
    irq_if: 0U,
    keyinput: 0x03FFU,
    keycnt: 0U,
    waitcnt: 0U,
    postflg: 1U,
    dma,
    timers,
    ppu: Ppu::new(),
  }
}

///|
pub fn GbaBus::reset(self : GbaBus) -> Unit {
  for i = 0; i < self.ewram.length(); i = i + 1 {
    self.ewram[i] = b'\x00'
  }
  for i = 0; i < self.iwram.length(); i = i + 1 {
    self.iwram[i] = b'\x00'
  }
  for i = 0; i < self.pram.length(); i = i + 1 {
    self.pram[i] = b'\x00'
  }
  for i = 0; i < self.vram.length(); i = i + 1 {
    self.vram[i] = b'\x00'
  }
  for i = 0; i < self.oam.length(); i = i + 1 {
    self.oam[i] = b'\x00'
  }
  self.irq_ime = 0U
  self.irq_ie = 0U
  self.irq_if = 0U
  self.keyinput = 0x03FFU
  self.keycnt = 0U
  self.waitcnt = 0U
  self.postflg = 1U
  for i = 0; i < 4; i = i + 1 {
    self.dma[i].reset()
    self.timers[i].reset()
  }
  self.ppu.reset()
}

///|
fn vram_offset(addr : UInt32) -> Int32 {
  let off = (addr & 0x1FFFFU).reinterpret_as_int()
  if off >= 0x18000 {
    off - 0x8000
  } else {
    off
  }
}

///|
fn read_arr16(arr : FixedArray[Byte], off : Int32) -> UInt32 {
  let lo = arr[off].to_int().reinterpret_as_uint()
  let hi = arr[off + 1].to_int().reinterpret_as_uint()
  lo | (hi << 8)
}

///|
fn read_arr32(arr : FixedArray[Byte], off : Int32) -> UInt32 {
  let b0 = arr[off].to_int().reinterpret_as_uint()
  let b1 = arr[off + 1].to_int().reinterpret_as_uint()
  let b2 = arr[off + 2].to_int().reinterpret_as_uint()
  let b3 = arr[off + 3].to_int().reinterpret_as_uint()
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn write_arr16(arr : FixedArray[Byte], off : Int32, val : UInt32) -> Unit {
  arr[off] = (val & 0xFFU).reinterpret_as_int().to_byte()
  arr[off + 1] = ((val >> 8) & 0xFFU).reinterpret_as_int().to_byte()
}

///|
fn write_arr32(arr : FixedArray[Byte], off : Int32, val : UInt32) -> Unit {
  arr[off] = (val & 0xFFU).reinterpret_as_int().to_byte()
  arr[off + 1] = ((val >> 8) & 0xFFU).reinterpret_as_int().to_byte()
  arr[off + 2] = ((val >> 16) & 0xFFU).reinterpret_as_int().to_byte()
  arr[off + 3] = ((val >> 24) & 0xFFU).reinterpret_as_int().to_byte()
}

///|
fn GbaBus::read_rom8(self : GbaBus, addr : UInt32) -> UInt32 {
  let off = (addr & 0x01FFFFFFU).reinterpret_as_int()
  if off < self.rom.length() {
    self.rom[off].to_int().reinterpret_as_uint()
  } else {
    let half = (addr >> 1) & 0xFFFFU
    if (addr & 1U) == 0U {
      half & 0xFFU
    } else {
      (half >> 8) & 0xFFU
    }
  }
}

///|
fn GbaBus::read_rom16(self : GbaBus, addr : UInt32) -> UInt32 {
  let off = (addr & 0x01FFFFFEU).reinterpret_as_int()
  if off + 1 < self.rom.length() {
    let lo = self.rom[off].to_int().reinterpret_as_uint()
    let hi = self.rom[off + 1].to_int().reinterpret_as_uint()
    lo | (hi << 8)
  } else {
    (addr >> 1) & 0xFFFFU
  }
}

///|
fn GbaBus::read_rom32(self : GbaBus, addr : UInt32) -> UInt32 {
  let off = (addr & 0x01FFFFFCU).reinterpret_as_int()
  if off + 3 < self.rom.length() {
    let b0 = self.rom[off].to_int().reinterpret_as_uint()
    let b1 = self.rom[off + 1].to_int().reinterpret_as_uint()
    let b2 = self.rom[off + 2].to_int().reinterpret_as_uint()
    let b3 = self.rom[off + 3].to_int().reinterpret_as_uint()
    b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
  } else {
    let lo = (addr >> 1) & 0xFFFFU
    let hi = ((addr >> 1) + 1U) & 0xFFFFU
    lo | (hi << 16)
  }
}

///|
fn GbaBus::read_io16(self : GbaBus, reg : UInt32) -> UInt32 {
  match reg {
    0x000U => self.ppu.dispcnt
    0x002U => 0U
    0x004U => self.ppu.dispstat
    0x006U => self.ppu.vcount
    0x008U => self.ppu.bgcnt[0]
    0x00AU => self.ppu.bgcnt[1]
    0x00CU => self.ppu.bgcnt[2]
    0x00EU => self.ppu.bgcnt[3]
    // DMA CNT_H (readable)
    0x0BAU => self.dma[0].cnt_h
    0x0C6U => self.dma[1].cnt_h
    0x0D2U => self.dma[2].cnt_h
    0x0DEU => self.dma[3].cnt_h
    // Timers
    0x100U => self.timers[0].counter
    0x102U => self.timers[0].ctrl
    0x104U => self.timers[1].counter
    0x106U => self.timers[1].ctrl
    0x108U => self.timers[2].counter
    0x10AU => self.timers[2].ctrl
    0x10CU => self.timers[3].counter
    0x10EU => self.timers[3].ctrl
    // Keypad
    0x130U => self.keyinput
    0x132U => self.keycnt
    // Interrupts & System
    0x200U => self.irq_ie
    0x202U => self.irq_if
    0x204U => self.waitcnt
    0x208U => self.irq_ime
    0x300U => self.postflg
    _ => 0U
  }
}

///|
fn GbaBus::write_io16(self : GbaBus, reg : UInt32, val : UInt32) -> Unit {
  let v = val & 0xFFFFU
  match reg {
    0x000U => self.ppu.dispcnt = v
    0x004U =>
      // Lower 3 bits (VBlank, HBlank, VCount flags) are read-only
      self.ppu.dispstat = (self.ppu.dispstat & 7U) | (v & 0xFFF8U)
    0x008U => self.ppu.bgcnt[0] = v
    0x00AU => self.ppu.bgcnt[1] = v
    0x00CU => self.ppu.bgcnt[2] = v
    0x00EU => self.ppu.bgcnt[3] = v
    0x010U => self.ppu.bghofs[0] = v & 0x1FFU
    0x012U => self.ppu.bgvofs[0] = v & 0x1FFU
    0x014U => self.ppu.bghofs[1] = v & 0x1FFU
    0x016U => self.ppu.bgvofs[1] = v & 0x1FFU
    0x018U => self.ppu.bghofs[2] = v & 0x1FFU
    0x01AU => self.ppu.bgvofs[2] = v & 0x1FFU
    0x01CU => self.ppu.bghofs[3] = v & 0x1FFU
    0x01EU => self.ppu.bgvofs[3] = v & 0x1FFU
    // BG2 Affine
    0x020U => self.ppu.bg2pa = v
    0x022U => self.ppu.bg2pb = v
    0x024U => self.ppu.bg2pc = v
    0x026U => self.ppu.bg2pd = v
    0x028U => {
      self.ppu.bg2x = (self.ppu.bg2x & 0xFFFF0000U) | v
      self.ppu.bg2x_int = sign_ext_28(self.ppu.bg2x)
    }
    0x02AU => {
      self.ppu.bg2x = (self.ppu.bg2x & 0x0000FFFFU) | (v << 16)
      self.ppu.bg2x_int = sign_ext_28(self.ppu.bg2x)
    }
    0x02CU => {
      self.ppu.bg2y = (self.ppu.bg2y & 0xFFFF0000U) | v
      self.ppu.bg2y_int = sign_ext_28(self.ppu.bg2y)
    }
    0x02EU => {
      self.ppu.bg2y = (self.ppu.bg2y & 0x0000FFFFU) | (v << 16)
      self.ppu.bg2y_int = sign_ext_28(self.ppu.bg2y)
    }
    // BG3 Affine
    0x030U => self.ppu.bg3pa = v
    0x032U => self.ppu.bg3pb = v
    0x034U => self.ppu.bg3pc = v
    0x036U => self.ppu.bg3pd = v
    0x038U => {
      self.ppu.bg3x = (self.ppu.bg3x & 0xFFFF0000U) | v
      self.ppu.bg3x_int = sign_ext_28(self.ppu.bg3x)
    }
    0x03AU => {
      self.ppu.bg3x = (self.ppu.bg3x & 0x0000FFFFU) | (v << 16)
      self.ppu.bg3x_int = sign_ext_28(self.ppu.bg3x)
    }
    0x03CU => {
      self.ppu.bg3y = (self.ppu.bg3y & 0xFFFF0000U) | v
      self.ppu.bg3y_int = sign_ext_28(self.ppu.bg3y)
    }
    0x03EU => {
      self.ppu.bg3y = (self.ppu.bg3y & 0x0000FFFFU) | (v << 16)
      self.ppu.bg3y_int = sign_ext_28(self.ppu.bg3y)
    }
    // DMA 0..3
    0x0B0U..<=0x0DFU => {
      let off = (reg - 0x0B0U).reinterpret_as_int()
      let ch = off / 12
      let sub = off % 12
      let d = self.dma[ch]
      match sub {
        0 => d.sad = (d.sad & 0xFFFF0000U) | v
        2 => d.sad = (d.sad & 0x0000FFFFU) | (v << 16)
        4 => d.dad = (d.dad & 0xFFFF0000U) | v
        6 => d.dad = (d.dad & 0x0000FFFFU) | (v << 16)
        8 => d.cnt_l = v
        10 => {
          let was_en = d.enabled
          d.cnt_h = v
          let now_en = ((v >> 15) & 1U) != 0U
          d.enabled = now_en
          if !was_en && now_en {
            d.int_src = d.sad
            d.int_dst = d.dad
            d.int_cnt = d.cnt_l
            if ((v >> 12) & 3U) == 0U {
              let irq_bit = run_dma_channel(self, ch, 0U)
              if irq_bit != 0U {
                self.irq_if = self.irq_if | irq_bit
              }
            }
          }
        }
        _ => ()
      }
    }
    // Timers 0..3
    0x100U | 0x104U | 0x108U | 0x10CU => {
      let ch = ((reg - 0x100U) >> 2).reinterpret_as_int()
      self.timers[ch].reload = v
    }
    0x102U | 0x106U | 0x10AU | 0x10EU => {
      let ch = ((reg - 0x102U) >> 2).reinterpret_as_int()
      let tm = self.timers[ch]
      let was_en = ((tm.ctrl >> 7) & 1U) != 0U
      let now_en = ((v >> 7) & 1U) != 0U
      tm.ctrl = v
      if !was_en && now_en {
        tm.counter = tm.reload
        tm.sub_cycles = 0
      }
    }
    0x132U => self.keycnt = v
    0x200U => self.irq_ie = v
    0x202U =>
      // Writing 1 acknowledges (clears) the interrupt flag
      self.irq_if = self.irq_if & v.lnot()
    0x204U => self.waitcnt = v
    0x208U => self.irq_ime = v & 1U
    0x300U => self.postflg = v & 0xFFU
    _ => ()
  }
}

///|
pub extend GbaBus with MemoryBus::{
  read8,
  read16,
  read32,
  write8,
  write16,
  write32,
  handle_swi,
}

///|
pub impl MemoryBus for GbaBus with fn read8(self, addr) {
  let region = (addr >> 24) & 0xFFU
  match region {
    0x00U =>
      if addr < 0x4000U {
        self.bios[addr.reinterpret_as_int()].to_int().reinterpret_as_uint()
      } else {
        0U
      }
    0x02U =>
      self.ewram[(addr & 0x3FFFFU).reinterpret_as_int()]
      .to_int()
      .reinterpret_as_uint()
    0x03U =>
      self.iwram[(addr & 0x7FFFU).reinterpret_as_int()]
      .to_int()
      .reinterpret_as_uint()
    0x04U => {
      let reg = addr & 0x3FFU
      let h = self.read_io16(reg & 0x3FEU)
      if (reg & 1U) == 0U {
        h & 0xFFU
      } else {
        (h >> 8) & 0xFFU
      }
    }
    0x05U =>
      self.pram[(addr & 0x3FFU).reinterpret_as_int()]
      .to_int()
      .reinterpret_as_uint()
    0x06U => self.vram[vram_offset(addr)].to_int().reinterpret_as_uint()
    0x07U =>
      self.oam[(addr & 0x3FFU).reinterpret_as_int()]
      .to_int()
      .reinterpret_as_uint()
    0x08U | 0x09U | 0x0AU | 0x0BU | 0x0CU | 0x0DU => self.read_rom8(addr)
    0x0EU | 0x0FU =>
      self.sram[(addr & 0xFFFFU).reinterpret_as_int()]
      .to_int()
      .reinterpret_as_uint()
    _ => 0U
  }
}

///|
pub impl MemoryBus for GbaBus with fn read16(self, addr) {
  let region = (addr >> 24) & 0xFFU
  let a = addr & 0xFFFFFFFEU
  match region {
    0x00U =>
      if a < 0x4000U {
        read_arr16(self.bios, a.reinterpret_as_int())
      } else {
        0U
      }
    0x02U => read_arr16(self.ewram, (a & 0x3FFFEU).reinterpret_as_int())
    0x03U => read_arr16(self.iwram, (a & 0x7FFEU).reinterpret_as_int())
    0x04U => self.read_io16(a & 0x3FEU)
    0x05U => read_arr16(self.pram, (a & 0x3FEU).reinterpret_as_int())
    0x06U => read_arr16(self.vram, vram_offset(a))
    0x07U => read_arr16(self.oam, (a & 0x3FEU).reinterpret_as_int())
    0x08U | 0x09U | 0x0AU | 0x0BU | 0x0CU | 0x0DU => self.read_rom16(a)
    0x0EU | 0x0FU => {
      // GBA 8-bit SRAM bus duplicates the byte across 16 bits
      let b = self.sram[(addr & 0xFFFFU).reinterpret_as_int()]
        .to_int()
        .reinterpret_as_uint()
      b | (b << 8)
    }
    _ => 0U
  }
}

///|
pub impl MemoryBus for GbaBus with fn read32(self, addr) {
  let region = (addr >> 24) & 0xFFU
  let a = addr & 0xFFFFFFFCU
  match region {
    0x00U =>
      if a < 0x4000U {
        let v = read_arr32(self.bios, a.reinterpret_as_int())
        self.bios_latch = v
        v
      } else {
        0U
      }
    0x02U => read_arr32(self.ewram, (a & 0x3FFFCU).reinterpret_as_int())
    0x03U => read_arr32(self.iwram, (a & 0x7FFCU).reinterpret_as_int())
    0x04U => {
      let lo = self.read_io16(a & 0x3FCU)
      let hi = self.read_io16((a & 0x3FCU) + 2U)
      lo | (hi << 16)
    }
    0x05U => read_arr32(self.pram, (a & 0x3FCU).reinterpret_as_int())
    0x06U => read_arr32(self.vram, vram_offset(a))
    0x07U => read_arr32(self.oam, (a & 0x3FCU).reinterpret_as_int())
    0x08U | 0x09U | 0x0AU | 0x0BU | 0x0CU | 0x0DU => self.read_rom32(a)
    0x0EU | 0x0FU => {
      // GBA 8-bit SRAM bus duplicates the byte across all 4 lanes
      let b = self.sram[(addr & 0xFFFFU).reinterpret_as_int()]
        .to_int()
        .reinterpret_as_uint()
      b | (b << 8) | (b << 16) | (b << 24)
    }
    _ => 0U
  }
}

///|
pub impl MemoryBus for GbaBus with fn write8(self, addr, val) {
  let region = (addr >> 24) & 0xFFU
  let b = (val & 0xFFU).reinterpret_as_int().to_byte()
  let b16 = (val & 0xFFU) | ((val & 0xFFU) << 8)
  match region {
    0x02U => self.ewram[(addr & 0x3FFFFU).reinterpret_as_int()] = b
    0x03U => self.iwram[(addr & 0x7FFFU).reinterpret_as_int()] = b
    0x04U => {
      let reg = addr & 0x3FFU
      let aligned = reg & 0x3FEU
      let cur = self.read_io16(aligned)
      let next = if (reg & 1U) == 0U {
        (cur & 0xFF00U) | (val & 0xFFU)
      } else {
        (cur & 0x00FFU) | ((val & 0xFFU) << 8)
      }
      self.write_io16(aligned, next)
    }
    0x05U =>
      // GBA hardware quirk: 8-bit write to Palette RAM duplicates byte into aligned halfword
      write_arr16(self.pram, (addr & 0x3FEU).reinterpret_as_int(), b16)
    0x06U => {
      // GBA hardware quirk: 8-bit write to BG VRAM duplicates byte; OBJ VRAM ignores 8-bit writes
      let off = vram_offset(addr)
      let mode = self.ppu.dispcnt & 7U
      let bg_limit = if mode >= 3U { 0x14000 } else { 0x10000 }
      if off < bg_limit {
        write_arr16(self.vram, off & 0x1FFFE, b16)
      }
    }
    0x07U => () // GBA hardware quirk: 8-bit writes to OAM are ignored
    0x0EU | 0x0FU => self.sram[(addr & 0xFFFFU).reinterpret_as_int()] = b
    _ => ()
  }
}

///|
pub impl MemoryBus for GbaBus with fn write16(self, addr, val) {
  let region = (addr >> 24) & 0xFFU
  let a = addr & 0xFFFFFFFEU
  match region {
    0x02U => write_arr16(self.ewram, (a & 0x3FFFEU).reinterpret_as_int(), val)
    0x03U => write_arr16(self.iwram, (a & 0x7FFEU).reinterpret_as_int(), val)
    0x04U => self.write_io16(a & 0x3FEU, val)
    0x05U => write_arr16(self.pram, (a & 0x3FEU).reinterpret_as_int(), val)
    0x06U => write_arr16(self.vram, vram_offset(a), val)
    0x07U => write_arr16(self.oam, (a & 0x3FEU).reinterpret_as_int(), val)
    0x0EU | 0x0FU => {
      let shift = ((addr & 1U) * 8U).reinterpret_as_int()
      self.sram[(addr & 0xFFFFU).reinterpret_as_int()] = ((val >> shift) & 0xFFU)
        .reinterpret_as_int()
        .to_byte()
    }
    _ => ()
  }
}

///|
pub impl MemoryBus for GbaBus with fn write32(self, addr, val) {
  let region = (addr >> 24) & 0xFFU
  let a = addr & 0xFFFFFFFCU
  match region {
    0x02U => write_arr32(self.ewram, (a & 0x3FFFCU).reinterpret_as_int(), val)
    0x03U => write_arr32(self.iwram, (a & 0x7FFCU).reinterpret_as_int(), val)
    0x04U => {
      let reg = a & 0x3FCU
      self.write_io16(reg, val & 0xFFFFU)
      self.write_io16(reg + 2U, (val >> 16) & 0xFFFFU)
    }
    0x05U => write_arr32(self.pram, (a & 0x3FCU).reinterpret_as_int(), val)
    0x06U => write_arr32(self.vram, vram_offset(a), val)
    0x07U => write_arr32(self.oam, (a & 0x3FCU).reinterpret_as_int(), val)
    0x0EU | 0x0FU => {
      let shift = ((addr & 3U) * 8U).reinterpret_as_int()
      self.sram[(addr & 0xFFFFU).reinterpret_as_int()] = ((val >> shift) & 0xFFU)
        .reinterpret_as_int()
        .to_byte()
    }
    _ => ()
  }
}

///|
pub impl MemoryBus for GbaBus with fn handle_swi(self, cpu, comment) {
  hle_swi(self, cpu, comment)
}
