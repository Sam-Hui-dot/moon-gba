///|
/// Integer square root for SWI 0x08 (Sqrt).
fn isqrt32(n : UInt32) -> UInt32 {
  if n == 0U {
    return 0U
  }
  let mut x = n
  let mut y = (x + 1U) >> 1
  while y < x {
    x = y
    y = (x + n / x) >> 1
  }
  x
}

///|
/// Initialize the minimal 16 KB HLE BIOS stub table (IRQ trampoline at 0x00000018).
/// Contains no copyrighted code — only the standard 6-instruction ARM IRQ dispatch sequence
/// calling the user handler pointer at `0x03FFFFFC` (mirrored to IWRAM `0x03007FFC`).
pub fn init_hle_bios(bios : FixedArray[Byte]) -> Unit {
  fn put32(addr : Int32, val : UInt32) -> Unit {
    bios[addr] = (val & 0xFFU).reinterpret_as_int().to_byte()
    bios[addr + 1] = ((val >> 8) & 0xFFU).reinterpret_as_int().to_byte()
    bios[addr + 2] = ((val >> 16) & 0xFFU).reinterpret_as_int().to_byte()
    bios[addr + 3] = ((val >> 24) & 0xFFU).reinterpret_as_int().to_byte()
  }

  // 0x00000018: STMFD SP!, {R0-R3, R12, LR}
  put32(0x18, 0xE92D500FU)
  // 0x0000001C: MOV R0, #0x04000000
  put32(0x1C, 0xE3A00301U)
  // 0x00000020: ADD LR, PC, #0   (LR = 0x28)
  put32(0x20, 0xE28FE000U)
  // 0x00000024: LDR PC, [R0, #-4] (load handler from 0x03FFFFFC)
  put32(0x24, 0xE510F004U)
  // 0x00000028: LDMFD SP!, {R0-R3, R12, LR}
  put32(0x28, 0xE8BD500FU)
  // 0x0000002C: SUBS PC, LR, #4
  put32(0x2C, 0xE25EF004U)
}

