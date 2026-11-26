///|
/// Compute `a + b + carry_in` and return `(result, carry_out, overflow)`.
pub fn alu_add(a : UInt32, b : UInt32, carry_in : Bool) -> (UInt32, Bool, Bool) {
  let cin : UInt64 = if carry_in { 1UL } else { 0UL }
  let sum = a.to_uint64() + b.to_uint64() + cin
  let res = sum.to_uint()
  let carry = sum > 0xFFFFFFFFUL
  let overflow = ((a ^ res) & (b ^ res) & 0x80000000U) != 0U
  (res, carry, overflow)
}

///|
/// Compute `a - b - (1 - carry_in)` via two's complement addition `a + ~b + carry_in`.
pub fn alu_sub(a : UInt32, b : UInt32, carry_in : Bool) -> (UInt32, Bool, Bool) {
  alu_add(a, b.lnot(), carry_in)
}

///|
/// Barrel shifter for immediate-amount shifts (`reg_shift = false`).
/// Returns `(shifted_value, carry_out)`.
pub fn barrel_shift_imm(
  val : UInt32,
  shift_type : UInt32,
  amt : Int32,
  carry_in : Bool,
) -> (UInt32, Bool) {
  match shift_type {
    0U =>
      // LSL
      if amt == 0 {
        (val, carry_in)
      } else {
        let c = ((val >> (32 - amt)) & 1U) != 0U
        (val << amt, c)
      }
    1U =>
      // LSR
      if amt == 0 {
        (0U, (val & 0x80000000U) != 0U)
      } else {
        let c = ((val >> (amt - 1)) & 1U) != 0U
        (val >> amt, c)
      }
    2U =>
      // ASR
      if amt == 0 {
        let neg = (val & 0x80000000U) != 0U
        (if neg { 0xFFFFFFFFU } else { 0U }, neg)
      } else {
        let c = ((val >> (amt - 1)) & 1U) != 0U
        (asr32(val, amt), c)
      }
    _ =>
      // ROR / RRX
      if amt == 0 {
        let c = (val & 1U) != 0U
        let top : UInt32 = if carry_in { 0x80000000U } else { 0U }
        ((val >> 1) | top, c)
      } else {
        let res = ror32(val, amt)
        let c = (res & 0x80000000U) != 0U
        (res, c)
      }
  }
}

///|
/// Barrel shifter for register-specified shifts (`amt = Rs & 0xFF`).
/// Returns `(shifted_value, carry_out)`.
pub fn barrel_shift_reg(
  val : UInt32,
  shift_type : UInt32,
  amt : Int32,
  carry_in : Bool,
) -> (UInt32, Bool) {
  if amt == 0 {
    return (val, carry_in)
  }
  match shift_type {
    0U =>
      // LSL
      if amt < 32 {
        let c = ((val >> (32 - amt)) & 1U) != 0U
        (val << amt, c)
      } else if amt == 32 {
        (0U, (val & 1U) != 0U)
      } else {
        (0U, false)
      }
    1U =>
      // LSR
      if amt < 32 {
        let c = ((val >> (amt - 1)) & 1U) != 0U
        (val >> amt, c)
      } else if amt == 32 {
        (0U, (val & 0x80000000U) != 0U)
      } else {
        (0U, false)
      }
    2U =>
      // ASR
      if amt < 32 {
        let c = ((val >> (amt - 1)) & 1U) != 0U
        (asr32(val, amt), c)
      } else {
        let neg = (val & 0x80000000U) != 0U
        (if neg { 0xFFFFFFFFU } else { 0U }, neg)
      }
    _ => {
      // ROR
      let rot = amt & 31
      if rot == 0 {
        (val, (val & 0x80000000U) != 0U)
      } else {
        let res = ror32(val, rot)
        let c = (res & 0x80000000U) != 0U
        (res, c)
      }
    }
  }
}

///|
fn Cpu::read_arm_reg(
  self : Cpu,
  idx : Int32,
  pc : UInt32,
  p12 : Bool,
) -> UInt32 {
  if idx == 15 {
    if p12 {
      pc + 12U
    } else {
      pc + 8U
    }
  } else {
    self.r[idx]
  }
}