///|
/// Execute High-Level Emulated (HLE) GBA BIOS SWI calls.
/// Returns `true` if handled via HLE.
pub fn hle_swi(bus : GbaBus, cpu : Cpu, comment : UInt32) -> Bool {
  match comment {
    0x00U => {
      // SoftReset
      cpu.reset()
      cpu.r[15] = 0x08000000U
      cpu.branched = true
      true
    }
    0x01U => {
      // RegisterRamReset
      let flags = cpu.r[0]
      if (flags & 1U) != 0U {
        for i = 0; i < bus.ewram.length(); i = i + 1 {
          bus.ewram[i] = b'\x00'
        }
      }
      if (flags & 2U) != 0U {
        for i = 0; i < 0x7E00; i = i + 1 {
          bus.iwram[i] = b'\x00'
        }
      }
      if (flags & 4U) != 0U {
        for i = 0; i < bus.pram.length(); i = i + 1 {
          bus.pram[i] = b'\x00'
        }
      }
      if (flags & 8U) != 0U {
        for i = 0; i < bus.vram.length(); i = i + 1 {
          bus.vram[i] = b'\x00'
        }
      }
      if (flags & 16U) != 0U {
        for i = 0; i < bus.oam.length(); i = i + 1 {
          bus.oam[i] = b'\x00'
        }
      }
      true
    }
    0x02U => {
      // Halt
      cpu.halted = true
      true
    }
    0x04U | 0x05U => {
      // IntrWait / VBlankIntrWait
      let discard = if comment == 0x05U { true } else { cpu.r[0] != 0U }
      let mask = if comment == 0x05U { 1U } else { cpu.r[1] & 0xFFFFU }
      let bios_if = bus.read16(0x03007FF8U)
      if discard {
        bus.write16(0x03007FF8U, bios_if & mask.lnot())
      } else if (bios_if & mask) != 0U {
        bus.write16(0x03007FF8U, bios_if & mask.lnot())
        return true
      }
      bus.irq_ime = 1U
      bus.irq_ie = bus.irq_ie | mask
      cpu.halted = true
      true
    }
    0x06U | 0x07U => {
      // Div / DivArm
      let num_u = if comment == 0x07U { cpu.r[1] } else { cpu.r[0] }
      let den_u = if comment == 0x07U { cpu.r[0] } else { cpu.r[1] }
      let num = num_u.reinterpret_as_int()
      let den = den_u.reinterpret_as_int()
      if den != 0 {
        let q = num / den
        let rem = num % den
        let abs_q = if q < 0 { -q } else { q }
        cpu.r[0] = q.reinterpret_as_uint()
        cpu.r[1] = rem.reinterpret_as_uint()
        cpu.r[3] = abs_q.reinterpret_as_uint()
      }
      true
    }
    0x08U => {
      // Sqrt
      cpu.r[0] = isqrt32(cpu.r[0])
      true
    }
    0x0BU => {
      // CpuSet
      let mut src = cpu.r[0]
      let mut dst = cpu.r[1]
      let mode = cpu.r[2]
      let count = mode & 0x1FFFFFU
      let fixed = ((mode >> 24) & 1U) != 0U
      let word32 = ((mode >> 26) & 1U) != 0U
      for _i = 0U; _i < count; _i = _i + 1U {
        if word32 {
          let v = bus.read32(src & 0xFFFFFFFCU)
          bus.write32(dst & 0xFFFFFFFCU, v)
          if !fixed {
            src = src + 4U
          }
          dst = dst + 4U
        } else {
          let v = bus.read16(src & 0xFFFFFFFEU)
          bus.write16(dst & 0xFFFFFFFEU, v)
          if !fixed {
            src = src + 2U
          }
          dst = dst + 2U
        }
      }
      true
    }
    0x0CU => {
      // CpuFastSet
      let mut src = cpu.r[0] & 0xFFFFFFFCU
      let mut dst = cpu.r[1] & 0xFFFFFFFCU
      let mode = cpu.r[2]
      let count = ((mode & 0x1FFFFFU) + 7U) & 0x1FFFF8U
      let fixed = ((mode >> 24) & 1U) != 0U
      for _i = 0U; _i < count; _i = _i + 1U {
        let v = bus.read32(src)
        bus.write32(dst, v)
        if !fixed {
          src = src + 4U
        }
        dst = dst + 4U
      }
      true
    }
    0x11U | 0x12U => {
      // LZ77UnCompWram (8-bit writes) / LZ77UnCompVram (16-bit writes)
      let mut src = cpu.r[0]
      let mut dst = cpu.r[1]
      let header = bus.read32(src)
      src = src + 4U
      let mut remaining = ((header >> 8) & 0xFFFFFFU).reinterpret_as_int()
      let vram_mode = comment == 0x12U
      let mut pending_lo = 0U
      let mut has_lo = false
      let ring = FixedArray::make(4096, 0U)
      let mut ring_pos = 0

      fn emit_byte(b : UInt32) -> Unit {
        ring[ring_pos] = b & 0xFFU
        ring_pos = (ring_pos + 1) & 0xFFF
        if vram_mode {
          if !has_lo {
            pending_lo = b & 0xFFU
            has_lo = true
          } else {
            bus.write16(dst, pending_lo | ((b & 0xFFU) << 8))
            dst = dst + 2U
            has_lo = false
          }
        } else {
          bus.write8(dst, b & 0xFFU)
          dst = dst + 1U
        }
      }

      while remaining > 0 {
        let flags = bus.read8(src)
        src = src + 1U
        for bit = 7; bit >= 0 && remaining > 0; bit = bit - 1 {
          if ((flags >> bit) & 1U) == 0U {
            let b = bus.read8(src)
            src = src + 1U
            emit_byte(b)
            remaining -= 1
          } else {
            let b1 = bus.read8(src)
            let b2 = bus.read8(src + 1U)
            src = src + 2U
            let length = (((b1 >> 4) & 0xFU) + 3U).reinterpret_as_int()
            let disp = ((((b1 & 0xFU) << 8) | b2) + 1U).reinterpret_as_int()
            for _k = 0; _k < length && remaining > 0; _k = _k + 1 {
              let b = ring[(ring_pos - disp) & 0xFFF]
              emit_byte(b)
              remaining -= 1
            }
          }
        }
      }
      true
    }
    _ => true
  }
}