///|
fn Cpu::write_arm_reg(self : Cpu, idx : Int32, val : UInt32) -> Unit {
  if idx == 15 {
    if self.is_thumb() {
      self.r[15] = val & 0xFFFFFFFEU
    } else {
      self.r[15] = val & 0xFFFFFFFCU
    }
    self.branched = true
  } else {
    self.r[idx] = val
  }
}

///|
/// Unaligned 32-bit load with ARM7TDMI rotate-right semantics.
fn[B : MemoryBus] load32_rot(bus : B, addr : UInt32) -> UInt32 {
  let raw = bus.read32(addr & 0xFFFFFFFCU)
  let rot = ((addr & 3U) * 8U).reinterpret_as_int()
  ror32(raw, rot)
}

///|
/// Unaligned 16-bit unsigned load (ARMv4T rotates right by 8 when odd).
fn[B : MemoryBus] load16_rot(bus : B, addr : UInt32) -> UInt32 {
  let raw = bus.read16(addr & 0xFFFFFFFEU)
  if (addr & 1U) != 0U {
    ror32(raw, 8)
  } else {
    raw
  }
}

///|
/// Signed 8-bit load sign-extended to 32 bits.
fn[B : MemoryBus] load_s8(bus : B, addr : UInt32) -> UInt32 {
  let b = bus.read8(addr) & 0xFFU
  if (b & 0x80U) != 0U {
    b | 0xFFFFFF00U
  } else {
    b
  }
}

///|
/// Signed 16-bit load (ARMv4T: odd address loads signed byte instead).
fn[B : MemoryBus] load_s16(bus : B, addr : UInt32) -> UInt32 {
  if (addr & 1U) != 0U {
    load_s8(bus, addr)
  } else {
    let h = bus.read16(addr) & 0xFFFFU
    if (h & 0x8000U) != 0U {
      h | 0xFFFF0000U
    } else {
      h
    }
  }
}

///|
/// Execute one 32-bit ARM instruction at `pc` and return approximate cycle count.
pub fn[B : MemoryBus] Cpu::exec_arm(
  self : Cpu,
  bus : B,
  op : UInt32,
  pc : UInt32,
) -> Int32 {
  let cond = (op >> 28) & 0xFU
  if !self.check_cond(cond) {
    return 1
  }
  // 1. Branch and Exchange (BX)
  if (op & 0x0FFFFFF0U) == 0x012FFF10U {
    let rn = (op & 0xFU).reinterpret_as_int()
    let target = self.read_arm_reg(rn, pc, false)
    if (target & 1U) != 0U {
      self.cpsr = self.cpsr | FLAG_T
      self.r[15] = target & 0xFFFFFFFEU
    } else {
      self.cpsr = self.cpsr & FLAG_T.lnot()
      self.r[15] = target & 0xFFFFFFFCU
    }
    self.branched = true
    return 3
  }
  // 2. Single Data Swap (SWP / SWPB)
  if (op & 0x0FB00FF0U) == 0x01000090U {
    let byte_mode = ((op >> 22) & 1U) != 0U
    let rn = ((op >> 16) & 0xFU).reinterpret_as_int()
    let rd = ((op >> 12) & 0xFU).reinterpret_as_int()
    let rm = (op & 0xFU).reinterpret_as_int()
    let addr = self.read_arm_reg(rn, pc, false)
    let src = self.read_arm_reg(rm, pc, false)
    if byte_mode {
      let old = bus.read8(addr)
      bus.write8(addr, src & 0xFFU)
      self.write_arm_reg(rd, old)
    } else {
      let old = load32_rot(bus, addr)
      bus.write32(addr & 0xFFFFFFFCU, src)
      self.write_arm_reg(rd, old)
    }
    return 4
  }
  // 3. Multiply (MUL / MLA)
  if (op & 0x0FC000F0U) == 0x00000090U {
    let acc = ((op >> 21) & 1U) != 0U
    let set_flags = ((op >> 20) & 1U) != 0U
    let rd = ((op >> 16) & 0xFU).reinterpret_as_int()
    let rn = ((op >> 12) & 0xFU).reinterpret_as_int()
    let rs = ((op >> 8) & 0xFU).reinterpret_as_int()
    let rm = (op & 0xFU).reinterpret_as_int()
    let a = self.read_arm_reg(rm, pc, false)
    let b = self.read_arm_reg(rs, pc, false)
    let mut res = a * b
    if acc {
      res = res + self.read_arm_reg(rn, pc, false)
    }
    self.write_arm_reg(rd, res)
    if set_flags {
      self.set_nz(res)
    }
    return 3
  }
  // 4. Multiply Long (UMULL / UMLAL / SMULL / SMLAL)
  if (op & 0x0F8000F0U) == 0x00800090U {
    let signed = ((op >> 22) & 1U) != 0U
    let acc = ((op >> 21) & 1U) != 0U
    let set_flags = ((op >> 20) & 1U) != 0U
    let rd_hi = ((op >> 16) & 0xFU).reinterpret_as_int()
    let rd_lo = ((op >> 12) & 0xFU).reinterpret_as_int()
    let rs = ((op >> 8) & 0xFU).reinterpret_as_int()
    let rm = (op & 0xFU).reinterpret_as_int()
    let a_u = self.read_arm_reg(rm, pc, false)
    let b_u = self.read_arm_reg(rs, pc, false)
    let mut prod : UInt64 = if signed {
      let a_s = a_u.reinterpret_as_int().to_int64()
      let b_s = b_u.reinterpret_as_int().to_int64()
      (a_s * b_s).reinterpret_as_uint64()
    } else {
      a_u.to_uint64() * b_u.to_uint64()
    }
    if acc {
      let hi = self.read_arm_reg(rd_hi, pc, false).to_uint64()
      let lo = self.read_arm_reg(rd_lo, pc, false).to_uint64()
      prod = prod + ((hi << 32) | lo)
    }
    let lo_out = prod.to_uint()
    let hi_out = (prod >> 32).to_uint()
    self.write_arm_reg(rd_lo, lo_out)
    self.write_arm_reg(rd_hi, hi_out)
    if set_flags {
      let mut c = self.cpsr & (FLAG_N | FLAG_Z).lnot()
      if (hi_out & 0x80000000U) != 0U {
        c = c | FLAG_N
      }
      if prod == 0UL {
        c = c | FLAG_Z
      }
      self.cpsr = c
    }
    return 4
  }
  // 5. Halfword & Signed Data Transfer (bits 27..25 == 000, bit 7 == 1, bit 4 == 1, bits 6..5 != 00)
  if (op & 0x0E000090U) == 0x00000090U && ((op >> 5) & 3U) != 0U {
    return self.exec_arm_halfword(bus, op, pc)
  }
  // 6. MRS (PSR Transfer: read CPSR/SPSR)
  if (op & 0x0FBF0FFFU) == 0x010F0000U {
    let use_spsr = ((op >> 22) & 1U) != 0U
    let rd = ((op >> 12) & 0xFU).reinterpret_as_int()
    let val = if use_spsr {
      let m = self.mode()
      if m == MODE_USR || m == MODE_SYS {
        self.cpsr
      } else {
        self.spsr
      }
    } else {
      self.cpsr
    }
    self.write_arm_reg(rd, val)
    return 1
  }
  // 7. MSR (register) / MSR (immediate)
  if (op & 0x0FB0FFF0U) == 0x0120F000U || (op & 0x0FB0F000U) == 0x0320F000U {
    let is_imm = ((op >> 25) & 1U) != 0U
    let use_spsr = ((op >> 22) & 1U) != 0U
    let val = if is_imm {
      let imm = op & 0xFFU
      let rot = (((op >> 8) & 0xFU) * 2U).reinterpret_as_int()
      ror32(imm, rot)
    } else {
      let rm = (op & 0xFU).reinterpret_as_int()
      self.read_arm_reg(rm, pc, false)
    }
    let mut mask = 0U
    if ((op >> 19) & 1U) != 0U {
      mask = mask | 0xFF000000U
    }
    if ((op >> 18) & 1U) != 0U {
      mask = mask | 0x00FF0000U
    }
    if ((op >> 17) & 1U) != 0U {
      mask = mask | 0x0000FF00U
    }
    if ((op >> 16) & 1U) != 0U {
      mask = mask | 0x000000FFU
    }
    let m = self.mode()
    if m == MODE_USR {
      mask = mask & 0xFF000000U
    }
    if use_spsr {
      if m != MODE_USR && m != MODE_SYS {
        self.spsr = ((self.spsr & mask.lnot()) | (val & mask)) & 0xF00000FFU
      }
    } else {
      let next = (self.cpsr & mask.lnot()) | (val & mask)
      self.set_cpsr(next)
    }
    return 1
  }
  let top = (op >> 25) & 7U
  match top {
    0U | 1U => self.exec_arm_dp(op, pc)
    2U | 3U => self.exec_arm_sdt(bus, op, pc)
    4U => self.exec_arm_bdt(bus, op, pc)
    5U => self.exec_arm_branch(op, pc)
    7U =>
      if ((op >> 24) & 1U) != 0U {
        // SWI
        let comment = (op >> 16) & 0xFFU
        if !bus.handle_swi(self, comment) {
          self.trigger_swi_exception(pc + 4U)
        }
        3
      } else {
        1
      }
    _ => 1
  }
}

///|
fn Cpu::exec_arm_dp(self : Cpu, op : UInt32, pc : UInt32) -> Int32 {
  let is_imm = ((op >> 25) & 1U) != 0U
  let opcode = (op >> 21) & 0xFU
  let set_flags = ((op >> 20) & 1U) != 0U
  let rn_idx = ((op >> 16) & 0xFU).reinterpret_as_int()
  let rd_idx = ((op >> 12) & 0xFU).reinterpret_as_int()
  let old_c = self.flag_c()

  let mut reg_shift = false
  let (op2, shift_c) = if is_imm {
    let imm = op & 0xFFU
    let rot = (((op >> 8) & 0xFU) * 2U).reinterpret_as_int()
    if rot == 0 {
      (imm, old_c)
    } else {
      let res = ror32(imm, rot)
      (res, (res & 0x80000000U) != 0U)
    }
  } else {
    let rm_idx = (op & 0xFU).reinterpret_as_int()
    let shift_type = (op >> 5) & 3U
    if ((op >> 4) & 1U) != 0U {
      reg_shift = true
      let rs_idx = ((op >> 8) & 0xFU).reinterpret_as_int()
      let amt = (self.read_arm_reg(rs_idx, pc, true) & 0xFFU).reinterpret_as_int()
      let rm_val = self.read_arm_reg(rm_idx, pc, true)
      barrel_shift_reg(rm_val, shift_type, amt, old_c)
    } else {
      let amt = ((op >> 7) & 0x1FU).reinterpret_as_int()
      let rm_val = self.read_arm_reg(rm_idx, pc, false)
      barrel_shift_imm(rm_val, shift_type, amt, old_c)
    }
  }
  let rn = self.read_arm_reg(rn_idx, pc, reg_shift)

  let mut write_rd = true
  let mut res = 0U
  let mut is_arith = false
  let mut carry_out = shift_c
  let mut overflow_out = self.flag_v()

  match opcode {
    0U => res = rn & op2 // AND
    1U => res = rn ^ op2 // EOR
    2U => {
      // SUB
      is_arith = true
      let (r, c, v) = alu_sub(rn, op2, true)
      res = r
      carry_out = c
      overflow_out = v
    }
    3U => {
      // RSB
      is_arith = true
      let (r, c, v) = alu_sub(op2, rn, true)
      res = r
      carry_out = c
      overflow_out = v
    }
    4U => {
      // ADD
      is_arith = true
      let (r, c, v) = alu_add(rn, op2, false)
      res = r
      carry_out = c
      overflow_out = v
    }
    5U => {
      // ADC
      is_arith = true
      let (r, c, v) = alu_add(rn, op2, old_c)
      res = r
      carry_out = c
      overflow_out = v
    }
    6U => {
      // SBC
      is_arith = true
      let (r, c, v) = alu_sub(rn, op2, old_c)
      res = r
      carry_out = c
      overflow_out = v
    }
    7U => {
      // RSC
      is_arith = true
      let (r, c, v) = alu_sub(op2, rn, old_c)
      res = r
      carry_out = c
      overflow_out = v
    }
    8U => {
      // TST
      write_rd = false
      res = rn & op2
    }
    9U => {
      // TEQ
      write_rd = false
      res = rn ^ op2
    }
    10U => {
      // CMP
      write_rd = false
      is_arith = true
      let (r, c, v) = alu_sub(rn, op2, true)
      res = r
      carry_out = c
      overflow_out = v
    }
    11U => {
      // CMN
      write_rd = false
      is_arith = true
      let (r, c, v) = alu_add(rn, op2, false)
      res = r
      carry_out = c
      overflow_out = v
    }
    12U => res = rn | op2 // ORR
    13U => res = op2 // MOV
    14U => res = rn & op2.lnot() // BIC
    _ => res = op2.lnot() // MVN
  }

  if set_flags {
    if rd_idx == 15 && write_rd {
      self.restore_spsr()
    } else {
      self.set_nz(res)
      self.set_c(carry_out)
      if is_arith {
        self.set_v(overflow_out)
      }
    }
  }
  if write_rd {
    self.write_arm_reg(rd_idx, res)
  }
  if reg_shift {
    2
  } else {
    1
  }
}

///|
fn[B : MemoryBus] Cpu::exec_arm_sdt(
  self : Cpu,
  bus : B,
  op : UInt32,
  pc : UInt32,
) -> Int32 {
  let is_reg = ((op >> 25) & 1U) != 0U
  let pre = ((op >> 24) & 1U) != 0U
  let up = ((op >> 23) & 1U) != 0U
  let byte_mode = ((op >> 22) & 1U) != 0U
  let writeback = ((op >> 21) & 1U) != 0U
  let load = ((op >> 20) & 1U) != 0U
  let rn_idx = ((op >> 16) & 0xFU).reinterpret_as_int()
  let rd_idx = ((op >> 12) & 0xFU).reinterpret_as_int()

  let base = self.read_arm_reg(rn_idx, pc, false)
  let offset = if is_reg {
    let rm_idx = (op & 0xFU).reinterpret_as_int()
    let shift_type = (op >> 5) & 3U
    let amt = ((op >> 7) & 0x1FU).reinterpret_as_int()
    let rm_val = self.read_arm_reg(rm_idx, pc, false)
    let (v, _) = barrel_shift_imm(rm_val, shift_type, amt, self.flag_c())
    v
  } else {
    op & 0xFFFU
  }

  let eff_addr = if up { base + offset } else { base - offset }
  let addr = if pre { eff_addr } else { base }

  if load {
    let val = if byte_mode { bus.read8(addr) } else { load32_rot(bus, addr) }
    if (!pre || writeback) && rn_idx != rd_idx {
      self.write_arm_reg(rn_idx, eff_addr)
    }
    self.write_arm_reg(rd_idx, val)
    3
  } else {
    let val = self.read_arm_reg(rd_idx, pc, true)
    if byte_mode {
      bus.write8(addr, val & 0xFFU)
    } else {
      bus.write32(addr & 0xFFFFFFFCU, val)
    }
    if !pre || writeback {
      self.write_arm_reg(rn_idx, eff_addr)
    }
    2
  }
}

///|
fn[B : MemoryBus] Cpu::exec_arm_halfword(
  self : Cpu,
  bus : B,
  op : UInt32,
  pc : UInt32,
) -> Int32 {
  let pre = ((op >> 24) & 1U) != 0U
  let up = ((op >> 23) & 1U) != 0U
  let is_imm = ((op >> 22) & 1U) != 0U
  let writeback = ((op >> 21) & 1U) != 0U
  let load = ((op >> 20) & 1U) != 0U
  let rn_idx = ((op >> 16) & 0xFU).reinterpret_as_int()
  let rd_idx = ((op >> 12) & 0xFU).reinterpret_as_int()
  let sh = (op >> 5) & 3U

  let base = self.read_arm_reg(rn_idx, pc, false)
  let offset = if is_imm {
    (((op >> 8) & 0xFU) << 4) | (op & 0xFU)
  } else {
    let rm_idx = (op & 0xFU).reinterpret_as_int()
    self.read_arm_reg(rm_idx, pc, false)
  }
  let eff_addr = if up { base + offset } else { base - offset }
  let addr = if pre { eff_addr } else { base }

  if load {
    let val = match sh {
      1U => load16_rot(bus, addr) // LDRH
      2U => load_s8(bus, addr) // LDRSB
      _ => load_s16(bus, addr) // LDRSH
    }
    if (!pre || writeback) && rn_idx != rd_idx {
      self.write_arm_reg(rn_idx, eff_addr)
    }
    self.write_arm_reg(rd_idx, val)
    3
  } else {
    let val = self.read_arm_reg(rd_idx, pc, true)
    bus.write16(addr & 0xFFFFFFFEU, val & 0xFFFFU)
    if !pre || writeback {
      self.write_arm_reg(rn_idx, eff_addr)
    }
    2
  }
}

///|
fn[B : MemoryBus] Cpu::exec_arm_bdt(
  self : Cpu,
  bus : B,
  op : UInt32,
  pc : UInt32,
) -> Int32 {
  let pre = ((op >> 24) & 1U) != 0U
  let up = ((op >> 23) & 1U) != 0U
  let s_bit = ((op >> 22) & 1U) != 0U
  let writeback = ((op >> 21) & 1U) != 0U
  let load = ((op >> 20) & 1U) != 0U
  let rn_idx = ((op >> 16) & 0xFU).reinterpret_as_int()
  let rlist = op & 0xFFFFU

  let base = self.read_arm_reg(rn_idx, pc, false)

  // ARM7TDMI empty register list quirk
  if rlist == 0U {
    let final_base = if up { base + 0x40U } else { base - 0x40U }
    let addr = if up {
      if pre {
        base + 4U
      } else {
        base
      }
    } else if pre {
      final_base
    } else {
      final_base + 4U
    }
    if load {
      let v = bus.read32(addr & 0xFFFFFFFCU)
      self.write_arm_reg(15, v)
    } else {
      bus.write32(addr & 0xFFFFFFFCU, pc + 12U)
    }
    if writeback {
      self.write_arm_reg(rn_idx, final_base)
    }
    return 4
  }

  let mut count = 0
  let mut first_reg = -1
  for i = 0; i < 16; i = i + 1 {
    if ((rlist >> i) & 1U) != 0U {
      if first_reg < 0 {
        first_reg = i
      }
      count += 1
    }
  }
  let bytes = (count * 4).reinterpret_as_uint()
  let final_base = if up { base + bytes } else { base - bytes }
  let start_addr = if up {
    if pre {
      base + 4U
    } else {
      base
    }
  } else if pre {
    final_base
  } else {
    final_base + 4U
  }

  let pc_in_list = ((rlist >> 15) & 1U) != 0U
  let user_bank = s_bit && (!load || !pc_in_list)
  let rn_in_list = ((rlist >> rn_idx) & 1U) != 0U

  let mut cur = start_addr & 0xFFFFFFFCU
  if load {
    if writeback && !rn_in_list {
      self.write_arm_reg(rn_idx, final_base)
    }
    for i = 0; i < 16; i = i + 1 {
      if ((rlist >> i) & 1U) != 0U {
        let v = bus.read32(cur)
        cur = cur + 4U
        if i == 15 {
          if s_bit {
            self.restore_spsr()
          }
          self.write_arm_reg(15, v)
        } else if user_bank {
          self.write_user_reg(i, v)
        } else {
          self.r[i] = v
        }
      }
    }
    count + 2
  } else {
    for i = 0; i < 16; i = i + 1 {
      if ((rlist >> i) & 1U) != 0U {
        let v = if i == 15 {
          pc + 12U
        } else if i == rn_idx && writeback && first_reg != rn_idx {
          final_base
        } else if user_bank {
          self.read_user_reg(i)
        } else {
          self.r[i]
        }
        bus.write32(cur, v)
        cur = cur + 4U
      }
    }
    if writeback {
      self.write_arm_reg(rn_idx, final_base)
    }
    count + 1
  }
}

///|
fn Cpu::exec_arm_branch(self : Cpu, op : UInt32, pc : UInt32) -> Int32 {
  let link = ((op >> 24) & 1U) != 0U
  let mut off = op & 0x00FFFFFFU
  if (off & 0x00800000U) != 0U {
    off = off | 0xFF000000U
  }
  let target = pc + 8U + (off << 2)
  if link {
    self.r[14] = pc + 4U
  }
  self.r[15] = target & 0xFFFFFFFCU
  self.branched = true
  3
}
